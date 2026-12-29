// ctor_param_check 基准 B 组：用 System.Text.Json（STJ）对 a\Types.cs 和 edge\Edge.cs 里的类型做往返序列化。
// 每个用例输出一行：
//   CASE|<编号>|OK|<JSON>          通过：JSON 的属性个数与期望相同，且序列化→反序列化→再序列化的结果不变
//   CASE|<编号>|FAIL|<原因>        原因是异常类型名、PropCount（属性个数不对，即数据丢失）、RoundTripDiffers，
//                                  或 InnerPropCount（I-1 检查内层对象的属性个数），或 create:<异常类型名>（创建对象时抛出异常）
//   CASE|<编号>|INFO|<JSON>        只记录，不判定（G-1：IncludeFields = true 的输出）
//   CASE|<编号>|INFO|OK|<JSON>     只记录，不判定（V-2：set 方法的崩溃范围）；失败时为 INFO|FAIL|<原因>
// 属性个数的期望写在每个 Run 调用的第三个参数里。它能发现"JSON 变成 {}"这种静默丢失数据的情况；
// 只数个数、不比名字，所以 Obfuscar 改了属性名时不会误判。
// I-1 只做序列化（STJ 不能反序列化接口），检查根对象的 Item 属性里的属性个数。
// D12：创建对象的表达式都放在 Func 里，由 TryMake 在 try 中调用。创建时的异常记为 FAIL|create:<异常类型名>，之后的用例照常运行。
// D11、D12：NS 组（只读基类）、V-2 组（set 方法）和 V-3 组（第二轮）的类型在 b\Probes.cs，说明见 spec 第 15.11、15.12 节。
// 编号的含义和期望见 tests\benchmarks\test_ctor_param_check.ps1 的 B 组表。
// 本程序只读写自己的内存数据，不访问网络，不显示界面。
using System;
using System.Text.Json;
using CtorCheck.Edge;
using CtorCheck.Fixture;
using CtorCheck.Probe;

