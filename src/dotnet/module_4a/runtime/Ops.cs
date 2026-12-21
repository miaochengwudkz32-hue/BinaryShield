using System;
using BsVm.Format;

namespace BsVm.Runtime
{
    /// Arithmetic, comparison and conversion with the semantics of ECMA-335 as the CLR JIT implements them.
    /// C# operators are used where they match the IL instruction (they throw the same exception types).
    internal static class Ops
    {
        internal static InvalidProgramException Bad(string what)
        {
            return new InvalidProgramException("BsVm: " + what);
        }

        public static Slot Arith(VOp op, Slot a, Slot b)
        {
            if (a.K == SK.O || b.K == SK.O) throw Bad("arithmetic on object");
            if (a.IsFloat || b.IsFloat)
            {
                if (!(a.IsFloat && b.IsFloat)) throw Bad("mixed float and integer operands");
                double x = a.F, y = b.F, r;
                switch (op)
                {
                    case VOp.Add: r = x + y; break;
                    case VOp.Sub: r = x - y; break;
                    case VOp.Mul: r = x * y; break;
                    case VOp.Div: r = x / y; break;
                    case VOp.Rem: r = x % y; break;
                    default: throw Bad("float operation " + op);
                }
                return (a.K == SK.R4 && b.K == SK.R4) ? Slot.Float4(r) : Slot.Float8(r);
            }
            switch (op)
            {
                case VOp.Shl:
                case VOp.Shr:
                case VOp.ShrUn:
                    return Shift(op, a, b);
            }
            if (a.K == SK.I8 || b.K == SK.I8) return Wide(op, a.I, b.I);
            return Narrow(op, (int)a.I, (int)b.I);
        }

        private static Slot Shift(VOp op, Slot a, Slot b)
        {
            int n = (int)b.I;
            if (a.K == SK.I8)
            {
                long x = a.I;
                switch (op)
                {
                    case VOp.Shl: return Slot.Int8(x << n);
                    case VOp.Shr: return Slot.Int8(x >> n);
                    default: return Slot.Int8((long)((ulong)x >> n));
                }
            }
            int xi = (int)a.I;
            switch (op)
            {
                case VOp.Shl: return Slot.Int4(xi << n);
                case VOp.Shr: return Slot.Int4(xi >> n);
                default: return Slot.Int4((int)((uint)xi >> n));
            }
        }

        private static Slot Wide(VOp op, long x, long y)
        {
            switch (op)
            {
                case VOp.Add: return Slot.Int8(x + y);
                case VOp.Sub: return Slot.Int8(x - y);
                case VOp.Mul: return Slot.Int8(x * y);
                case VOp.Div: return Slot.Int8(x / y);
                case VOp.DivUn: return Slot.Int8((long)((ulong)x / (ulong)y));
                case VOp.Rem: return Slot.Int8(x % y);
                case VOp.RemUn: return Slot.Int8((long)((ulong)x % (ulong)y));
                case VOp.And: return Slot.Int8(x & y);
                case VOp.Or: return Slot.Int8(x | y);
                case VOp.Xor: return Slot.Int8(x ^ y);
                case VOp.AddOvf: return Slot.Int8(checked(x + y));
                case VOp.AddOvfUn: return Slot.Int8((long)checked((ulong)x + (ulong)y));
                case VOp.SubOvf: return Slot.Int8(checked(x - y));
                case VOp.SubOvfUn: return Slot.Int8((long)checked((ulong)x - (ulong)y));
                case VOp.MulOvf: return Slot.Int8(checked(x * y));
                case VOp.MulOvfUn: return Slot.Int8((long)checked((ulong)x * (ulong)y));
                default: throw Bad("integer operation " + op);
            }
        }

        private static Slot Narrow(VOp op, int x, int y)
        {
            switch (op)
            {
                case VOp.Add: return Slot.Int4(x + y);
                case VOp.Sub: return Slot.Int4(x - y);
                case VOp.Mul: return Slot.Int4(x * y);
                case VOp.Div: return Slot.Int4(x / y);
                case VOp.DivUn: return Slot.Int4((int)((uint)x / (uint)y));
                case VOp.Rem: return Slot.Int4(x % y);
                case VOp.RemUn: return Slot.Int4((int)((uint)x % (uint)y));
                case VOp.And: return Slot.Int4(x & y);
                case VOp.Or: return Slot.Int4(x | y);
                case VOp.Xor: return Slot.Int4(x ^ y);
                case VOp.AddOvf: return Slot.Int4(checked(x + y));
                case VOp.AddOvfUn: return Slot.Int4((int)checked((uint)x + (uint)y));
                case VOp.SubOvf: return Slot.Int4(checked(x - y));
                case VOp.SubOvfUn: return Slot.Int4((int)checked((uint)x - (uint)y));
                case VOp.MulOvf: return Slot.Int4(checked(x * y));
                case VOp.MulOvfUn: return Slot.Int4((int)checked((uint)x * (uint)y));
                default: throw Bad("integer operation " + op);
            }
        }

