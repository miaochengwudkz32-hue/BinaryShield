using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Reflection;
using System.Reflection.Emit;
using System.Text;

namespace Fixture
{
    // Entry point. Not a protection target: the benchmark never selects Program.
    //   (no args)          run every scenario, one line each
    //   --il               print type / method / opcode / attribute report (used by G0 and B)
    //   --bench N          time Scenarios.HotLoop(N) (used by E)
    internal static class Program
    {
        private static int Main(string[] args)
        {
            CultureInfo.DefaultThreadCurrentCulture = CultureInfo.InvariantCulture;
            CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;

            if (args.Length == 1 && args[0] == "--il")
            {
                return PrintIl();
            }
            if (args.Length == 2 && args[0] == "--bench")
            {
                return Bench(int.Parse(args[1], CultureInfo.InvariantCulture));
            }
            if (args.Length != 0)
            {
                Console.Error.WriteLine("usage: Fixture [--il | --bench N]");
                return 64;
            }

            RunScenarios();
            return 0;
        }

        private static void RunScenarios()
        {
            Line("consts", () => Scenarios.Consts());
            Line("locals", () => Scenarios.LocalsArgs(5, 10L));
            Line("intarith", () => Scenarios.IntArith(7, 3));
            Line("intarith-neg", () => Scenarios.IntArith(-7, 2));
            Line("unsigned", () => Scenarios.UnsignedArith(17u, 5u));
            Line("long", () => Scenarios.LongArith(9000000000L, 7L));
            Line("float", () => Scenarios.FloatArith(7.5, 2.5f));
            Line("compare-nan", () => Scenarios.Compare(-1, 1, double.NaN, 1.0));
            Line("compare", () => Scenarios.Compare(3, 3, 2.0, 1.0));
            Line("conv", () => Scenarios.Conversions(-3, 4294967301L, 1.25));
            Line("checked-ok", () => Scenarios.CheckedArith(5L, 2, 3));
            Line("checked-conv-overflow", () => Scenarios.CheckedArith(5000000000L, 2, 3));
            Line("checked-add-overflow", () => Scenarios.CheckedArith(5L, int.MaxValue, 1));
            Line("branches", () => Scenarios.Branches(9));
            Line("switch", () => Scenarios.Switch(3));
            Line("switch-default", () => Scenarios.Switch(9));
            Line("fields", () => Scenarios.Fields(new Dog()));
            Line("fields-null", () => Scenarios.Fields(null));
            Line("arrays", () => Scenarios.Arrays(5));
            Line("arrays-oob", () => Scenarios.Arrays(0));
            Line("arrayinit", () => Scenarios.ArrayInit());
            Line("typeof", () => Scenarios.TypeOfToken());
            Line("boxing", () => Scenarios.Boxing("hi"));
            Line("boxing-cast-fail", () => Scenarios.Boxing(42));
            Line("prim-local-arg", () => Primitives.LocalAndArg(7, 40L));
            Line("prim-hashes", () => Primitives.Hashes(5, 2.5));
            Line("prim-equality", () => Primitives.Equality(5, 7L));
            Line("prim-instance", () => new Primitives().InstanceField());
            Line("prim-array", () => Primitives.ArrayElem(new[] { 3, 8 }));
            Line("dispatch-virtual", () => Dispatch.GenericVirtual(5).ToString());
            Line("dispatch-interface", () => Dispatch.GenericInterface(4).ToString());
            Line("strings", () => Scenarios.Strings());
            Line("calls", () => Scenarios.Calls(new Dog()));
            Line("newobj", () => Scenarios.NewObjects(4));
            Line("generic-calls", () => Scenarios.GenericCalls());
            Line("lambdas", () => Scenarios.Lambdas(10));
            Line("events", () => Scenarios.Events());
            Line("exc-none", () => Scenarios.Exceptions(0));
            Line("exc-typed-catch", () => Scenarios.Exceptions(1));
            Line("exc-div-catch", () => Scenarios.Exceptions(2));
            Line("rethrow-none", () => Scenarios.Rethrow(0));
            Line("rethrow-inner", () => Scenarios.Rethrow(1));
            Line("return-in-try", () => "" + Scenarios.ReturnInTry(4) + " tally=" + Tally.Count);
            Line("division", () => Scenarios.Division(7, 2));
            Line("division-zero", () => Scenarios.Division(7, 0));
            Line("division-overflow", () => Scenarios.Division(int.MinValue, -1));
            Line("static-init", () => Scenarios.StaticInit());
            Line("recurse", () => "" + Scenarios.RecurseSum(200));
            Line("hotloop", () => "" + Scenarios.HotLoop(1000));
        }

