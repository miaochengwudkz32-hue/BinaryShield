using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using AsmResolver.DotNet;
using AsmResolver.DotNet.Code.Cil;
using AsmResolver.DotNet.Signatures;
using AsmResolver.PE.DotNet.Cil;
using AsmResolver.PE.DotNet.Metadata.Tables;
using BsVm.Format;

namespace BsVm.Rewriter
{
    /// The output failed the step 8 check (exit 70; the outputs are removed by Builder).
    internal sealed class VerifyFailure : Exception
    {
        public VerifyFailure(string message) : base(message) { }
    }

    /// Step 8 (spec section 5): re-read the output and check it. Instruction sequences are compared after
    /// normalisation (mnemonics), never raw bytes (spec 5 step 8, Module 1C lesson).
    internal static class Verify
    {
        public const string HolderTypeName = "BsVmRefs";
        public const string HolderMethodName = "Refs";

        // The stub vocabulary (spec 8.5, benchmark B03), plus ldtoken for the owner type handle (spec section 15.1).
        private static readonly string[] StubOps =
        {
            @"^ldtoken$", @"^ldc\.i[48]", @"^ldarg", @"^newarr$", @"^dup$", @"^box$",
            @"^stelem\.ref$", @"^call$", @"^unbox\.any$", @"^ret$", @"^pop$",
        };

        /// Checks the output at target against the input at input.
        /// inEntries: the input's methods (Analysis.Enumerate order); selected: indices into inEntries.
        /// tokens: the holder tokens the final pass was written with; blobCount: number of selected methods.
        public static void Check(string input, string target, List<MethodEntry> inEntries, int[] selected,
            uint[] tokens, string hashIn, int blobCount)
        {
            if (Program.Sha256Hex(input) != hashIn) throw new VerifyFailure("the input file changed during the run");

            ModuleDefinition outMod = ModuleDefinition.FromFile(target);
            List<MethodEntry> outEntries = Analysis.Enumerate(outMod);
            if (outEntries.Count != inEntries.Count + 1) throw new VerifyFailure("method count differs: input " + inEntries.Count + ", output " + outEntries.Count + " (expected one extra holder method)");
            for (int i = 0; i < inEntries.Count; i++)
            {
                if (outEntries[i].TypeName != inEntries[i].TypeName || outEntries[i].MethodName != inEntries[i].MethodName)
                {
                    throw new VerifyFailure("method order changed at index " + i + ": " + inEntries[i].TypeName + "::" + inEntries[i].MethodName);
                }
            }
            MethodEntry last = outEntries[outEntries.Count - 1];
            if (last.TypeName != HolderTypeName || last.MethodName != HolderMethodName) throw new VerifyFailure("holder method is not the last method");

            // Method bodies.
            HashSet<int> sel = new HashSet<int>(selected);
            for (int i = 0; i < inEntries.Count; i++)
            {
                if (sel.Contains(i))
                {
                    CheckStub(outEntries[i].Method, inEntries[i]);
                }
                else
                {
                    List<string> a = Mnemonics(inEntries[i].Method);
                    List<string> b = Mnemonics(outEntries[i].Method);
                    if (!SameList(a, b)) throw new VerifyFailure("unselected method changed: " + inEntries[i].TypeName + "::" + inEntries[i].MethodName);
                }
            }

            // Holder tokens must be the tokens the final pass used (two-pass self-check, spec 8.2).
            uint[] holder = HolderTokens(outEntries[outEntries.Count - 1].Method);
            if (holder.Length != tokens.Length) throw new VerifyFailure("holder has " + holder.Length + " tokens, expected " + tokens.Length);
            for (int g = 0; g < tokens.Length; g++)
            {
                if (holder[g] != tokens[g] || holder[g] == 0) throw new VerifyFailure("holder token " + g + " differs from the token written into the blobs");
            }

            CheckResource(target, outMod, blobCount, holder);

            if (Program.Sha256Hex(input) != hashIn) throw new VerifyFailure("the input file changed during the run");
        }

