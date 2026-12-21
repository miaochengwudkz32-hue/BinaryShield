using System;
using System.Text;

namespace Fixture
{
    // Supported families (spec section 7, classes A to C). The benchmark selects every method here.
    // Keep this class free of: ldloca / ldarga / ldflda / ldsflda / ldelema, ref and out,
    // lock, async, yield, unsafe code, and foreach over struct enumerators.
    // Value types are turned into text only through Helpers.S (see Support.cs): "x + ..." on an int
    // local and x.ToString() both compile to ldloca, so they are not used here.
    // G0.06 checks this mechanically.
    public static class Scenarios
    {
        public static string Consts()
        {
            int a = 7;
            int b = 300;
            int c = -2;
            long d = 5000000000L;
            float e = 1.5f;
            double f = 2.25;
            object n = null;
            int g = (a = b);
            Helpers.Ident(a);
            return Helpers.S(a) + "," + Helpers.S(b) + "," + Helpers.S(c) + "," + Helpers.S(d) + "," + Helpers.S(e) + "," + Helpers.S(f) + "," + Helpers.S(n == null) + "," + Helpers.S(g);
        }

        public static string LocalsArgs(int p, long q)
        {
            int x = p;
            long y = q;
            x = x + 1;
            p = p * 2;
            y = y - 1;
            return Helpers.S(x) + " " + Helpers.S(p) + " " + Helpers.S(y) + " " + Helpers.S(q);
        }

        public static string IntArith(int a, int b)
        {
            int sum = a + b;
            int diff = a - b;
            int prod = a * b;
            int quot = a / b;
            int rem = a % b;
            int band = a & b;
            int bor = a | b;
            int bxor = a ^ b;
            int bnot = ~a;
            int neg = -a;
            int shl = a << b;
            int shr = a >> b;
            return Helpers.S(sum) + " " + Helpers.S(diff) + " " + Helpers.S(prod) + " " + Helpers.S(quot) + " " + Helpers.S(rem) + " " + Helpers.S(band) + " " + Helpers.S(bor) + " " + Helpers.S(bxor) + " " + Helpers.S(bnot) + " " + Helpers.S(neg) + " " + Helpers.S(shl) + " " + Helpers.S(shr);
        }

        public static string UnsignedArith(uint a, uint b)
        {
            uint quot = a / b;
            uint rem = a % b;
            uint shr = a >> 1;
            return Helpers.S(quot) + " " + Helpers.S(rem) + " " + Helpers.S(shr);
        }

        public static string LongArith(long a, long b)
        {
            long sum = a + b;
            long diff = a - b;
            long prod = a * b;
            long quot = a / b;
            long rem = a % b;
            long band = a & b;
            long bor = a | b;
            long bxor = a ^ b;
            return Helpers.S(sum) + " " + Helpers.S(diff) + " " + Helpers.S(prod) + " " + Helpers.S(quot) + " " + Helpers.S(rem) + " " + Helpers.S(band) + " " + Helpers.S(bor) + " " + Helpers.S(bxor);
        }

        public static string FloatArith(double x, float y)
        {
            double sum = x + 1.0;
            double diff = x - 0.5;
            double prod = x * 2.0;
            double quot = x / 4.0;
            double rem = x % 3.0;
            float z = y * 2.0f;
            float w = y + 0.25f;
            double back = (double)y / 3.0;
            float narrow = (float)x;
            return Helpers.S(sum) + " " + Helpers.S(diff) + " " + Helpers.S(prod) + " " + Helpers.S(quot) + " " + Helpers.S(rem) + " " + Helpers.S(z) + " " + Helpers.S(w) + " " + Helpers.S(back) + " " + Helpers.S(narrow);
        }

