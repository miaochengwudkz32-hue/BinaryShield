using System;
using System.Reflection;
using System.Reflection.Emit;
using System.Runtime.ExceptionServices;

public class Target
{
    public static int Ok(int x) { return x + 1; }
    public static int Throw() { throw new InvalidOperationException("boom"); }
    private static int PrivThrow() { throw new ArgumentException("priv-boom", "p"); }
    public virtual string V() { return "base"; }
    public static T Gen<T>(T x) { return x; }
    public static int CallGen() { return Gen<int>(3); }

    public sealed class Derived : Target
    {
        public override string V() { return "derived"; }
    }

    public sealed class Box
    {
        public int F;
    }

    public sealed class Holder
    {
        public static int X = Init();
        static int Init() { throw new InvalidOperationException("cctor-boom"); }
    }
}

public static class DynExp
{
    static void Show(string name, Func<object> f)
    {
        try
        {
            object r = f();
            Console.WriteLine(name + " => OK " + r);
        }
        catch (Exception ex)
        {
            string inner = ex.InnerException == null ? "-" : ex.InnerException.GetType().FullName + " / " + ex.InnerException.Message;
            Console.WriteLine(name + " => " + ex.GetType().FullName + " | " + ex.Message + " | inner: " + inner);
        }
    }

    static Func<object[], object> MakeDm(string name, Action<ILGenerator> body, bool skipVisibility)
    {
        var dm = new DynamicMethod(name, typeof(object), new[] { typeof(object[]) }, typeof(DynExp).Module, skipVisibility);
        body(dm.GetILGenerator());
        return (Func<object[], object>)dm.CreateDelegate(typeof(Func<object[], object>));
    }