        private static void CheckStub(MethodDefinition m, MethodEntry e)
        {
            CilMethodBody body = m.CilMethodBody;
            if (body == null) throw new VerifyFailure("selected method has no body: " + e.TypeName + "::" + e.MethodName);
            if (body.ExceptionHandlers.Count != 0) throw new VerifyFailure("stub has exception handlers: " + e.TypeName + "::" + e.MethodName);
            int calls = 0;
            foreach (CilInstruction ins in body.Instructions)
            {
                string mn = ins.OpCode.Mnemonic;
                if (!Allowed(mn)) throw new VerifyFailure("stub uses '" + mn + "': " + e.TypeName + "::" + e.MethodName);
                if (mn == "call")
                {
                    calls++;
                    IMethodDescriptor md = ins.Operand as IMethodDescriptor;
                    if (md == null || md.Name.ToString() != "Execute" || md.DeclaringType == null || md.DeclaringType.FullName != "BsVm.Runtime.Vm")
                    {
                        throw new VerifyFailure("stub call is not Vm.Execute: " + e.TypeName + "::" + e.MethodName);
                    }
                }
            }
            if (calls != 1) throw new VerifyFailure("stub has " + calls + " calls: " + e.TypeName + "::" + e.MethodName);
        }

        private static bool Allowed(string mnemonic)
        {
            foreach (string p in StubOps)
            {
                if (System.Text.RegularExpressions.Regex.IsMatch(mnemonic, p)) return true;
            }
            return false;
        }

        private static List<string> Mnemonics(MethodDefinition m)
        {
            CilMethodBody body = m.CilMethodBody;
            if (body == null) return null;
            List<string> list = new List<string>();
            foreach (CilInstruction ins in body.Instructions) list.Add(ins.OpCode.Mnemonic);
            return list;
        }

        private static bool SameList(List<string> a, List<string> b)
        {
            if (a == null || b == null) return a == null && b == null;
            if (a.Count != b.Count) return false;
            for (int i = 0; i < a.Count; i++) if (a[i] != b[i]) return false;
            return true;
        }

        /// The tokens of the holder method's ldtoken instructions, in order.
        public static uint[] HolderTokens(MethodDefinition refs)
        {
            CilMethodBody body = refs.CilMethodBody;
            if (body == null) throw new VerifyFailure("holder method has no body");
            List<uint> list = new List<uint>();
            foreach (CilInstruction ins in body.Instructions)
            {
                if (ins.OpCode.Mnemonic != "ldtoken") continue;
                IMetadataMember mm = ins.Operand as IMetadataMember;
                if (mm == null) throw new VerifyFailure("holder ldtoken has no metadata operand");
                list.Add(mm.MetadataToken.ToUInt32());
            }
            return list.ToArray();
        }

        /// The holder method of a module (BsVmRefs.Refs). Used by Builder on pass 1.
        public static MethodDefinition FindHolder(ModuleDefinition mod)
        {
            foreach (TypeDefinition t in mod.TopLevelTypes)
            {
                if (t.Name.ToString() != HolderTypeName) continue;
                foreach (MethodDefinition m in t.Methods)
                {
                    if (m.Name.ToString() == HolderMethodName) return m;
                }
            }
            throw new VerifyFailure("holder type not found");
        }

        /// One reference-table entry of a blob, as written by BlobEncoder.
        private sealed class RefEntry
        {
            public int Kind;          // 1 type, 2 method, 3 field
            public uint Token;
            public ulong NameIdx;     // index into the blob's string table
            public ulong Arity;       // generic argument count (methods only)
        }