        public static string Compare(int a, int b, double x, double y)
        {
            bool eq = a == b;
            bool gt = a > b;
            bool lt = a < b;
            bool ugt = (uint)a > (uint)b;
            bool ult = (uint)a < (uint)b;
            bool dgt = x > y;
            bool dnle = !(x <= y);
            return Helpers.S(eq) + " " + Helpers.S(gt) + " " + Helpers.S(lt) + " " + Helpers.S(ugt) + " " + Helpers.S(ult) + " " + Helpers.S(dgt) + " " + Helpers.S(dnle);
        }

        public static string Conversions(int a, long b, double d)
        {
            sbyte i1 = (sbyte)a;
            byte u1 = (byte)a;
            short i2 = (short)a;
            ushort u2 = (ushort)a;
            int i4 = (int)b;
            uint u4 = (uint)b;
            long i8 = (long)a;
            ulong u8 = (ulong)b;
            float r4 = (float)d;
            double r8 = (double)a;
            double rUn = (double)(uint)a;
            nint ni = (nint)a;
            nuint nu = (nuint)(uint)a;
            ulong u8Un = (ulong)(uint)a;
            return Helpers.S((int)i1) + " " + Helpers.S((int)u1) + " " + Helpers.S((int)i2) + " " + Helpers.S((int)u2) + " " + Helpers.S(i4) + " " + Helpers.S(u4) + " " + Helpers.S(i8) + " " + Helpers.S(u8) + " " + Helpers.S(r4) + " " + Helpers.S(r8) + " " + Helpers.S(rUn) + " " + Helpers.S((long)ni) + " " + Helpers.S((long)nu) + " " + Helpers.S(u8Un);
        }

        public static string CheckedArith(long v, int a, int b)
        {
            int narrowed = checked((int)v);
            int sum = checked(a + b);
            int prod = checked(a * b);
            return Helpers.S(narrowed) + " " + Helpers.S(sum) + " " + Helpers.S(prod);
        }

        public static string Branches(int n)
        {
            int total = 0;
            int i = 0;
            while (i < n)
            {
                if (i % 2 == 0)
                {
                    total = total + i;
                }
                else if (i >= 5)
                {
                    total = total - 1;
                }
                i = i + 1;
            }
            bool big = total > 10;
            if (big)
            {
                total = total + 100;
            }
            if (!big)
            {
                total = -total;
            }
            return Helpers.S(total);
        }

        public static string Switch(int n)
        {
            switch (n)
            {
                case 0: return "zero";
                case 1: return "one";
                case 2: return "two";
                case 3: return "three";
                case 4: return "four";
                case 5: return "five";
                default: return "other";
            }
        }

        public static string Fields(Animal a)
        {
            a.Legs = a.Legs + 4;
            a.Legs += 2;
            Animal.Counter++;
            Animal.Counter = Animal.Counter + 1;
            a.Flag = 9;
            int f = a.Flag;
            return Helpers.S(a.Legs) + " " + Helpers.S(Animal.Counter) + " " + Helpers.S(f);
        }

        public static string Arrays(int n)
        {
            int[] xs = new int[n];
            for (int i = 0; i < xs.Length; i = i + 1)
            {
                xs[i] = i * i;
            }
            int sum = 0;
            for (int i = 0; i < xs.Length; i = i + 1)
            {
                sum = sum + xs[i];
            }
            string[] names = new string[2];
            names[0] = "a";
            names[1] = "b";
            string first = names[0];
            int last = xs[n - 1];
            return Helpers.S(sum) + " " + first + " " + Helpers.S(last);
        }

        public static string ArrayInit()
        {
            int[] xs = { 2, 3, 5, 7, 11, 13, 17, 19 };
            long[] ls = { 1L, 2L, 3L, 4L };
            int total = 0;
            for (int i = 0; i < xs.Length; i = i + 1)
            {
                total = total + xs[i];
            }
            return Helpers.S(total) + " " + Helpers.S(ls.Length) + " " + Helpers.S(ls[3]);
        }

