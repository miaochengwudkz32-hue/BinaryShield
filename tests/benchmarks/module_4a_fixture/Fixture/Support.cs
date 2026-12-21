using System;
using System.Globalization;

namespace Fixture
{
    // Support types and helpers. The benchmark does NOT select these (only Fixture.Scenarios and
    // the Excluded set are selected), but the scenarios call them, so they must behave normally.
    public interface IShape
    {
        int Area();
    }

    public class Animal
    {
        public int Legs;
        public volatile int Flag;
        public static int Counter;

        public virtual string Name()
        {
            return "animal";
        }
    }

    public class Dog : Animal
    {
        public override string Name()
        {
            return "dog";
        }

        public string BaseName()
        {
            return base.Name();
        }
    }

    public sealed class Square : IShape
    {
        private readonly int _side;

        public Square(int side)
        {
            _side = side;
        }

        public int Area()
        {
            return _side * _side;
        }
    }

    public sealed class Box<T>
    {
        private readonly T _value;

        public Box(T value)
        {
            _value = value;
        }

        public T Get()
        {
            return _value;
        }
    }

    // Explicit static constructor (no beforefieldinit): runs at first static member access.
    public sealed class Ordered
    {
        public static readonly string Log;
        public static readonly int Value;

        static Ordered()
        {
            Log = "cctor";
            Value = 42;
        }
    }

    public sealed class Publisher
    {
        public event EventHandler Raised;
        public int Hits;

        public void Hit(object sender, EventArgs e)
        {
            Hits = Hits + 1;
        }

        public void Raise()
        {
            EventHandler h = Raised;
            if (h != null)
            {
                h(this, EventArgs.Empty);
            }
        }
    }

    public static class Tally
    {
        public static int Count;
    }

    public static class Helpers
    {
        // Value-to-text helpers. Scenarios uses these instead of ToString() or string concatenation on
        // value-type locals: Roslyn compiles those to ldloca/ldflda/ldelema plus an instance call, and the
        // spec (section 7, ADDR) refuses such bodies. Here the value is passed by value.
        public static string S(int v) { return Convert.ToString(v, CultureInfo.InvariantCulture); }
        public static string S(uint v) { return Convert.ToString(v, CultureInfo.InvariantCulture); }
        public static string S(long v) { return Convert.ToString(v, CultureInfo.InvariantCulture); }
        public static string S(ulong v) { return Convert.ToString(v, CultureInfo.InvariantCulture); }
        public static string S(float v) { return Convert.ToString(v, CultureInfo.InvariantCulture); }
        public static string S(double v) { return Convert.ToString(v, CultureInfo.InvariantCulture); }
        public static string S(bool v) { return Convert.ToString(v, CultureInfo.InvariantCulture); }

        public static int Plain(int x)
        {
            return x + 1;
        }

        public static int Ident(int x)
        {
            return x;
        }

        public static T Identity<T>(T x)
        {
            return x;
        }

        // Same literal as Scenarios.Strings(); used to check that ldstr returns the interned instance.
        public static string LiteralAgain()
        {
            return "STR_ALPHA_7731";
        }
    }
}
