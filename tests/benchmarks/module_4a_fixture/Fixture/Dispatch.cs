using System;

namespace Fixture
{
    // ldvirtftn on generic methods (Sites.ResolveVirtual, runtime). The delegate is built from a virtual generic
    // method, so the method pointer must be instantiated. Three cases: a class override (DispDerived), an inherited
    // base implementation (DispPlain), and an interface method (ScaleImpl). Dispatch.* is the selected whitelist.
    public interface IScale
    {
        int Scale<T>(T x);
    }

    public class DispBase
    {
        public virtual int Twice<T>(T x)
        {
            return 2 * Convert.ToInt32((object)x);
        }
    }

    public class DispDerived : DispBase
    {
        public override int Twice<T>(T x)
        {
            return 3 * Convert.ToInt32((object)x);
        }
    }

    public class DispPlain : DispBase
    {
    }

    public class ScaleImpl : IScale
    {
        public int Scale<T>(T x)
        {
            return 7 * Convert.ToInt32((object)x);
        }
    }

    public static class Dispatch
    {
        // Expected 3*5 + 2*5 = 25.
        public static int GenericVirtual(int a)
        {
            DispBase d = new DispDerived();
            DispBase p = new DispPlain();
            Func<int, int> f1 = d.Twice<int>;
            Func<int, int> f2 = p.Twice<int>;
            return f1(a) + f2(a);
        }

        // Expected 7*4 = 28.
        public static int GenericInterface(int a)
        {
            IScale s = new ScaleImpl();
            Func<int, int> g = s.Scale<int>;
            return g(a);
        }
    }
}
