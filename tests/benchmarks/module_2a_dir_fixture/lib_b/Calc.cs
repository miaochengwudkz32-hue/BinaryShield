namespace Fixture.B
{
    public static class Calc
    {
        public static int Twice(int x)
        {
            return Inner.Add(x, x);
        }
    }

    internal static class Inner
    {
        internal static int Add(int a, int b)
        {
            return a + b;
        }
    }
}
