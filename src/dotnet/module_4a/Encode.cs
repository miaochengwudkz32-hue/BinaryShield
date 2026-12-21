using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using AsmResolver.DotNet;
using AsmResolver.DotNet.Signatures;
using BsVm.Format;

namespace BsVm.Rewriter
{
    /// Every metadata object that a blob refers to, in first-use order over all methods. The holder type
    /// keeps them alive (ldtoken; pop), so the writer gives each one a metadata token (spec 8.2, two passes).
    internal sealed class RefRegistry
    {
        private readonly List<object> _objs = new List<object>();
        // Keyed by object identity, not by name: two different members can have the same full name (another
        // assembly, other generic arguments), and merging them would bind a blob to the wrong member.
        // Duplicate entries for one member are harmless.
        private readonly Dictionary<object, int> _index = new Dictionary<object, int>(ReferenceEqualityComparer.Instance);

        public IReadOnlyList<object> Objects { get { return _objs; } }

        public int Add(object o)
        {
            RefKinds.KindOf(o);   // rejects anything that is not a metadata reference
            int g;
            if (_index.TryGetValue(o, out g)) return g;
            _objs.Add(o);
            g = _objs.Count - 1;
            _index[o] = g;
            return g;
        }
    }

    internal static class RefKinds
    {
        public const int Type = 1, Method = 2, Field = 3;

        public static int KindOf(object o)
        {
            if (o is ITypeDefOrRef) return Type;
            if (o is MethodSpecification) return Method;
            if (o is IMethodDescriptor && ((IMethodDescriptor)o).Signature is MethodSignature) return Method;
            if (o is IFieldDescriptor) return Field;
            throw new InvalidOperationException("not a metadata reference: " + o);
        }

        /// Name the runtime checks against the resolved member. TypeSpecifications have no name ("").
        public static string NameOf(object o)
        {
            if (o is TypeSpecification) return string.Empty;
            if (o is ITypeDefOrRef) return ((ITypeDefOrRef)o).Name.ToString();
            MethodSpecification spec = o as MethodSpecification;
            if (spec != null) return spec.Method.Name.ToString();
            return ((IMemberDescriptor)o).Name.ToString();
        }

        /// Number of generic arguments the runtime sees on the resolved method (0 for non-generic members).
        public static int ArityOf(object o)
        {
            MethodSpecification spec = o as MethodSpecification;
            if (spec != null) return spec.Signature.TypeArguments.Count;
            MethodDefinition def = o as MethodDefinition;
            if (def != null) return def.GenericParameters.Count;
            return 0;
        }
    }

    /// Little-endian writer with LEB128 integers, for blobs.
    internal sealed class ByteSink
    {
        public readonly MemoryStream S = new MemoryStream();

        public long Position { get { return S.Position; } }

        public void U8(int v) { S.WriteByte((byte)v); }

        public void U16(int v)
        {
            S.WriteByte((byte)v);
            S.WriteByte((byte)(v >> 8));
        }

        public void U32(uint v)
        {
            for (int i = 0; i < 4; i++) S.WriteByte((byte)(v >> (8 * i)));
        }

        public void ULeb(ulong v)
        {
            do
            {
                byte b = (byte)(v & 0x7F);
                v >>= 7;
                if (v != 0) b |= 0x80;
                S.WriteByte(b);
            } while (v != 0);
        }

        public void SLeb(long v)
        {
            bool more = true;
            while (more)
            {
                byte b = (byte)(v & 0x7F);
                v >>= 7;
                bool signBit = (b & 0x40) != 0;
                if ((v == 0 && !signBit) || (v == -1 && signBit)) more = false;
                else b |= 0x80;
                S.WriteByte(b);
            }
        }
    }

    /// Builds one method blob (spec section 8.2, layout in runtime/Blob.cs).
    internal static class BlobEncoder
    {
        public const int HeaderSize = 64;

