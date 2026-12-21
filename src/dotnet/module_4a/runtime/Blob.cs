using System;
using System.Collections.Generic;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using BsVm.Format;

namespace BsVm.Runtime
{
    /// Decodes and validates one method blob (spec section 8.2, as amended in module_4a/spec.md section 15).
    /// Layout after the 64-byte header (all offsets absolute within the blob):
    ///   local type refs   numLocals x u16 (indices into the reference table, each a TYPE)
    ///   arg type refs     numArgs x u16 (same; `this` is the declaring type)
    ///   reference table   refOff: count (ULEB), then per entry: kind u8, token u32, name (ULEB string index),
    ///                     arity (ULEB). Entry 0 is always the return type (System.Void for void methods).
    ///   string table      count (ULEB), then per string: byte length (ULEB), XOR-encoded UTF-16LE bytes
    ///   instructions      instrLen bytes; each: opcode byte (permuted, see VmFormat.Permutation) + operands
    ///   exception table   excOff: count (ULEB), then per clause: flags u8 (0 catch, 1 finally), tryStart,
    ///                     tryEnd, handlerStart, handlerEnd (ULEB each), catch type (ULEB: 0 none, else ref index + 1)
    /// Any problem raises VmRefusedException (fail closed, before any code of the method runs).
    internal static class Blob
    {
        private const int KindType = (int)VRef.Type;
        private const int KindMethod = (int)VRef.Method;
        private const int KindField = (int)VRef.Field;

        internal static VmRefusedException Refuse(string message)
        {
            return new VmRefusedException("BsVm: " + message);
        }

