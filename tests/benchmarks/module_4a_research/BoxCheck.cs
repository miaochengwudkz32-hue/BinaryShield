using System;

public static class BoxCheck
{
    static int Report(string name, int bad, int total)
    {
        Console.WriteLine(name + ": checks=" + total + " mismatches=" + bad);
        return bad;
    }

    public static int Run()
    {
        int bad = 0;
        {
            bool[] vals = new bool[] { true, false };
            int b = 0, t = 0;
            foreach (bool x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("bool", b, t);
        }
        {
            char[] vals = new char[] { 'a', '\0', '\uFFFF' };
            int b = 0, t = 0;
            foreach (char x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("char", b, t);
        }
        {
            sbyte[] vals = new sbyte[] { sbyte.MinValue, (sbyte)-1, (sbyte)7, sbyte.MaxValue };
            int b = 0, t = 0;
            foreach (sbyte x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("sbyte", b, t);
        }
        {
            byte[] vals = new byte[] { byte.MinValue, (byte)1, byte.MaxValue };
            int b = 0, t = 0;
            foreach (byte x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("byte", b, t);
        }
        {
            short[] vals = new short[] { short.MinValue, (short)-1, short.MaxValue };
            int b = 0, t = 0;
            foreach (short x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("short", b, t);
        }
        {
            ushort[] vals = new ushort[] { ushort.MinValue, ushort.MaxValue };
            int b = 0, t = 0;
            foreach (ushort x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("ushort", b, t);
        }
        {
            int[] vals = new int[] { int.MinValue, -1, 0, 1, 42, int.MaxValue };
            int b = 0, t = 0;
            foreach (int x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("int", b, t);
        }
        {
            uint[] vals = new uint[] { uint.MinValue, 1u, uint.MaxValue };
            int b = 0, t = 0;
            foreach (uint x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("uint", b, t);
        }
        {
            long[] vals = new long[] { long.MinValue, -1L, 0L, long.MaxValue };
            int b = 0, t = 0;
            foreach (long x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("long", b, t);
        }
        {
            ulong[] vals = new ulong[] { ulong.MinValue, ulong.MaxValue };
            int b = 0, t = 0;
            foreach (ulong x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("ulong", b, t);
        }
        {
            float[] vals = new float[] { float.NaN, -0.0f, 1.5f, float.PositiveInfinity, float.Epsilon, 1e30f };
            int b = 0, t = 0;
            foreach (float x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("float", b, t);
        }
        {
            double[] vals = new double[] { double.NaN, -0.0, 1.5, double.PositiveInfinity, double.Epsilon, 1e300 };
            int b = 0, t = 0;
            foreach (double x in vals)
            {
                t++; if (x.ToString() != ((object)x).ToString()) b++;
                t++; if (x.GetHashCode() != ((object)x).GetHashCode()) b++;
                object o = x;
                t++; if (x.Equals((object)x) != ((object)x).Equals(o)) b++;
            }
            bad += Report("double", b, t);
        }
        Console.WriteLine("total mismatches across all primitive types: " + bad);
        return bad;
    }
}