        /// tokenOf maps a registry index to its metadata token (0 on the first pass, when tokens are not known yet).
        public static byte[] Encode(CompiledMethod cm, RefRegistry reg, Func<int, uint> tokenOf)
        {
            uint seed = Fnv(cm.Key);
            byte[] perm = VmFormat.Permutation(seed);

            // 1. Reference table: local indices into the method's table; entry 0 is the return type.
            List<int> localGlobal = new List<int>();
            Dictionary<int, int> localOf = new Dictionary<int, int>();
            Func<object, int> loc = o =>
            {
                int g = reg.Add(o);
                int li;
                if (!localOf.TryGetValue(g, out li))
                {
                    li = localGlobal.Count;
                    localGlobal.Add(g);
                    localOf[g] = li;
                }
                return li;
            };
            int retLocal = loc(cm.RetType);
            if (retLocal != 0) throw new InvalidOperationException("return type must be reference 0");
            int[] localTypeIdx = cm.LocalTypes.Select(t => loc(t)).ToArray();
            int[] argTypeIdx = cm.ArgTypes.Select(t => loc(t)).ToArray();
            foreach (VIns v in cm.Code)
            {
                if (v.Ref != null) v.Local = loc(v.Ref);
            }
            int[] catchIdx = cm.Clauses.Select(c => c.IsCatch ? loc(c.CatchType) : -1).ToArray();

            // 2. String table: PushStr literals and reference names.
            List<string> strs = new List<string>();
            Dictionary<string, int> strOf = new Dictionary<string, int>(StringComparer.Ordinal);
            Func<string, int> sidx = s =>
            {
                int i;
                if (!strOf.TryGetValue(s, out i))
                {
                    i = strs.Count;
                    strs.Add(s);
                    strOf[s] = i;
                }
                return i;
            };
            int[] nameIdx = localGlobal.Select(g => sidx(RefKinds.NameOf(reg.Objects[g]))).ToArray();
            foreach (VIns v in cm.Code)
            {
                if (v.Op == VOp.PushStr) sidx(v.Str);
            }

            // 3. Payload, written in section order. Offsets are absolute (header first).
            ByteSink p = new ByteSink();
            int numLocals = cm.LocalTypes.Length;
            int numArgs = cm.ArgTypes.Length;
            foreach (int li in localTypeIdx) p.U16(li);
            foreach (int li in argTypeIdx) p.U16(li);
            long refOff = HeaderSize + p.Position;

            p.ULeb((ulong)localGlobal.Count);
            for (int i = 0; i < localGlobal.Count; i++)
            {
                object o = reg.Objects[localGlobal[i]];
                p.U8(RefKinds.KindOf(o));
                uint token = tokenOf(localGlobal[i]);
                p.U32(token);
                p.ULeb((ulong)nameIdx[i]);
                p.ULeb((ulong)RefKinds.ArityOf(o));
            }

            p.ULeb((ulong)strs.Count);
            for (int i = 0; i < strs.Count; i++)
            {
                byte[] utf16 = System.Text.Encoding.Unicode.GetBytes(strs[i]);
                p.ULeb((ulong)utf16.Length);
                long start = HeaderSize + p.Position;
                for (int j = 0; j < utf16.Length; j++)
                {
                    p.U8(utf16[j] ^ VmFormat.XorKey(seed, (int)(start + j)));
                }
            }

            long instrStart = HeaderSize + p.Position;
            foreach (VIns v in cm.Code)
            {
                p.U8(perm[(int)v.Op]);
                WriteOperands(p, v, sidx);
            }
            long instrLen = HeaderSize + p.Position - instrStart;

            long excOff = HeaderSize + p.Position;
            p.ULeb((ulong)cm.Clauses.Length);
            for (int k = 0; k < cm.Clauses.Length; k++)
            {
                VClause c = cm.Clauses[k];
                p.U8(c.IsCatch ? 0 : 1);
                p.ULeb((ulong)c.TryStart);
                p.ULeb((ulong)c.TryEnd);
                p.ULeb((ulong)c.HandlerStart);
                p.ULeb((ulong)c.HandlerEnd);
                p.ULeb(c.IsCatch ? (ulong)(catchIdx[k] + 1) : 0UL);
            }

            byte[] payload = p.S.ToArray();
            byte[] hash = SHA256.HashData(payload);

            // 4. Header.
            ByteSink h = new ByteSink();
            foreach (byte b in VmFormat.BlobMagic) h.U8(b);
            h.U8(VmFormat.FormatVersion);
            h.U32((uint)cm.Id);
            h.U16(cm.MaxStack);
            h.U16(numLocals);
            h.U16(numArgs);
            h.U8(cm.HasReturn ? 1 : 0);
            h.U32(seed);
            h.U32((uint)refOff);
            h.U32((uint)excOff);
            h.U32((uint)instrLen);
            foreach (byte b in hash) h.U8(b);
            byte[] head = h.S.ToArray();
            if (head.Length != HeaderSize) throw new InvalidOperationException("header size");

            byte[] blob = new byte[HeaderSize + payload.Length];
            Array.Copy(head, blob, HeaderSize);
            Array.Copy(payload, 0, blob, HeaderSize, payload.Length);
            return blob;
        }

        private static void WriteOperands(ByteSink p, VIns v, Func<string, int> sidx)
        {
            switch (v.Op)
            {
                case VOp.PushI4:
                case VOp.PushI8:
                    p.SLeb(v.L);
                    break;
                case VOp.PushR4:
                    p.U32((uint)BitConverter.SingleToInt32Bits((float)v.D));
                    break;
                case VOp.PushR8:
                {
                    long bits = BitConverter.DoubleToInt64Bits(v.D);
                    for (int i = 0; i < 8; i++) p.U8((int)((bits >> (8 * i)) & 0xFF));
                    break;
                }
                case VOp.PushStr:
                    p.ULeb((ulong)sidx(v.Str));
                    break;
                case VOp.LdLoc:
                case VOp.StLoc:
                case VOp.LdArg:
                case VOp.StArg:
                    p.ULeb((ulong)v.A);
                    break;
                case VOp.Cmp:
                case VOp.Conv:
                case VOp.ConvOvf:
                case VOp.ConvOvfUn:
                    p.U8(v.A);
                    break;
                case VOp.Br:
                case VOp.BrTrue:
                case VOp.BrFalse:
                case VOp.Leave:
                    p.ULeb((ulong)v.Target);
                    break;
                case VOp.BrCmp:
                    p.U8(v.A);
                    p.ULeb((ulong)v.Target);
                    break;
                case VOp.Switch:
                    p.ULeb((ulong)v.Targets.Length);
                    foreach (int t in v.Targets) p.ULeb((ulong)t);
                    break;
                case VOp.NewArr:
                case VOp.LdElem:
                case VOp.StElem:
                case VOp.LdFld:
                case VOp.StFld:
                case VOp.LdSFld:
                case VOp.StSFld:
                case VOp.Box:
                case VOp.UnboxAny:
                case VOp.CastClass:
                case VOp.IsInst:
                case VOp.LdToken:
                case VOp.Call:
                case VOp.CallVirt:
                case VOp.NewObj:
                case VOp.LdFtn:
                case VOp.LdVirtFtn:
                    p.ULeb((ulong)v.Local);
                    break;
                default:
                    break;
            }
        }

        /// FNV-1a over the method key. Deterministic, so repeated runs produce the same bytes (not a secret).
        public static uint Fnv(string s)
        {
            uint h = 2166136261u;
            foreach (char c in s)
            {
                h ^= c;
                h *= 16777619u;
            }
            return h;
        }
    }
}