namespace CtorCheck.Harness
{
    internal static class Program
    {
        private static int Main()
        {
            // 高（期望：普通版 OK，保护版 FAIL）。H-MidRisk 原是"中"，并入高。
            Run("H-OnlyParam", () => new OnlyParam("ann", 3), 2);
            Run("H-AnonProps", () => AnonHolder.WithProps(), 2);
            Run("H-IntRec", () => new IntRec("ann"), 1);
            Run("H-Box", () => new Box<int>(5), 1);
            Run("H-Pt", () => new Pt(1, 2), 2);
            Run("H-NestedInternal", () => OuterPub2.MakeIntInner(), 1);
            Run("H-PubInnerInInternal", () => OuterInt2.MakePubInner(), 1);
            Run("H-MidRisk", () => new MidRisk("ann"), 1);
            Run("H-InternalPropsOnly", () => new InternalDto { Name = "ann", Count = 3 }, 2);
            Run("H-GetOnlyProp", () => new GetOnlyDto(), 1);

            // 不列出（期望：普通版和保护版都 OK）
            Run("PublicTypePublicCtor", () => new PubPublicCtor("ann"), 1);
            Run("PublicRecord", () => new PubRec("ann", 3), 2);
            Run("ProtectedNestedInPublic", () => OuterPub.MakeProtInner(), 1);
            Run("NoPublicInstanceProps", () => new PropEdge(), 0);
            Run("PropInheritedFromPublicBase", () => new InheritedOnly { Name = "ann" }, 1);

            // 低（spec 10 的假设：只有构造函数被特殊标记时才相关）
            //   没有标记的低：保护版结果与普通版相同
            //   带 [JsonConstructor] 标记的低：普通版 OK，保护版 FAIL
            Run("L-PubLowInternalCtor", () => new PubLowInternalCtor { X = 4 }, 1);
            Run("L-SealedPubRec", () => new SealedPubRec("ann"), 1);
            Run("L-AnnotatedInternal", () => new AnnotatedInternal("ann"), 1);

            // spec 第 15 节：接口、protected internal、继承、字段（只记录）。
            RunSerializeOnly("I-1-HolderIface", () => new Holder<IFoo> { Item = new FooPub("x") }, 1);
            Run("V-1a-ProtIntNested", () => OuterV.MakePI(), 1);
            Run("V-1b-PubLowPI", () => new PubLowPI { X = 5 }, 1);
            Run("V-1c-PubLowPIAnn", () => new PubLowPIAnn { X = 6 }, 1);
            Run("C-1a-DerivedC", () => OuterC.MakeDerivedC(), 1);
            Run("C-1b-DeepC", () => OuterC.MakeDeepC(), 1);
            Run("C-1c-IntDerivedC", () => OuterC.MakeIntDerivedC(), 1);
            Run("C-1d-OverC", () => OuterC.MakeOverC(), 1);
            Run("C-1e-DerivedAv", () => OuterAv.MakeDerivedAv(), 1);
            RunInfo("G-1-OnlyFieldsDto", new OnlyFieldsDto());

            // D12：NS 组。基类只有 get 属性，没有 set 方法（NBasePI 是 protected internal，NBaseI 是 internal）。
            // 只做序列化：这些类型没有公开的无参构造函数，STJ 不能反序列化。检查根对象的属性个数（期望 1）。
            RunSerializeRoot("NS-1-DerP", () => OuterN.MakeNS1(), 1);
            RunSerializeRoot("NS-2-DerI", () => OuterN.MakeNS2(), 1);
            RunSerializeRoot("NS-3-DerII", () => OuterN.MakeNS3(), 1);
            RunSerializeRoot("NS-4-BasePI", () => OuterN.MakeNS4(), 1);
            RunSerializeRoot("NS-5-BaseI", () => OuterN.MakeNS5(), 1);

            // D11：V-2 组，set 方法的崩溃范围。S-*-1/2 的 set 写在外层类 OuterS 的工厂方法里；
            // S-*-3/4 的 set 写在本程序里（Main）。只记录（INFO）。
            // protected 嵌套类（SP、SPDer）在 Main 里访问不到，所以只有外层类的版本（S-P-1/2）。
            RunInfoF("S-PI-1", () => OuterS.MakeSPI());
            RunInfoF("S-PI-2", () => OuterS.MakeSPIDer());
            RunInfoF("S-PI-3", () => new OuterS.SPI { Name = "ann" });
            RunInfoF("S-PI-4", () => new OuterS.SPIDer { Name = "ann" });
            RunInfoF("S-P-1", () => OuterS.MakeSP());
            RunInfoF("S-P-2", () => OuterS.MakeSPDer());
            RunInfoF("S-I-1", () => OuterS.MakeSI());
            RunInfoF("S-I-2", () => OuterS.MakeSIDer());
            RunInfoF("S-I-3", () => new OuterS.SI { Name = "ann" });
            RunInfoF("S-I-4", () => new OuterS.SIDer { Name = "ann" });

            // 第二轮，spec 15.12：V-3 组。只记录（INFO），不判定。
            // T = 顶层类，N = 嵌套类，G = get 访问器，M = 普通方法。被调用的类型在 b\Probes.cs。
            RunInfoF("TopPublicSetByOtherClass", () => V3Caller.SetFromOtherClass());
            RunInfoF("TopPublicSetByMain", () => new V3TopPub { Name = "ann" });
            RunInfoF("TopInternalSetByOtherClass", () => V3Caller.SetInternal());
            RunInfoF("TopPublicSetSelfByMain", () => { V3TopPub t = new V3TopPub(); t.SetSelf("ann"); return t; });
            RunInfoF("TopPublicMakeSelfStatic", () => V3TopPub.MakeSelf());
            RunInfoF("NestedPublicSetByOuter", () => V3Outer.MakeSet());
            RunInfoF("NestedPublicSetByMain", () => new V3Outer.V3Nested { Name = "ann" });
            RunInfoF("NestedPublicSetSelfByMain", () => { V3Outer.V3Nested n = new V3Outer.V3Nested(); n.SetSelf("ann"); return n; });
            RunInfoF("NestedPublicGetByOuter", () => V3GetOuter.ReadNested());
            RunInfoF("NestedPublicMethodByOuter", () => V3MethOuter.CallNested());

            // spec 15.16：嵌套类访问组（外层公开类直接读取或调用非公开嵌套类的成员，不经反射）、G-2 和 G-3（字段，IncludeFields = true）。
            // 只记录（INFO），不判定。嵌套类访问组的类型在 b\Probes.cs 的 OuterNestedAccess；G-2 是 PubFieldDto。
            RunInfoF("NestedInternalGet", () => OuterNestedAccess.ReadIntGet());
            RunInfoF("NestedInternalMethod", () => OuterNestedAccess.CallIntGet());
            RunInfoF("NestedProtectedGet", () => OuterNestedAccess.ReadProtGet());
            RunInfoF("NestedProtectedMethod", () => OuterNestedAccess.CallProtGet());
            RunInfoF("NestedInternalSet", () => OuterNestedAccess.SetIntSet());
            RunInfoF("NestedProtectedSet", () => OuterNestedAccess.SetProtSet());
            RunInfoF("NestedInternalGetOnlyDto", () => OuterNestedAccess.MakeIntGetOnly());
            RunInfo("G-2-PubField", new PubFieldDto());
            RunInfo("G-3-IntNestedField", OuterNestedAccess.MakeIntNestedField());

            // spec 15.17：基类访问组（嵌套基类的 get 访问器和普通方法，由外层公开类通过派生类调用）。只记录（INFO），不判定。基类访问组的类型在 b\Probes.cs 的 OuterBaseAccess。
            RunInfoF("BaseGetInternal", () => OuterBaseAccess.ReadIntBaseGet());
            RunInfoF("BaseMethodInternal", () => OuterBaseAccess.CallIntBaseGreet());
            RunInfoF("BaseGetProtected", () => OuterBaseAccess.ReadProtBaseGet());
            RunInfoF("BaseMethodProtected", () => OuterBaseAccess.CallProtBaseGreet());
            RunInfoF("BaseGetProtInternal", () => OuterBaseAccess.ReadPIBaseGet());
            RunInfoF("BaseMethodProtInternal", () => OuterBaseAccess.CallPIBaseGreet());
            return 0;
        }