        internal static VmMethod Decode(byte[] d, int expectedId, Module module)
        {
            if (d.Length < VmFormat.HeaderSize) throw Refuse("blob too short");
            for (int i = 0; i < 4; i++)
            {
                if (d[i] != VmFormat.BlobMagic[i]) throw Refuse("bad blob magic");
            }
            if (d[4] != VmFormat.FormatVersion) throw Refuse("unsupported format version " + d[4]);
            uint id = BitConverter.ToUInt32(d, 5);
            if (id != unchecked((uint)expectedId)) throw Refuse("method id mismatch");
            int maxStack = BitConverter.ToUInt16(d, 9);
            int numLocals = BitConverter.ToUInt16(d, 11);
            int numArgs = BitConverter.ToUInt16(d, 13);
            if (d[15] > 1) throw Refuse("bad return code");
            bool hasReturn = d[15] == 1;
            uint seed = BitConverter.ToUInt32(d, 16);
            long refOff = BitConverter.ToUInt32(d, 20);
            long excOff = BitConverter.ToUInt32(d, 24);
            long instrLen = BitConverter.ToUInt32(d, 28);

            byte[] stored = new byte[32];
            Array.Copy(d, 32, stored, 0, 32);
            byte[] actual = SHA256.HashData(new ReadOnlySpan<byte>(d, 64, d.Length - 64));
            for (int i = 0; i < 32; i++)
            {
                if (stored[i] != actual[i]) throw Refuse("hash mismatch (blob altered)");
            }

            Cursor c = new Cursor(d, 64, d.Length);
            int[] localRefs = new int[numLocals];
            for (int i = 0; i < numLocals; i++) localRefs[i] = c.U16();
            int[] argRefs = new int[numArgs];
            for (int i = 0; i < numArgs; i++) argRefs[i] = c.U16();
            if (c.Pos != refOff) throw Refuse("reference table offset mismatch");

            int refCount = c.Index();
            if (refCount < 1) throw Refuse("reference table lacks the return type");
            int[] kinds = new int[refCount];
            uint[] tokens = new uint[refCount];
            int[] names = new int[refCount];
            int[] arities = new int[refCount];
            for (int i = 0; i < refCount; i++)
            {
                kinds[i] = c.U8();
                tokens[i] = c.U32();
                names[i] = c.Index();
                arities[i] = c.Index();
            }

            int strCount = c.Index();
            string[] strings = new string[strCount];
            for (int i = 0; i < strCount; i++)
            {
                int bl = c.Index();
                if ((bl & 1) != 0) throw Refuse("string with odd byte length");
                int start = c.Pos;
                c.Skip(bl);
                byte[] plain = new byte[bl];
                for (int j = 0; j < bl; j++)
                {
                    plain[j] = (byte)(d[start + j] ^ VmFormat.XorKey(seed, start + j));
                }
                strings[i] = string.Intern(Encoding.Unicode.GetString(plain));
            }

            if (c.Pos + instrLen != excOff) throw Refuse("instruction length mismatch");
            if (excOff > d.Length) throw Refuse("exception table offset out of range");
            int instrStart = c.Pos;
            int instrEnd = (int)excOff;

            byte[] perm = VmFormat.Permutation(seed);
            byte[] inv = new byte[256];
            for (int i = 0; i < 256; i++) inv[perm[i]] = (byte)i;

            List<Ins> code = new List<Ins>();
            Cursor ic = new Cursor(d, instrStart, instrEnd);
            while (!ic.AtEnd)
            {
                int opi = inv[ic.U8()];
                if (opi >= (int)Enum.GetValues(typeof(VOp)).Length) throw Refuse("bad opcode");
                Ins ins = new Ins();
                ins.Op = (VOp)opi;
                DecodeOperands(ins, ic, numLocals, numArgs, strCount, refCount);
                code.Add(ins);
            }
            if (code.Count == 0) throw Refuse("empty method body");

            Cursor ec = new Cursor(d, instrEnd, d.Length);
            int excCount = ec.Index();
            Clause[] clauses = new Clause[excCount];
            int[] catchRefs = new int[excCount];
            for (int k = 0; k < excCount; k++)
            {
                int flags = ec.U8();
                int ts = ec.Index();
                int te = ec.Index();
                int hs = ec.Index();
                int he = ec.Index();
                int ct = ec.Index();
                if (flags > 1) throw Refuse("bad clause flags");
                if (!(ts < te && te <= code.Count && hs < he && he <= code.Count)) throw Refuse("bad clause range");
                if (flags == 0 && ct == 0) throw Refuse("catch clause without a type");
                if (flags == 1 && ct != 0) throw Refuse("finally clause with a type");
                if (ct != 0 && ct - 1 >= refCount) throw Refuse("catch type index out of range");
                clauses[k] = new Clause
                {
                    IsCatch = flags == 0,
                    TryStart = ts,
                    TryEnd = te,
                    HandlerStart = hs,
                    HandlerEnd = he,
                };
                catchRefs[k] = ct;
            }
            if (!ec.AtEnd) throw Refuse("trailing bytes after exception table");

            object[] refs = new object[refCount];
            for (int i = 0; i < refCount; i++)
            {
                if (names[i] >= strCount) throw Refuse("ref name index out of range");
                refs[i] = ResolveRef(module, kinds[i], tokens[i], strings[names[i]], arities[i]);
            }

            Type retType = refs[0] as Type;
            if (retType == null || kinds[0] != KindType) throw Refuse("entry 0 is not the return type");

            Type[] localTypes = new Type[numLocals];
            for (int i = 0; i < numLocals; i++) localTypes[i] = TypeRef(refs, kinds, localRefs[i]);
            Type[] argTypes = new Type[numArgs];
            for (int i = 0; i < numArgs; i++) argTypes[i] = TypeRef(refs, kinds, argRefs[i]);

            foreach (Ins ins in code) CheckOperand(ins, code.Count, refs, kinds);

            Clause[] finalClauses = new Clause[excCount];
            for (int k = 0; k < excCount; k++)
            {
                Clause cl = clauses[k];
                if (cl.IsCatch)
                {
                    cl.CatchType = TypeRef(refs, kinds, catchRefs[k] - 1);
                }
                finalClauses[k] = cl;
            }

            VmMethod m = new VmMethod();
            m.Id = expectedId;
            m.MaxStack = maxStack;
            m.NumLocals = numLocals;
            m.NumArgs = numArgs;
            m.HasReturn = hasReturn;
            m.RetType = retType;
            m.LocalTypes = localTypes;
            m.ArgTypes = argTypes;
            m.Code = code.ToArray();
            m.Clauses = finalClauses;
            m.Strings = strings;
            m.Refs = refs;
            return m;
        }

