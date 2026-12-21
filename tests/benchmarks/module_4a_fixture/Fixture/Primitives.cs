using System;

namespace Fixture
{
    // D13 (b) narrow rule (spec section 9, D13; section 7 ADDR row). Each method calls ToString(), GetHashCode() or
    // Equals(object) on a primitive through an address: ldloca, ldarga, ldflda, ldsflda or ldelema. Roslyn emits
    // exactly these sequences for `x.ToString()` on a value-type variable. These methods are the positive cases.
    // CompareOnly holds the negative cases (CompareTo and Equals(int) are not virtual Object methods, so they stay ADDR).
    // The benchmark selects Fixture.Primitives|* for the rewrite test, and Fixture.Primitives|CompareOnly for the refusal test.
    public sealed class Primitives
    {
        private int field = 9;
        private static long sfield = -4;

        public static string LocalAndArg(int a, long b)
        {
            int x = a + 1;
            long y = b * 2;
            return x.ToString() + "|" + y.ToString() + "|" + a.ToString() + "|" + b.ToString();
        }

        public static string Hashes(int a, double d)
        {
            int x = a * 3;
            long y = a - 100L;
            return x.GetHashCode().ToString() + "|" + y.GetHashCode().ToString() + "|" + d.GetHashCode().ToString();
        }

        public static string Equality(int a, long b)
        {
            int x = a + 2;
            bool e1 = x.Equals((object)7);
            int k = a + 2;
            bool e2 = x.Equals((object)k);
            long y = b;
            bool e3 = y.Equals((object)b);
            bool e4 = y.Equals((object)"not a number");
            return (e1 ? "T" : "F") + (e2 ? "T" : "F") + (e3 ? "T" : "F") + (e4 ? "T" : "F");
        }

        public string InstanceField()
        {
            return field.ToString() + "|" + sfield.ToString() + "|" + field.GetHashCode();
        }

        public static string ArrayElem(int[] xs)
        {
            return xs[1].ToString() + "|" + xs[0].GetHashCode().ToString();
        }

        public static string CompareOnly(int a)
        {
            int x = a;
            return x.CompareTo(5).ToString();
        }

        public static string EqualsInt(int a)
        {
            int x = a;
            return x.Equals(5) ? "yes" : "no";
        }
    }
}
