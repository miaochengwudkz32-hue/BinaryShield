using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Runtime.CompilerServices;
using BsVm.Format;

namespace BsVm.Runtime
{
    /// Raised when a protected method cannot run: missing or altered blob, unknown format, unresolved
    /// reference. It is raised before any instruction of the method executes (fail closed).
    public sealed class VmRefusedException : Exception
    {
        public VmRefusedException(string message) : base(message) { }
    }

    /// Entry point called by the stub that replaces a protected method body (spec section 8.5).
    public static class Vm
    {
        private static readonly object Gate = new object();
        private static readonly Dictionary<Assembly, AsmTable> Tables = new Dictionary<Assembly, AsmTable>();

        /// owner: the declaring type of the protected method (the stub loads it with ldtoken).
        /// methodId: the id the rewriter assigned. args: all IL arguments, `this` first for instance methods, boxed.
        public static object Execute(RuntimeTypeHandle owner, int methodId, object[] args)
        {
            Type ownerType = Type.GetTypeFromHandle(owner);
            if (ownerType == null) throw new VmRefusedException("BsVm: owner type not found");
            VmMethod m = TableFor(ownerType.Assembly).Get(methodId, ownerType.Module);
            if (args == null || args.Length != m.NumArgs)
            {
                throw new VmRefusedException("BsVm: argument count mismatch for method " + methodId);
            }
            Frame f = new Frame(m);
            for (int i = 0; i < args.Length; i++)
            {
                f.Args[i] = Slot.FromTyped(args[i], m.ArgTypes[i]);
            }
            Slot result = Interp.Run(f, 0, false);
            return m.HasReturn ? Slot.ToBoxed(result, m.RetType) : null;
        }

        private static AsmTable TableFor(Assembly asm)
        {
            lock (Gate)
            {
                AsmTable t;
                if (!Tables.TryGetValue(asm, out t))
                {
                    t = AsmTable.Load(asm);
                    Tables.Add(asm, t);
                }
                return t;
            }
        }
    }

    /// The blob resource of one assembly, with its index and a cache of decoded methods.
    internal sealed class AsmTable
    {
        private readonly byte[] _data;
        private readonly Dictionary<int, long[]> _index;   // method id -> {offset, length}
        private readonly Dictionary<int, VmMethod> _cache = new Dictionary<int, VmMethod>();

        private AsmTable(byte[] data, Dictionary<int, long[]> index)
        {
            _data = data;
            _index = index;
        }

        /// Resource layout: "BSVX", count u32, count x {methodId u32, offset u32, length u32}, then the blobs.
        /// Offsets are absolute within the resource.
        public static AsmTable Load(Assembly asm)
        {
            byte[] data;
            using (Stream s = asm.GetManifestResourceStream(VmFormat.BlobResourceName))
            {
                if (s == null) throw new VmRefusedException("BsVm: no protected blob resource in " + asm.GetName().Name);
                using (MemoryStream ms = new MemoryStream())
                {
                    s.CopyTo(ms);
                    data = ms.ToArray();
                }
            }
            if (data.Length < 8) throw new VmRefusedException("BsVm: blob index too short");
            for (int i = 0; i < 4; i++)
            {
                if (data[i] != VmFormat.IndexMagic[i]) throw new VmRefusedException("BsVm: bad blob index magic");
            }
            long count = BitConverter.ToUInt32(data, 4);
            if (8 + 12 * count > data.Length) throw new VmRefusedException("BsVm: blob index truncated");
            Dictionary<int, long[]> index = new Dictionary<int, long[]>();
            for (int i = 0; i < count; i++)
            {
                int at = 8 + 12 * i;
                int id = unchecked((int)BitConverter.ToUInt32(data, at));
                long off = BitConverter.ToUInt32(data, at + 4);
                long len = BitConverter.ToUInt32(data, at + 8);
                if (off + len > data.Length) throw new VmRefusedException("BsVm: blob out of range");
                index[id] = new long[] { off, len };
            }
            return new AsmTable(data, index);
        }

        public VmMethod Get(int id, Module module)
        {
            lock (_cache)
            {
                VmMethod m;
                if (_cache.TryGetValue(id, out m)) return m;
                long[] e;
                if (!_index.TryGetValue(id, out e)) throw new VmRefusedException("BsVm: no blob for method " + id);
                byte[] blob = new byte[e[1]];
                Array.Copy(_data, e[0], blob, 0, e[1]);
                m = Blob.Decode(blob, id, module);
                _cache[id] = m;
                return m;
            }
        }
    }
}