        private static void DecodeOperands(Ins ins, Cursor c, int numLocals, int numArgs, int strCount, int refCount)
        {
            switch (ins.Op)
            {
                case VOp.PushI4:
                {
                    long v = c.SLeb();
                    if (v != (int)v) throw Refuse("ldc.i4 operand out of range");
                    ins.L = v;
                    break;
                }
                case VOp.PushI8:
                    ins.L = c.SLeb();
                    break;
                case VOp.PushR4:
                    ins.D = BitConverter.Int32BitsToSingle((int)c.U32());
                    break;
                case VOp.PushR8:
                    ins.D = BitConverter.Int64BitsToDouble((long)c.U64());
                    break;
                case VOp.PushStr:
                    ins.A = c.Index();
                    if (ins.A >= strCount) throw Refuse("string index out of range");
                    break;
                case VOp.LdLoc:
                case VOp.StLoc:
                    ins.A = c.Index();
                    if (ins.A >= numLocals) throw Refuse("local index out of range");
                    break;
                case VOp.LdArg:
                case VOp.StArg:
                    ins.A = c.Index();
                    if (ins.A >= numArgs) throw Refuse("argument index out of range");
                    break;
                case VOp.Cmp:
                    ins.A = c.U8();
                    if (ins.A > (int)VCond.LeUn) throw Refuse("bad comparison condition");
                    break;
                case VOp.Conv:
                case VOp.ConvOvf:
                case VOp.ConvOvfUn:
                    ins.A = c.U8();
                    if (ins.A > (int)VConv.U) throw Refuse("bad conversion kind");
                    break;
                case VOp.Br:
                case VOp.BrTrue:
                case VOp.BrFalse:
                case VOp.Leave:
                    ins.A = c.Index();
                    break;
                case VOp.BrCmp:
                    ins.A = c.U8();
                    if (ins.A > (int)VCond.LeUn) throw Refuse("bad comparison condition");
                    ins.B = c.Index();
                    break;
                case VOp.Switch:
                {
                    int n = c.Index();
                    ins.T = new int[n];
                    for (int i = 0; i < n; i++) ins.T[i] = c.Index();
                    break;
                }
                case VOp.NewArr:
                case VOp.LdElem:
                case VOp.StElem:
                case VOp.Box:
                case VOp.UnboxAny:
                case VOp.CastClass:
                case VOp.IsInst:
                case VOp.LdToken:
                case VOp.LdFld:
                case VOp.StFld:
                case VOp.LdSFld:
                case VOp.StSFld:
                case VOp.Call:
                case VOp.CallVirt:
                case VOp.NewObj:
                case VOp.LdFtn:
                case VOp.LdVirtFtn:
                    ins.A = c.Index();
                    if (ins.A >= refCount) throw Refuse("reference index out of range");
                    break;
                default:
                    break;
            }
        }

        /// Checks that each operand refers to an object of the kind its opcode needs, and that branch targets exist.
        private static void CheckOperand(Ins ins, int count, object[] refs, int[] kinds)
        {
            switch (ins.Op)
            {
                case VOp.Br:
                case VOp.BrTrue:
                case VOp.BrFalse:
                case VOp.Leave:
                    if (ins.A >= count) throw Refuse("branch target out of range");
                    break;
                case VOp.BrCmp:
                    if (ins.A > (int)VCond.LeUn) throw Refuse("bad comparison condition");
                    if (ins.B >= count) throw Refuse("branch target out of range");
                    break;
                case VOp.Switch:
                    foreach (int t in ins.T)
                    {
                        if (t >= count) throw Refuse("switch target out of range");
                    }
                    break;
                case VOp.NewArr:
                case VOp.LdElem:
                case VOp.StElem:
                case VOp.Box:
                case VOp.UnboxAny:
                case VOp.CastClass:
                case VOp.IsInst:
                    if (!(refs[ins.A] is Type)) throw Refuse(ins.Op + " needs a type");
                    break;
                case VOp.LdFld:
                case VOp.StFld:
                case VOp.LdSFld:
                case VOp.StSFld:
                    if (!(refs[ins.A] is FieldInfo)) throw Refuse(ins.Op + " needs a field");
                    break;
                case VOp.Call:
                case VOp.CallVirt:
                case VOp.LdFtn:
                case VOp.LdVirtFtn:
                {
                    MethodBase mb = refs[ins.A] as MethodBase;
                    if (mb == null) throw Refuse(ins.Op + " needs a method");
                    if (ins.Op == VOp.CallVirt && mb is ConstructorInfo) throw Refuse("callvirt on a constructor");
                    if ((ins.Op == VOp.LdFtn || ins.Op == VOp.LdVirtFtn) && !(mb is MethodInfo)) throw Refuse("ldftn needs a method");
                    break;
                }
                case VOp.NewObj:
                    if (!(refs[ins.A] is ConstructorInfo)) throw Refuse("newobj needs a constructor");
                    break;
                case VOp.LdToken:
                    if (!(refs[ins.A] is Type || refs[ins.A] is FieldInfo || refs[ins.A] is MethodBase))
                        throw Refuse("ldtoken needs a type, field or method");
                    break;
            }
        }