        // Runs one scenario. An exception is printed, not propagated, so later lines still run.
        private static void Line(string name, Func<string> body)
        {
            try
            {
                Console.WriteLine(name + ": " + body());
            }
            catch (Exception ex)
            {
                Console.WriteLine(name + " THREW " + ex.GetType().FullName + ": " + ex.Message);
            }
        }

        private static int Bench(int n)
        {
            Scenarios.HotLoop(n / 10); // warm-up (JIT)
            Stopwatch sw = Stopwatch.StartNew();
            long result = Scenarios.HotLoop(n);
            sw.Stop();
            Console.WriteLine("BENCH result=" + result + " ms=" + sw.Elapsed.TotalMilliseconds.ToString("F3", CultureInfo.InvariantCulture));
            return 0;
        }

        private static int PrintIl()
        {
            Assembly asm = typeof(Program).Assembly;
            Type[] types = asm.GetTypes();
            Array.Sort(types, (x, y) => string.CompareOrdinal(x.FullName, y.FullName));
            Dictionary<ushort, OpCode> map = OpMap();
            BindingFlags all = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static | BindingFlags.DeclaredOnly;
            StringBuilder sb = new StringBuilder();

            foreach (Type t in types)
            {
                sb.Append("T " + t.FullName + " " + (t.IsValueType ? "valuetype" : "class") + (t.IsGenericTypeDefinition ? " generic" : "") + "\n");

                List<MethodBase> members = new List<MethodBase>();
                members.AddRange(t.GetMethods(all));
                members.AddRange(t.GetConstructors(all));
                members.Sort((x, y) => string.CompareOrdinal(x.Name, y.Name));

                foreach (MethodBase m in members)
                {
                    sb.Append("M " + t.FullName + "::" + m.Name);
                    if (m.IsAbstract) sb.Append(" abstract");
                    if ((m.CallingConvention & CallingConventions.VarArgs) != 0) sb.Append(" varargs");
                    if ((m.Attributes & MethodAttributes.PinvokeImpl) != 0) sb.Append(" pinvoke");

                    foreach (object attr in m.GetCustomAttributes(false))
                    {
                        sb.Append(" attr:" + attr.GetType().Name);
                    }

                    MethodBody body = m.GetMethodBody();
                    if (body == null)
                    {
                        sb.Append(" nobody\n");
                        continue;
                    }
                    foreach (ExceptionHandlingClause clause in body.ExceptionHandlingClauses)
                    {
                        sb.Append(" eh:" + clause.Flags);
                    }
                    sb.Append(" |");
                    AppendOpcodes(sb, map, body.GetILAsByteArray());
                    sb.Append('\n');
                }
            }

            Console.Write(sb.ToString());
            return 0;
        }

        private static Dictionary<ushort, OpCode> OpMap()
        {
            Dictionary<ushort, OpCode> map = new Dictionary<ushort, OpCode>();
            foreach (FieldInfo f in typeof(OpCodes).GetFields(BindingFlags.Public | BindingFlags.Static))
            {
                OpCode oc = (OpCode)f.GetValue(null);
                map[unchecked((ushort)oc.Value)] = oc;
            }
            return map;
        }

        private static void AppendOpcodes(StringBuilder sb, Dictionary<ushort, OpCode> map, byte[] il)
        {
            int i = 0;
            while (i < il.Length)
            {
                ushort key;
                if (il[i] == 0xFE)
                {
                    key = (ushort)(0xFE00 | il[i + 1]);
                    i += 2;
                }
                else
                {
                    key = il[i];
                    i += 1;
                }

                OpCode oc;
                if (!map.TryGetValue(key, out oc))
                {
                    sb.Append(" ?" + key.ToString("X4"));
                    return;
                }
                sb.Append(' ').Append(oc.Name);
                i += OperandSize(oc, il, i);
            }
        }

        private static int OperandSize(OpCode oc, byte[] il, int at)
        {
            switch (oc.OperandType)
            {
                case OperandType.InlineNone:
                    return 0;
                case OperandType.ShortInlineBrTarget:
                case OperandType.ShortInlineI:
                case OperandType.ShortInlineVar:
                    return 1;
                case OperandType.InlineVar:
                    return 2;
                case OperandType.InlineI8:
                case OperandType.InlineR:
                    return 8;
                case OperandType.InlineSwitch:
                    return 4 + 4 * BitConverter.ToInt32(il, at);
                default:
                    return 4;
            }
        }
    }
}
