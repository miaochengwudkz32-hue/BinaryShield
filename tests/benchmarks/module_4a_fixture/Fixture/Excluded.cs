using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading.Tasks;

namespace Fixture
{
    // One method per exclusion reason (spec section 7, class D). The benchmark selects each one
    // and expects a refusal with a fixed reason code. Nothing here is called at run time.
    public static class Excluded
    {
        // ADDR: lock() emits ldloca for the lockTaken local.
        public static int AddrLock(object o)
        {
            int r = 0;
            lock (o)
            {
                r = 1;
            }
            return r;
        }

        // ADDR: ref parameter.
        public static void AddrRefParam(ref int x)
        {
            x = x + 1;
        }

        // ADDR: ref return (ldelema).
        public static ref int AddrRefReturn(int[] a)
        {
            return ref a[0];
        }

        // PTR: ldind.
        public static unsafe int PtrRead(int* p)
        {
            return *p;
        }

        // PTR: localloc.
        public static unsafe int PtrStack(int n)
        {
            int* p = stackalloc int[4];
            p[0] = n;
            return p[0];
        }

        // PTR: ldftn (non-delegate use) + calli.
        public static unsafe int PtrCalli(int x)
        {
            delegate*<int, int> f = &Helpers.Plain;
            return f(x);
        }

        // ASYNC: kickoff method (AsyncStateMachineAttribute).
        public static async Task<int> AsyncMethod()
        {
            await Task.Delay(0);
            return 1;
        }

        // ITER: iterator (IteratorStateMachineAttribute).
        public static IEnumerable<int> IterMethod()
        {
            yield return 1;
            yield return 2;
        }

        // EH: exception filter (eh:Filter).
        public static int EhFilter(int x)
        {
            try
            {
                return 10 / x;
            }
            catch (DivideByZeroException) when (x == 0)
            {
                return -1;
            }
        }

        // ARGS: vararg calling convention.
        public static int VarArgs(__arglist)
        {
            return 0;
        }

        // NATIVE: P/Invoke (no IL body).
        [DllImport("kernel32.dll")]
        public static extern uint GetTickCount();

        // NATIVE: UnmanagedCallersOnly (entered from native code).
        [UnmanagedCallersOnly]
        public static int Callback(int x)
        {
            return x;
        }
    }

    // GEN: declaring type is generic.
    public sealed class GenericExcluded<T>
    {
        public T Echo(T x)
        {
            return x;
        }
    }

    // CCTOR: static constructor.
    public sealed class CctorExcluded
    {
        public static int V;

        static CctorExcluded()
        {
            V = 1;
        }
    }

    // NATIVE: abstract method (no IL body).
    public abstract class ShapeBase
    {
        public abstract int Area();
    }

    // VT: instance method on a value type (this is a managed pointer).
    public struct VtStruct
    {
        private int _x;

        public VtStruct(int x)
        {
            _x = x;
        }

        public int Get()
        {
            return _x;
        }
    }
}
