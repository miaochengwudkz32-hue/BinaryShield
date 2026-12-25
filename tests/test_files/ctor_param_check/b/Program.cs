// ctor_param_check 基准 B 组：用 System.Text.Json（STJ）对 a\Types.cs 里的类型做往返序列化。
// 每个用例输出一行：
//   CASE|<编号>|OK|<JSON>          通过：JSON 的属性个数与期望相同，且序列化→反序列化→再序列化的结果不变
//   CASE|<编号>|FAIL|<原因>        原因是异常类型名、PropCount（属性个数不对，即数据丢失），或 RoundTripDiffers
// 属性个数的期望写在每个 Run 调用的第三个参数里。它能发现"JSON 变成 {}"这种静默丢失数据的情况；
// 只数个数、不比名字，所以 Obfuscar 改了属性名时不会误判。
// 编号的含义和期望见 tests\benchmarks\test_ctor_param_check.ps1 的 B 组表。
// 本程序只读写自己的内存数据，不访问网络，不显示界面。
using System;
using System.Text.Json;
using CtorCheck.Fixture;

namespace CtorCheck.Harness
{
    internal static class Program
    {
        private static int Main()
        {
            // 高（期望：普通版 OK，保护版 FAIL）。H-MidRisk 原是"中"，修订 1 并入高。
            Run("H-OnlyParam", new OnlyParam("ann", 3), 2);
            Run("H-AnonProps", AnonHolder.WithProps(), 2);
            Run("H-IntRec", new IntRec("ann"), 1);
            Run("H-Box", new Box<int>(5), 1);
            Run("H-Pt", new Pt(1, 2), 2);
            Run("H-NestedInternal", OuterPub2.MakeIntInner(), 1);
            Run("H-PubInnerInInternal", OuterInt2.MakePubInner(), 1);
            Run("H-MidRisk", new MidRisk("ann"), 1);
            Run("H-InternalPropsOnly", new InternalDto { Name = "ann", Count = 3 }, 2);
            Run("H-GetOnlyProp", new GetOnlyDto(), 1);

            // 不列出（期望：普通版和保护版都 OK）
            Run("N-PubPublicCtor", new PubPublicCtor("ann"), 1);
            Run("N-PubRec", new PubRec("ann", 3), 2);
            Run("N-ProtInnerInPublic", OuterPub.MakeProtInner(), 1);
            Run("N-NoPublicInstanceProps", new PropEdge(), 0);
            Run("N-InheritedFromPublic", new InheritedOnly { Name = "ann" }, 1);

            // 低（spec 10 的假设：只有构造函数被特殊标记时才相关）
            //   没有标记的低：保护版结果与普通版相同
            //   带 [JsonConstructor] 标记的低：普通版 OK，保护版 FAIL
            Run("L-PubLowInternalCtor", new PubLowInternalCtor { X = 4 }, 1);
            Run("L-SealedPubRec", new SealedPubRec("ann"), 1);
            Run("L-AnnotatedInternal", new AnnotatedInternal("ann"), 1);
            return 0;
        }

        private static void Run(string id, object value, int expectedProps)
        {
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
    }
}