        private static Type TypeRef(object[] refs, int[] kinds, int index)
        {
            if (index < 0 || index >= refs.Length || kinds[index] != KindType) throw Refuse("type reference expected");
            return (Type)refs[index];
        }

        private static object ResolveRef(Module module, int kind, uint token, string name, int arity)
        {
            int tok = unchecked((int)token);
            try
            {
                switch (kind)
                {
                    case KindType:
                    {
                        Type t = module.ResolveType(tok);
                        if (name.Length != 0 && t.Name != name) throw Refuse("type name mismatch: " + name);
                        return t;
                    }
                    case KindMethod:
                    {
                        MethodBase mb = module.ResolveMethod(tok);
                        if (mb.Name != name) throw Refuse("method name mismatch: " + name);
                        int ga = mb.IsGenericMethod ? mb.GetGenericArguments().Length : 0;
                        if (ga != arity) throw Refuse("method arity mismatch: " + name);
                        return mb;
                    }
                    case KindField:
                    {
                        FieldInfo fi = module.ResolveField(tok);
                        if (fi.Name != name) throw Refuse("field name mismatch: " + name);
                        return fi;
                    }
                    default:
                        throw Refuse("bad reference kind " + kind);
                }
            }
            catch (VmRefusedException)
            {
                throw;
            }
            catch (Exception e)
            {
                throw Refuse("cannot resolve reference " + name + ": " + e.Message);
            }
        }
    }

    /// Bounds-checked little-endian reader over a blob.
    internal sealed class Cursor
    {
        private readonly byte[] _d;
        private readonly int _end;
        public int Pos;

        public Cursor(byte[] d, int pos, int end)
        {
            _d = d;
            Pos = pos;
            _end = end;
        }

        public bool AtEnd { get { return Pos >= _end; } }

        private void Need(long n)
        {
            if (n < 0 || Pos + n > _end) throw Blob.Refuse("truncated blob");
        }

        public void Skip(int n)
        {
            Need(n);
            Pos += n;
        }

        public int U8()
        {
            Need(1);
            return _d[Pos++];
        }

        public int U16()
        {
            Need(2);
            int v = _d[Pos] | (_d[Pos + 1] << 8);
            Pos += 2;
            return v;
        }

        public uint U32()
        {
            Need(4);
            uint v = BitConverter.ToUInt32(_d, Pos);
            Pos += 4;
            return v;
        }

        public ulong U64()
        {
            Need(8);
            ulong v = BitConverter.ToUInt64(_d, Pos);
            Pos += 8;
            return v;
        }

        public ulong ULeb()
        {
            ulong r = 0;
            int shift = 0;
            while (true)
            {
                int b = U8();
                if (shift > 63) throw Blob.Refuse("LEB128 too long");
                r |= (ulong)(b & 0x7F) << shift;
                if ((b & 0x80) == 0) return r;
                shift += 7;
            }
        }

        /// A count or index: a ULEB128 that must fit in int.
        public int Index()
        {
            ulong v = ULeb();
            if (v > int.MaxValue) throw Blob.Refuse("index too large");
            return (int)v;
        }

        public long SLeb()
        {
            long r = 0;
            int shift = 0;
            int b;
            do
            {
                if (shift > 63) throw Blob.Refuse("LEB128 too long");
                b = U8();
                r |= (long)(b & 0x7F) << shift;
                shift += 7;
            } while ((b & 0x80) != 0);
            if (shift < 64 && (b & 0x40) != 0) r |= -1L << shift;
            return r;
        }
    }
}
