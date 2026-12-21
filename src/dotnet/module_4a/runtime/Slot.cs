using System;

namespace BsVm.Runtime
{
    /// Value kind of an evaluation-stack slot. Int32-family values use I4, int64 and native int use I8,
    /// float32 and float64 use R4 and R8 (F holds the value, R4 already rounded to float), everything
    /// else (object references, null, boxed value types) uses O.
    internal enum SK : byte { I4, I8, R4, R8, O }

    /// One evaluation-stack, local or argument value. Int4 values are kept sign-extended from 32 bits
    /// (a uint is kept as its 32-bit pattern), so every operation can read I as the int32 value.
    internal struct Slot
    {
        public SK K;
        public long I;
        public double F;
        public object O;

        public bool IsFloat { get { return K == SK.R4 || K == SK.R8; } }

        public static Slot Int4(long v)
        {
            Slot s = new Slot();
            s.K = SK.I4;
            s.I = (int)v;
            return s;
        }

        public static Slot Int8(long v)
        {
            Slot s = new Slot();
            s.K = SK.I8;
            s.I = v;
            return s;
        }

        public static Slot Float4(double v)
        {
            Slot s = new Slot();
            s.K = SK.R4;
            s.F = (float)v;
            return s;
        }

        public static Slot Float8(double v)
        {
            Slot s = new Slot();
            s.K = SK.R8;
            s.F = v;
            return s;
        }

        public static Slot Ref(object o)
        {
            Slot s = new Slot();
            s.K = SK.O;
            s.O = o;
            return s;
        }

        /// Slot for a value whose static type is t (a call result, an array element, a field value).
        /// Value types are converted to their stack form; reference types are kept as objects.
        public static Slot FromTyped(object o, Type t)
        {
            if (t != null && t.IsValueType) return FromBoxed(o);
            return Ref(o);
        }

        /// Default value of a local of type t (zero-initialised, as with InitLocals).
        public static Slot DefaultFor(Type t)
        {
            if (t == null || !t.IsValueType) return Ref(null);
            if (t.IsEnum) t = Enum.GetUnderlyingType(t);
            if (t == typeof(bool) || t == typeof(char) || t == typeof(sbyte) || t == typeof(byte)
                || t == typeof(short) || t == typeof(ushort) || t == typeof(int) || t == typeof(uint))
                return Int4(0);
            if (t == typeof(long) || t == typeof(ulong) || t == typeof(IntPtr) || t == typeof(UIntPtr))
                return Int8(0);
            if (t == typeof(float)) return Float4(0);
            if (t == typeof(double)) return Float8(0);
            return Ref(Activator.CreateInstance(t));
        }

        /// Converts a boxed value of unknown static type into a slot (used only where the type is unknown).
        public static Slot FromBoxed(object o)
        {
            if (o == null) return Ref(null);
            switch (o)
            {
                case int i: return Int4(i);
                case bool b: return Int4(b ? 1 : 0);
                case char c: return Int4(c);
                case sbyte sb: return Int4(sb);
                case byte by: return Int4(by);
                case short sh: return Int4(sh);
                case ushort us: return Int4(us);
                case uint ui: return Int4(ui);
                case long l: return Int8(l);
                case ulong ul: return Int8((long)ul);
                case IntPtr ip: return Int8(ip.ToInt64());
                case UIntPtr up: return Int8((long)up.ToUInt64());
                case float fl: return Float4(fl);
                case double db: return Float8(db);
            }
            Type t = o.GetType();
            if (t.IsEnum) return FromBoxed(Convert.ChangeType(o, Enum.GetUnderlyingType(t)));
            return Ref(o);
        }

        /// Converts a slot to the boxed value of static type t (call arguments and returns).
        public static object ToBoxed(Slot s, Type t)
        {
            if (t == null) return s.K == SK.O ? s.O : (object)s.I;
            if (t == typeof(int)) return (int)s.I;
            if (t == typeof(bool)) return s.I != 0;
            if (t == typeof(long)) return s.I;
            if (t == typeof(double)) return s.F;
            if (t == typeof(float)) return (float)s.F;
            if (t == typeof(uint)) return (uint)s.I;
            if (t == typeof(char)) return (char)s.I;
            if (t == typeof(sbyte)) return (sbyte)s.I;
            if (t == typeof(byte)) return (byte)s.I;
            if (t == typeof(short)) return (short)s.I;
            if (t == typeof(ushort)) return (ushort)s.I;
            if (t == typeof(ulong)) return (ulong)s.I;
            if (t == typeof(IntPtr)) return new IntPtr(s.I);
            if (t == typeof(UIntPtr)) return new UIntPtr((ulong)s.I);
            if (t.IsEnum) return Enum.ToObject(t, ToBoxed(s, Enum.GetUnderlyingType(t)));
            return s.O;
        }

        public static bool Truthy(Slot s)
        {
            switch (s.K)
            {
                case SK.I4:
                case SK.I8: return s.I != 0;
                case SK.R4:
                case SK.R8: return s.F != 0.0;
                default: return s.O != null;
            }
        }
    }
}