        public static Slot Not(Slot a)
        {
            if (a.K == SK.I8) return Slot.Int8(~a.I);
            if (a.K == SK.I4) return Slot.Int4(~(int)a.I);
            throw Bad("not on non-integer");
        }

        public static Slot Neg(Slot a)
        {
            switch (a.K)
            {
                case SK.I8: return Slot.Int8(unchecked(-a.I));
                case SK.I4: return Slot.Int4(unchecked(-(int)a.I));
                case SK.R4: return Slot.Float4(-a.F);
                case SK.R8: return Slot.Float8(-a.F);
                default: throw Bad("neg on object");
            }
        }

        public static void CheckFinite(Slot a)
        {
            if (!a.IsFloat) throw Bad("ckfinite on non-float");
            if (double.IsNaN(a.F) || double.IsInfinity(a.F)) throw new ArithmeticException();
        }

        public static bool Compare(VCond c, Slot a, Slot b)
        {
            if (a.K == SK.O || b.K == SK.O)
            {
                if (a.K != SK.O || b.K != SK.O) throw Bad("compare object with number");
                bool same = ReferenceEquals(a.O, b.O);
                if (c == VCond.Eq) return same;
                if (c == VCond.NeUn) return !same;
                throw Bad("ordered comparison of objects");
            }
            if (a.IsFloat || b.IsFloat)
            {
                if (!(a.IsFloat && b.IsFloat)) throw Bad("compare float with integer");
                double x = a.F, y = b.F;
                switch (c)
                {
                    case VCond.Eq: return x == y;
                    case VCond.NeUn: return !(x == y);
                    case VCond.Gt: return x > y;
                    case VCond.GtUn: return !(x <= y);
                    case VCond.Ge: return x >= y;
                    case VCond.GeUn: return !(x < y);
                    case VCond.Lt: return x < y;
                    case VCond.LtUn: return !(x >= y);
                    case VCond.Le: return x <= y;
                    case VCond.LeUn: return !(x > y);
                }
                throw Bad("bad condition");
            }
            if (a.K == SK.I8 || b.K == SK.I8)
            {
                long x = a.I, y = b.I;
                ulong ux = (ulong)x, uy = (ulong)y;
                switch (c)
                {
                    case VCond.Eq: return x == y;
                    case VCond.NeUn: return x != y;
                    case VCond.Gt: return x > y;
                    case VCond.GtUn: return ux > uy;
                    case VCond.Ge: return x >= y;
                    case VCond.GeUn: return ux >= uy;
                    case VCond.Lt: return x < y;
                    case VCond.LtUn: return ux < uy;
                    case VCond.Le: return x <= y;
                    case VCond.LeUn: return ux <= uy;
                }
                throw Bad("bad condition");
            }
            int xi = (int)a.I, yi = (int)b.I;
            uint uxi = (uint)xi, uyi = (uint)yi;
            switch (c)
            {
                case VCond.Eq: return xi == yi;
                case VCond.NeUn: return xi != yi;
                case VCond.Gt: return xi > yi;
                case VCond.GtUn: return uxi > uyi;
                case VCond.Ge: return xi >= yi;
                case VCond.GeUn: return uxi >= uyi;
                case VCond.Lt: return xi < yi;
                case VCond.LtUn: return uxi < uyi;
                case VCond.Le: return xi <= yi;
                case VCond.LeUn: return uxi <= uyi;
            }
            throw Bad("bad condition");
        }