        /// Reads the embedded resource through the runtime's reader (in memory, so the file is not locked),
        /// then checks the index and every blob (header, hash, and each reference: a holder token that resolves
        /// in the output to a member of the same kind, with the same name and generic arity).
        private static void CheckResource(string target, ModuleDefinition outMod, int blobCount, uint[] holder)
        {
            byte[] assembly = File.ReadAllBytes(target);
            System.Reflection.Assembly asm = System.Reflection.Assembly.Load(assembly);
            byte[] res;
            using (Stream s = asm.GetManifestResourceStream(VmFormat.BlobResourceName))
            {
                if (s == null) throw new VerifyFailure("embedded resource " + VmFormat.BlobResourceName + " is missing");
                using (MemoryStream ms = new MemoryStream())
                {
                    s.CopyTo(ms);
                    res = ms.ToArray();
                }
            }

            if (res.Length < 8 || !Same(res, 0, VmFormat.IndexMagic, 0, 4)) throw new VerifyFailure("resource index magic is wrong");
            uint count = U32(res, 4);
            if (count != blobCount) throw new VerifyFailure("resource has " + count + " blobs, expected " + blobCount);
            HashSet<uint> holderSet = new HashSet<uint>(holder);
            Dictionary<uint, IMetadataMember> members = new Dictionary<uint, IMetadataMember>();

            for (int k = 0; k < count; k++)
            {
                int e = 8 + 12 * k;
                if (e + 12 > res.Length) throw new VerifyFailure("resource index is truncated");
                uint id = U32(res, e);
                uint off = U32(res, e + 4);
                uint len = U32(res, e + 8);
                if (id != k) throw new VerifyFailure("resource index entry " + k + " has id " + id);
                if (off + (long)len > res.Length || len < VmFormat.HeaderSize) throw new VerifyFailure("blob " + k + " is out of range");
                CheckBlob(res, (int)off, (int)len, k, holderSet, outMod, members);
            }
        }

        private static void CheckBlob(byte[] res, int off, int len, int id, HashSet<uint> holderSet,
            ModuleDefinition outMod, Dictionary<uint, IMetadataMember> members)
        {
            if (!Same(res, off, VmFormat.BlobMagic, 0, 4)) throw new VerifyFailure("blob " + id + " magic is wrong");
            if (res[off + 4] != VmFormat.FormatVersion) throw new VerifyFailure("blob " + id + " version is wrong");
            if (U32(res, off + 5) != id) throw new VerifyFailure("blob " + id + " has the wrong method id");

            byte[] hash = SHA256.HashData(new ReadOnlySpan<byte>(res, off + VmFormat.HeaderSize, len - VmFormat.HeaderSize));
            for (int i = 0; i < 32; i++)
            {
                if (hash[i] != res[off + 32 + i]) throw new VerifyFailure("blob " + id + " hash does not match its header");
            }

            uint seed = U32(res, off + 16);
            int end = off + len;
            int pos = off + (int)U32(res, off + 20);

            // Reference table (layout: BlobEncoder.Encode, step 3).
            ulong n = ULeb(res, ref pos, end);
            List<RefEntry> refs = new List<RefEntry>();
            for (ulong i = 0; i < n; i++)
            {
                if (pos >= end) throw new VerifyFailure("blob " + id + " reference table is truncated");
                int kind = res[pos];
                pos += 1;
                if (kind < 1 || kind > 3) throw new VerifyFailure("blob " + id + " has reference kind " + kind);
                if (pos + 4 > end) throw new VerifyFailure("blob " + id + " reference table is truncated");
                RefEntry r = new RefEntry { Kind = kind, Token = U32(res, pos) };
                pos += 4;
                r.NameIdx = ULeb(res, ref pos, end);
                r.Arity = ULeb(res, ref pos, end);
                refs.Add(r);
            }

            // String table: ULEB count, then per string a ULEB byte length and XOR-encoded UTF-16LE bytes.
            // The key of each byte is its blob-relative position (VmFormat.XorKey), as in BlobEncoder.
            ulong sc = ULeb(res, ref pos, end);
            List<string> strs = new List<string>();
            for (ulong s = 0; s < sc; s++)
            {
                ulong blen = ULeb(res, ref pos, end);
                if (blen > (ulong)(end - pos)) throw new VerifyFailure("blob " + id + " string table is truncated");
                byte[] dec = new byte[(int)blen];
                for (int j = 0; j < dec.Length; j++)
                {
                    dec[j] = (byte)(res[pos + j] ^ VmFormat.XorKey(seed, pos - off + j));
                }
                strs.Add(System.Text.Encoding.Unicode.GetString(dec));
                pos += dec.Length;
            }

            foreach (RefEntry r in refs)
            {
                if (!holderSet.Contains(r.Token)) throw new VerifyFailure("blob " + id + " has a reference token that is not in the holder");
                if (r.NameIdx >= (ulong)strs.Count) throw new VerifyFailure("blob " + id + " reference names a missing string");
                IMetadataMember m = MemberOf(outMod, members, r.Token, id);
                CheckRef(m, r, strs[(int)r.NameIdx], id);
            }
        }