        // 创建对象（D12）。异常记为 "CASE|<编号>|<failPrefix>create:<异常类型名>"，返回 false；之后的用例照常运行。
        private static bool TryMake(string id, string failPrefix, Func<object> make, out object value)
        {
            try
            {
                value = make();
                return true;
            }
            catch (Exception ex)
            {
                Console.WriteLine("CASE|" + id + "|" + failPrefix + "create:" + ex.GetType().Name);
                value = null;
                return false;
            }
        }

        private static void Run(string id, Func<object> make, int expectedProps)
        {
            object value;
            if (!TryMake(id, "FAIL|", make, out value)) { return; }
            try
            {
                Type t = value.GetType();
                string json = JsonSerializer.Serialize(value, t);
                int props = 0;
                using (JsonDocument doc = JsonDocument.Parse(json))
                {
                    foreach (JsonProperty p in doc.RootElement.EnumerateObject())
                    {
                        props++;
                    }
                }
                if (props != expectedProps)
                {
                    Console.WriteLine("CASE|" + id + "|FAIL|PropCount" + props + "Expected" + expectedProps);
                    return;
                }
                object back = JsonSerializer.Deserialize(json, t);
                string again = JsonSerializer.Serialize(back, t);
                if (again == json)
                {
                    Console.WriteLine("CASE|" + id + "|OK|" + json);
                }
                else
                {
                    Console.WriteLine("CASE|" + id + "|FAIL|RoundTripDiffers");
                }
            }
            catch (Exception ex)
            {
                Console.WriteLine("CASE|" + id + "|FAIL|" + ex.GetType().Name);
            }
        }

        // 只做序列化（STJ 不能反序列化接口）。根对象只有 Item 一个属性，所以检查的是 Item 的内层属性个数。
        private static void RunSerializeOnly(string id, Func<object> make, int expectedInner)
        {
            object value;
            if (!TryMake(id, "FAIL|", make, out value)) { return; }
            try
            {
                string json = JsonSerializer.Serialize(value, value.GetType());
                int props = 0;
                using (JsonDocument doc = JsonDocument.Parse(json))
                {
                    foreach (JsonProperty p in doc.RootElement.GetProperty("Item").EnumerateObject())
                    {
                        props++;
                    }
                }
                if (props == expectedInner)
                {
                    Console.WriteLine("CASE|" + id + "|OK|" + json);
                }
                else
                {
                    Console.WriteLine("CASE|" + id + "|FAIL|InnerPropCount" + props + "Expected" + expectedInner);
                }
            }
            catch (Exception ex)
            {
                Console.WriteLine("CASE|" + id + "|FAIL|" + ex.GetType().Name);
            }
        }

        // D12：只做序列化，检查根对象的属性个数（NS 组）。这些类型没有公开的无参构造函数，所以不做往返。
        private static void RunSerializeRoot(string id, Func<object> make, int expectedProps)
        {
            object value;
            if (!TryMake(id, "FAIL|", make, out value)) { return; }
            try
            {
                string json = JsonSerializer.Serialize(value, value.GetType());
                int props = 0;
                using (JsonDocument doc = JsonDocument.Parse(json))
                {
                    foreach (JsonProperty p in doc.RootElement.EnumerateObject())
                    {
                        props++;
                    }
                }
                if (props == expectedProps)
                {
                    Console.WriteLine("CASE|" + id + "|OK|" + json);
                }
                else
                {
                    Console.WriteLine("CASE|" + id + "|FAIL|PropCount" + props + "Expected" + expectedProps);
                }
            }
            catch (Exception ex)
            {
                Console.WriteLine("CASE|" + id + "|FAIL|" + ex.GetType().Name);
            }
        }

        // 只记录，不判定（G-1）：IncludeFields = true 时的 JSON，或异常类型名。
        private static void RunInfo(string id, object value)
        {
            try
            {
                JsonSerializerOptions opts = new JsonSerializerOptions();
                opts.IncludeFields = true;
                string json = JsonSerializer.Serialize(value, value.GetType(), opts);
                Console.WriteLine("CASE|" + id + "|INFO|" + json);
            }
            catch (Exception ex)
            {
                Console.WriteLine("CASE|" + id + "|INFO|exception " + ex.GetType().Name);
            }
        }

        // 只记录，不判定（V-2，D11）：默认选项序列化的 JSON。创建对象失败记为 INFO|FAIL|create:<异常类型名>。
        private static void RunInfoF(string id, Func<object> make)
        {
            object value;
            if (!TryMake(id, "INFO|FAIL|", make, out value)) { return; }
            try
            {
                string json = JsonSerializer.Serialize(value, value.GetType());
                Console.WriteLine("CASE|" + id + "|INFO|OK|" + json);
            }
            catch (Exception ex)
            {
                Console.WriteLine("CASE|" + id + "|INFO|FAIL|" + ex.GetType().Name);
            }
        }
    }
}