    public static int Run()
    {
        // ---- C# reference behaviour ----
        Show("C# direct Target.Throw()", () => Target.Throw());
        Show("C# direct 1/0", () => { int z = 0; return 1 / z; });
        Show("C# direct checked add", () => { int m = int.MaxValue; int one = 1; return checked(m + one); });
        Show("C# direct Holder.X (cctor throws)", () => Target.Holder.X);

        // ---- 1. DynamicMethod: direct call opcode into a method that throws ----
        var callThrow = MakeDm("callThrow", il =>
        {
            il.Emit(OpCodes.Call, typeof(Target).GetMethod("Throw"));
            il.Emit(OpCodes.Box, typeof(int));
            il.Emit(OpCodes.Ret);
        }, true);
        Show("DM call Target.Throw (via delegate)", () => callThrow(new object[0]));

        // ---- 2. DynamicMethod: call a private method (skipVisibility = true) that throws ----
        var callPriv = MakeDm("callPriv", il =>
        {
            il.Emit(OpCodes.Call, typeof(Target).GetMethod("PrivThrow", BindingFlags.NonPublic | BindingFlags.Static));
            il.Emit(OpCodes.Box, typeof(int));
            il.Emit(OpCodes.Ret);
        }, true);
        Show("DM call private PrivThrow (skipVisibility)", () => callPriv(new object[0]));

        // ---- 3. Reflection wrappers for comparison ----
        Show("MethodInfo.Invoke(Target.Throw)", () => typeof(Target).GetMethod("Throw").Invoke(null, null));
        Show("Delegate.DynamicInvoke(callThrow)", () => ((Delegate)callThrow).DynamicInvoke(new object[] { new object[0] }));

        // ---- 4. Rethrow with ExceptionDispatchInfo across a boundary ----
        Show("EDI rethrow across boundary", () =>
        {
            try { return callThrow(new object[0]); }
            catch (Exception ex) { ExceptionDispatchInfo.Capture(ex).Throw(); return null; }
        });

        // ---- 5. IL opcodes inside DynamicMethod vs the same operation in C# ----
        Show("DM IL div by zero", () => MakeDm("divz", il =>
        {
            il.Emit(OpCodes.Ldc_I4_1); il.Emit(OpCodes.Ldc_I4_0); il.Emit(OpCodes.Div);
            il.Emit(OpCodes.Box, typeof(int)); il.Emit(OpCodes.Ret);
        }, true)(new object[0]));
        Show("DM IL add.ovf", () => MakeDm("ovf", il =>
        {
            il.Emit(OpCodes.Ldc_I4, int.MaxValue); il.Emit(OpCodes.Ldc_I4_1); il.Emit(OpCodes.Add_Ovf);
            il.Emit(OpCodes.Box, typeof(int)); il.Emit(OpCodes.Ret);
        }, true)(new object[0]));
        Show("DM IL ldfld on null", () => MakeDm("nullfld", il =>
        {
            il.Emit(OpCodes.Ldnull); il.Emit(OpCodes.Ldfld, typeof(Target.Box).GetField("F"));
            il.Emit(OpCodes.Box, typeof(int)); il.Emit(OpCodes.Ret);
        }, true)(new object[0]));
        Show("DM IL callvirt on null", () => MakeDm("nullcv", il =>
        {
            il.Emit(OpCodes.Ldnull); il.Emit(OpCodes.Callvirt, typeof(Target).GetMethod("V"));
            il.Emit(OpCodes.Ret);
        }, true)(new object[0]));
        Show("DM IL ldelem out of range", () => MakeDm("oob", il =>
        {
            il.Emit(OpCodes.Ldc_I4_0); il.Emit(OpCodes.Newarr, typeof(int));
            il.Emit(OpCodes.Ldc_I4_5); il.Emit(OpCodes.Ldelem_I4);
            il.Emit(OpCodes.Box, typeof(int)); il.Emit(OpCodes.Ret);
        }, true)(new object[0]));
        Show("DM IL castclass int->string", () => MakeDm("cast", il =>
        {
            il.Emit(OpCodes.Ldc_I4_1); il.Emit(OpCodes.Box, typeof(int));
            il.Emit(OpCodes.Castclass, typeof(string)); il.Emit(OpCodes.Ret);
        }, true)(new object[0]));
        Show("DM IL throw new InvalidOperationException", () => MakeDm("ilthrow", il =>
        {
            il.Emit(OpCodes.Ldstr, "il-throw");
            il.Emit(OpCodes.Newobj, typeof(InvalidOperationException).GetConstructor(new[] { typeof(string) }));
            il.Emit(OpCodes.Throw);
        }, true)(new object[0]));
        Show("DM IL static field of throwing cctor", () => MakeDm("cctor", il =>
        {
            il.Emit(OpCodes.Ldsfld, typeof(Target.Holder).GetField("X"));
            il.Emit(OpCodes.Box, typeof(int)); il.Emit(OpCodes.Ret);
        }, true)(new object[0]));

        // ---- 6. Dispatch and generics through DynamicMethod ----
        Show("DM callvirt virtual on Derived", () => MakeDm("virt", il =>
        {
            il.Emit(OpCodes.Newobj, typeof(Target.Derived).GetConstructor(Type.EmptyTypes));
            il.Emit(OpCodes.Callvirt, typeof(Target).GetMethod("V"));
            il.Emit(OpCodes.Ret);
        }, true)(new object[0]));
        Show("DM call Gen<int>(7) via MakeGenericMethod", () => MakeDm("gen", il =>
        {
            il.Emit(OpCodes.Ldc_I4, 7);
            il.Emit(OpCodes.Call, typeof(Target).GetMethod("Gen").MakeGenericMethod(typeof(int)));
            il.Emit(OpCodes.Box, typeof(int)); il.Emit(OpCodes.Ret);
        }, true)(new object[0]));

        // ---- 7. Token resolution: a MethodSpec token read from the IL of Target.CallGen ----
        byte[] il2 = typeof(Target).GetMethod("CallGen").GetMethodBody().GetILAsByteArray();
        int tok = -1;
        for (int i = 0; i + 4 < il2.Length; i++)
        {
            if (il2[i] == 0x28) { tok = BitConverter.ToInt32(il2, i + 1); break; } // call <token>
        }
        Console.WriteLine("CallGen IL bytes: " + BitConverter.ToString(il2) + "  call token: 0x" + tok.ToString("X8"));
        Show("ResolveMethod(MethodSpec token)", () =>
        {
            MethodBase mb = typeof(DynExp).Module.ResolveMethod(tok);
            return mb.Name + " generic=" + mb.IsGenericMethod + " result=" + mb.Invoke(null, new object[] { 3 });
        });
        Show("ResolveMethod(Target.Ok token)", () =>
        {
            int t = typeof(Target).GetMethod("Ok").MetadataToken;
            return typeof(DynExp).Module.ResolveMethod(t).Invoke(null, new object[] { 1 });
        });
        return 0;
    }
}
