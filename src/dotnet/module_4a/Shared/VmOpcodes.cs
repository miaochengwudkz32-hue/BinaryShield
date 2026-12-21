// Shared by module_4a (writer) and BsVm.Runtime (reader). This file is the one definition of the
// instruction set and of the blob constants (spec section 8.3). Both projects compile it through
// their .csproj (Compile Include), so the two sides cannot disagree.
using System;

namespace BsVm.Format
{
    /// Instruction set. The numbers are the IDs before the per-build permutation (spec 8.3).
    public enum VOp : byte
    {
        Nop = 0,
        PushI4, PushI8, PushR4, PushR8, PushNull, PushStr,
        Dup, Pop,
        LdLoc, StLoc, LdArg, StArg,
        Add, Sub, Mul, Div, DivUn, Rem, RemUn, And, Or, Xor, Not, Neg, Shl, Shr, ShrUn,
        AddOvf, AddOvfUn, SubOvf, SubOvfUn, MulOvf, MulOvfUn, CkFinite,
        Cmp, Conv, ConvOvf, ConvOvfUn,
        Br, BrTrue, BrFalse, BrCmp, Switch,
        Ret, Leave, EndFinally, Throw, Rethrow,
        NewArr, LdLen, LdElem, StElem, LdFld, StFld, LdSFld, StSFld,
        Box, UnboxAny, CastClass, IsInst, LdToken,
        Call, CallVirt, NewObj, LdFtn, LdVirtFtn
    }

    /// Comparison condition (CMP and BRCMP operand). The ".un" forms follow ECMA-335 for NaN.
    public enum VCond : byte { Eq, NeUn, Gt, GtUn, Ge, GeUn, Lt, LtUn, Le, LeUn }

    /// Conversion target (CONV, CONV_OVF, CONV_OVF_UN operand).
    public enum VConv : byte { I1, U1, I2, U2, I4, U4, I8, U8, R4, R8, RUn, I, U }

    /// Kind of an entry in a blob's reference table.
    public enum VRef : byte { Type = 1, Method = 2, Field = 3 }

    public static class VmFormat
    {
        public const string BlobResourceName = "BsVm.Blobs.bin";
        public const string RuntimeAssemblyName = "BsVm.Runtime";
        public const int FormatVersion = 1;
        public const int HeaderSize = 64;
        public const uint NoRef = 0xFFFFFFFFu;

        public static readonly byte[] BlobMagic = { (byte)'B', (byte)'S', (byte)'V', (byte)'M' };
        public static readonly byte[] IndexMagic = { (byte)'B', (byte)'S', (byte)'V', (byte)'X' };

        /// Opcode permutation from a seed. Not a secret: it only raises the cost of reading the format.
        public static byte[] Permutation(uint seed)
        {
            byte[] p = new byte[256];
            for (int i = 0; i < 256; i++) p[i] = (byte)i;
            uint s = seed ^ 0x9E3779B9u;
            for (int i = 255; i > 0; i--)
            {
                s = unchecked(s * 1664525u + 1013904223u);
                int j = (int)((s >> 8) % (uint)(i + 1));
                byte t = p[i];
                p[i] = p[j];
                p[j] = t;
            }
            return p;
        }

        /// Key byte for the XOR-encoded string table. position = byte offset inside the blob.
        public static byte XorKey(uint seed, int position)
        {
            unchecked
            {
                uint v = (seed >> (8 * (position & 3))) ^ (uint)(0xA7 + 13 * (position >> 2));
                return (byte)v;
            }
        }
    }
}