        private static IMetadataMember MemberOf(ModuleDefinition outMod, Dictionary<uint, IMetadataMember> cache, uint token, int id)
        {
            IMetadataMember m;
            if (cache.TryGetValue(token, out m)) return m;
            if (!outMod.TryLookupMember(new MetadataToken(token), out m) || m == null)
            {
                throw new VerifyFailure("blob " + id + " reference token 0x" + token.ToString("X8") + " does not resolve in the output");
            }
            cache[token] = m;
            return m;
        }

        /// The member a reference resolves to must be of the kind the blob says, with the name and generic arity
        /// the runtime checks (BlobEncoder.NameOf and ArityOf).
        private static void CheckRef(IMetadataMember m, RefEntry r, string name, int id)
        {
            bool ok;
            string expName = string.Empty;
            ulong expArity = 0;
            switch (r.Kind)
            {
                case 1:
                {
                    if (m is TypeSpecification)
                    {
                        ok = true;
                    }
                    else
                    {
                        ITypeDefOrRef t = m as ITypeDefOrRef;
                        ok = t != null;
                        if (ok) expName = Text(t.Name);
                    }
                    break;
                }
                case 2:
                {
                    MethodSpecification spec = m as MethodSpecification;
                    MethodDefinition def = m as MethodDefinition;
                    MemberReference mr = m as MemberReference;
                    if (spec != null)
                    {
                        ok = true;
                        expName = Text(spec.Method.Name);
                        expArity = (ulong)spec.Signature.TypeArguments.Count;
                    }
                    else if (def != null)
                    {
                        ok = true;
                        expName = Text(def.Name);
                        expArity = (ulong)def.GenericParameters.Count;
                    }
                    else if (mr != null && mr.Signature is MethodSignature)
                    {
                        ok = true;
                        expName = Text(mr.Name);
                    }
                    else
                    {
                        ok = false;
                    }
                    break;
                }
                default:
                {
                    IFieldDescriptor f = m as IFieldDescriptor;
                    ok = f != null && f.Signature is FieldSignature;
                    if (ok) expName = Text(f.Name);
                    break;
                }
            }
            if (!ok) throw new VerifyFailure("blob " + id + " reference kind " + r.Kind + " resolves to a different kind of member");
            if (expName != name) throw new VerifyFailure("blob " + id + " reference name '" + name + "' does not match the member '" + expName + "'");
            if (expArity != r.Arity) throw new VerifyFailure("blob " + id + " reference arity " + r.Arity + " does not match the member");
        }

        private static string Text(object name)
        {
            return name == null ? string.Empty : name.ToString();
        }

        private static ulong ULeb(byte[] d, ref int pos, int end)
        {
            ulong v = 0;
            int shift = 0;
            while (true)
            {
                if (pos >= end) throw new VerifyFailure("truncated ULEB128");
                byte b = d[pos++];
                v |= (ulong)(b & 0x7F) << shift;
                if ((b & 0x80) == 0) return v;
                shift += 7;
                if (shift > 63) throw new VerifyFailure("ULEB128 too long");
            }
        }

        private static uint U32(byte[] d, int off)
        {
            if (off < 0 || off + 4 > d.Length) throw new VerifyFailure("read past end");
            return (uint)(d[off] | (d[off + 1] << 8) | (d[off + 2] << 16) | (d[off + 3] << 24));
        }

        private static bool Same(byte[] a, int aOff, byte[] b, int bOff, int n)
        {
            for (int i = 0; i < n; i++) if (a[aOff + i] != b[bOff + i]) return false;
            return true;
        }
    }
}