        public static string TypeOfToken()
        {
            Type t = typeof(string);
            Type u = typeof(Animal);
            return t.Name + " " + u.Name;
        }

        public static string Boxing(object o)
        {
            string s = o as string;
            object boxed = 42;
            int back = (int)boxed;
            string cast = (string)o;
            return Helpers.S(back) + " " + (s ?? "null") + " " + cast;
        }

        public static string Strings()
        {
            string a = "STR_ALPHA_7731";
            bool same = (object)a == (object)Helpers.LiteralAgain();
            return Helpers.S(a.Length) + " " + Helpers.S(same);
        }

        public static string Calls(Animal a)
        {
            string v = a.Name();
            IShape sq = new Square(3);
            int area = sq.Area();
            Dog d = new Dog();
            string bn = d.BaseName();
            return v + " " + Helpers.S(area) + " " + bn + " " + Helpers.S(Helpers.Plain(41));
        }

        public static string NewObjects(int side)
        {
            Square s = new Square(side);
            Box<int> b = new Box<int>(side + 1);
            Box<string> bs = new Box<string>("x");
            return Helpers.S(s.Area()) + " " + Helpers.S(b.Get()) + " " + bs.Get();
        }

        public static string GenericCalls()
        {
            int a = Helpers.Identity<int>(5);
            string b = Helpers.Identity<string>("g");
            return Helpers.S(a) + " " + b;
        }

        public static string Lambdas(int k)
        {
            Func<int, int> add = x => x + k;
            Func<int, int> twice = x => x * 2;
            Func<int, int> plain = Helpers.Plain;
            return Helpers.S(add(1)) + " " + Helpers.S(twice(3)) + " " + Helpers.S(plain(9));
        }

        public static string Events()
        {
            Publisher p = new Publisher();
            p.Raised += p.Hit;
            p.Raise();
            p.Raise();
            return "hits=" + Helpers.S(p.Hits);
        }

        public static string Exceptions(int mode)
        {
            StringBuilder log = new StringBuilder();
            try
            {
                log.Append("try;");
                if (mode == 1)
                {
                    throw new InvalidOperationException("boom");
                }
                if (mode == 2)
                {
                    int z = mode - 2;
                    int q = 10 / z;
                    log.Append(q);
                }
                log.Append("ok;");
            }
            catch (InvalidOperationException ex)
            {
                log.Append("caught:" + ex.Message + ";");
            }
            catch (DivideByZeroException)
            {
                log.Append("div;");
            }
            finally
            {
                log.Append("finally;");
            }
            return log.ToString();
        }

        public static string Rethrow(int mode)
        {
            StringBuilder log = new StringBuilder();
            try
            {
                try
                {
                    if (mode == 1)
                    {
                        throw new ArgumentException("inner");
                    }
                    log.Append("body;");
                }
                catch (ArgumentException)
                {
                    log.Append("inner-catch;");
                    throw;
                }
                finally
                {
                    log.Append("inner-finally;");
                }
            }
            catch (Exception ex)
            {
                log.Append("outer:" + ex.GetType().Name + ";");
            }
            return log.ToString();
        }

        public static int ReturnInTry(int x)
        {
            try
            {
                return x + 1;
            }
            finally
            {
                Tally.Count = Tally.Count + 1;
            }
        }

        public static string Division(int a, int b)
        {
            int quot = a / b;
            int rem = a % b;
            return Helpers.S(quot) + " " + Helpers.S(rem);
        }

        public static string StaticInit()
        {
            return Helpers.S(Ordered.Value) + " " + Ordered.Log;
        }

        public static long RecurseSum(int n)
        {
            if (n <= 0)
            {
                return 0;
            }
            return n + RecurseSum(n - 1);
        }

        public static long HotLoop(int n)
        {
            long acc = 0;
            for (int i = 0; i < n; i = i + 1)
            {
                acc = acc + (i * 31 + 7) % 1000;
            }
            return acc;
        }
    }
}