        /// conv / conv.ovf / conv.ovf.un. ovf = checked conversion; un = source is treated as unsigned.
        public static Slot Conv(Slot a, VConv k, bool ovf, bool un)
        {
            if (a.K == SK.O) throw Bad("conversion of object");
            if (a.IsFloat)
            {
                double d = a.F;
                switch (k)
                {
                    case VConv.R4: return Slot.Float4(d);
                    case VConv.R8:
                    case VConv.RUn: return Slot.Float8(d);
                }
                return ovf ? CheckedFromFloat(d, k) : NarrowFromFloat(d, k);
            }
            bool srcI4 = a.K == SK.I4;
            switch (k)
            {
                case VConv.R4:
                {
                    float f = un ? (srcI4 ? (float)(uint)a.I : (float)(ulong)a.I) : (float)a.I;
                    return Slot.Float4(f);
                }
                case VConv.R8:
                    return Slot.Float8(a.I);
                case VConv.RUn:
                    return Slot.Float8(srcI4 ? (double)(uint)a.I : (double)(ulong)a.I);
            }
            if (!ovf)
            {
                switch (k)
                {
                    case VConv.I1: return Slot.Int4((sbyte)a.I);
                    case VConv.U1: return Slot.Int4((byte)a.I);
                    case VConv.I2: return Slot.Int4((short)a.I);
                    case VConv.U2: return Slot.Int4((ushort)a.I);
                    case VConv.I4: return Slot.Int4((int)a.I);
                    case VConv.U4: return Slot.Int4((int)(uint)a.I);
                    case VConv.I8:
                    case VConv.I: return Slot.Int8(a.I);
                    case VConv.U8:
                    case VConv.U: return Slot.Int8(srcI4 ? (long)(uint)a.I : a.I);
                }
                throw Bad("bad conversion kind");
            }
            if (!un)
            {
                long s = a.I;
                switch (k)
                {
                    case VConv.I1: return Slot.Int4(checked((sbyte)s));
                    case VConv.U1: return Slot.Int4(checked((byte)s));
                    case VConv.I2: return Slot.Int4(checked((short)s));
                    case VConv.U2: return Slot.Int4(checked((ushort)s));
                    case VConv.I4: return Slot.Int4(checked((int)s));
                    case VConv.U4: return Slot.Int4((int)checked((uint)s));
                    case VConv.I8:
                    case VConv.I: return Slot.Int8(s);
                    case VConv.U8:
                    case VConv.U: return Slot.Int8((long)checked((ulong)s));
                }
                throw Bad("bad conversion kind");
            }
            ulong u = srcI4 ? (ulong)(uint)a.I : (ulong)a.I;
            switch (k)
            {
                case VConv.I1: return Slot.Int4(checked((sbyte)u));
                case VConv.U1: return Slot.Int4(checked((byte)u));
                case VConv.I2: return Slot.Int4(checked((short)u));
                case VConv.U2: return Slot.Int4(checked((ushort)u));
                case VConv.I4: return Slot.Int4(checked((int)u));
                case VConv.U4: return Slot.Int4((int)checked((uint)u));
                case VConv.I8:
                case VConv.I: return Slot.Int8(checked((long)u));
                case VConv.U8:
                case VConv.U: return Slot.Int8((long)u);
            }
            throw Bad("bad conversion kind");
        }

        private static Slot NarrowFromFloat(double d, VConv k)
        {
            switch (k)
            {
                case VConv.I1: return Slot.Int4((sbyte)(int)d);
                case VConv.U1: return Slot.Int4((byte)(int)d);
                case VConv.I2: return Slot.Int4((short)(int)d);
                case VConv.U2: return Slot.Int4((ushort)(int)d);
                case VConv.I4: return Slot.Int4((int)d);
                case VConv.U4: return Slot.Int4((int)(uint)d);
                case VConv.I8:
                case VConv.I: return Slot.Int8((long)d);
                case VConv.U8:
                case VConv.U: return Slot.Int8((long)(ulong)d);
            }
            throw Bad("bad conversion kind");
        }

        private static Slot CheckedFromFloat(double d, VConv k)
        {
            switch (k)
            {
                case VConv.I1: return Slot.Int4(checked((sbyte)checked((int)d)));
                case VConv.U1: return Slot.Int4(checked((byte)checked((int)d)));
                case VConv.I2: return Slot.Int4(checked((short)checked((int)d)));
                case VConv.U2: return Slot.Int4(checked((ushort)checked((int)d)));
                case VConv.I4: return Slot.Int4(checked((int)d));
                case VConv.U4: return Slot.Int4((int)checked((uint)d));
                case VConv.I8:
                case VConv.I: return Slot.Int8(checked((long)d));
                case VConv.U8:
                case VConv.U: return Slot.Int8((long)checked((ulong)d));
            }
            throw Bad("bad conversion kind");
        }
    }
}
