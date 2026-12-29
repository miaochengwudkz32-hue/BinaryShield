// ctor_param_check 基准的测试类型。A 组（分类）和 B 组（STJ 往返）共用这个文件。
// 每个类型上方的注释写明：它对应 spec 第 11 节的哪一项，以及期望的类别（高 / 低 / 不列出）。
// 改动类型名或构造函数时，要同步修改 tests\benchmarks\test_ctor_param_check.ps1 里的期望表。
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Serialization;
using System.Threading.Tasks;

namespace CtorCheck.Fixture
{
    // A：内部类，只有带参数的构造函数 → 高
    internal sealed class OnlyParam
    {
        public OnlyParam(string name, int count) { Name = name; Count = count; }
        public string Name { get; }
        public int Count { get; }
    }

    // A：内部类，有 public 无参构造函数，也有带参数的构造函数 → 高（前是"中"，中已并入高）。B 组 H-MidRisk。
    internal sealed class MidRisk
    {
        public MidRisk() { }
        public MidRisk(string name) { Name = name; }
        public string Name { get; set; }
    }

    // A：内部类，只有默认构造函数，但有公开属性 → 高（只靠公开属性；起列出）。
    // 保护后 STJ 把它序列化成 {}（不报错，数据静默丢失）。B 组 H-InternalPropsOnly 验证这一点（2026-12-24）。
    internal sealed class InternalDto
    {
        public string Name { get; set; }
        public int Count { get; set; }
    }

    // A：内部类，只有默认构造函数，有公开的只读属性 → 高（只靠公开属性）。B 组 H-GetOnlyProp。
    internal sealed class GetOnlyDto
    {
        public string Id { get; } = "g1";
    }

    // A：内部类，只有默认构造函数；下面这些都不计：静态属性、索引器、公开字段、私有属性 → 不列出。
    // B 组 NoPublicInstanceProps（没有公开实例属性）：STJ 只序列化公开实例属性，所以保护前后都是 {}。
    internal sealed class PropEdge
    {
        public static int Shared { get; set; }
        public int this[int i] { get { return i; } }
        public int Field = 1;
        private string Secret { get; set; } = "s";
    }

    // A：公开基类，有公开属性 → 不列出（公开类型，属性不受影响）。
    public class PublicBase
    {
        public string Name { get; set; }
    }

    // A：内部类，只有默认构造函数，属性全部继承自公开基类 → 不列出（属性声明在公开基类上，不计）。
    // B 组 PropInheritedFromPublicBase（属性声明在公开基类上）：基类是公开的，保护后属性仍然公开，STJ 结果不变。
    internal sealed class InheritedOnly : PublicBase
    {
    }

    // A：内部类，两个带参数的构造函数（逐个列出）→ 高，2 个构造函数。
    // STJ 遇到两个带参构造函数会报错，所以它不进 B 组。
    internal sealed class TwoParamCtors
    {
        public TwoParamCtors(string a) { A = a; }
        public TwoParamCtors(int a, int b) { A = a.ToString(); B = b; }
        public string A { get; }
        public int B { get; }
    }

    // A：公开类，带参数的构造函数是 internal → 低
    public class PubLowInternalCtor
    {
        public PubLowInternalCtor() { }
        internal PubLowInternalCtor(int x) { X = x; }
        public int X { get; set; }
    }

    // A：公开类，带参数的构造函数是 internal，并标了 [JsonConstructor] → 低（B 组看它与 STJ 的关系）
    public class AnnotatedInternal
    {
        [JsonConstructor]
        internal AnnotatedInternal(string name) { Name = name; }
        public string Name { get; set; }
    }

    // A：公开类，只有 public 的带参数构造函数 → 不列出
    public class PubPublicCtor
    {
        public PubPublicCtor(string name) { Name = name; }
        public string Name { get; }
    }

    // A：公开类，只有 protected 的带参数构造函数（protected 视为公开）→ 不列出
    public class PubProtCtor
    {
        protected PubProtCtor(int x) { X = x; }
        public int X { get; }
    }

    // A：公开 record（主构造函数 public，复制构造函数 protected）→ 不列出
    public record PubRec(string Name, int Count);

    // A：公开 sealed record（复制构造函数是 private）→ 低（B 组看：STJ 用主构造函数，结果不变）
    public sealed record SealedPubRec(string Name);

    // A：内部 record → 高
    internal record IntRec(string Name);

    // A：内部泛型类（全名带反引号，Box`1）→ 高
    internal sealed class Box<T>
    {
        public Box(T value) { Value = value; }
        public T Value { get; }
    }

    // A：内部结构体，只有带参数的构造函数 → 高。
    // 属性可写（get; set;）：普通版 STJ 对结构体用默认构造再设置属性，所以普通版能往返。
    // 如果属性只读，普通版 STJ 就不能往返，与保护无关，会污染 B 组的结果。
    internal struct Pt
    {
        public Pt(int x, int y) { X = x; Y = y; }
        public int X { get; set; }
        public int Y { get; set; }
    }

    // A：内部抽象类，protected 构造函数 → 高，报告里有"抽象类型"备注
    internal abstract class AbsBase
    {
        protected AbsBase(string name) { Name = name; }
        public string Name { get; }
    }

    // A：公开抽象类，protected 构造函数 → 不列出
    public abstract class PubAbs
    {
        protected PubAbs(int x) { X = x; }
        public int X { get; }
    }

    // A：公开外层 + protected 嵌套类（两者都视为公开）→ 不列出（全名 OuterPub/ProtInner）
    public class OuterPub
    {
        protected class ProtInner
        {
            public ProtInner(int x) { X = x; }
            public int X { get; }
        }
        public static object MakeProtInner() { return new ProtInner(7); }
    }

    // A：内部外层 + protected 嵌套类 → 高（外层非公开，嵌套类也非公开）
    internal class OuterInt
    {
        protected class ProtInnerInInt
        {
            public ProtInnerInInt(int x) { X = x; }
            public int X { get; }
        }
    }

    // A：公开外层 + 内部嵌套类 → 高（全名 OuterPub2/IntInner）
    public class OuterPub2
    {
        internal class IntInner
        {
            public IntInner(int x) { X = x; }
            public int X { get; }
        }
        public static object MakeIntInner() { return new IntInner(3); }
    }

    // A：内部外层里的公开嵌套类 → 高（全名 OuterInt2/PubInner）
    internal class OuterInt2
    {
        public class PubInner
        {
            public PubInner(int x) { X = x; }
            public int X { get; }
        }
        public static object MakePubInner() { return new PubInner(4); }
    }

    // A：委托 → 跳过（计入"委托"计数）
    public delegate void PubHandler(int x);
    internal delegate int CalcOp(int a, int b);

    // A：迭代器。编译器生成的 <Count3>d__0 有带参数的构造函数 → 跳过（计入"编译器生成"计数）
    public static class Iter
    {
        public static IEnumerable<int> Count3()
        {
            yield return 1;
            yield return 2;
            yield return 3;
        }
    }

    // A：异步方法。编译器生成的状态机是结构体，没有构造函数 → 不列出，也不计数
    public static class AsyncHolder
    {
        public static async Task<int> Work()
        {
            await Task.Delay(1);
            return 1;
        }
    }

    // A：匿名类型。有属性 → 内部类、public 的带参数构造函数 → 高（保护后参数名被清空，已复现）。
    //    没有属性 → 只有无参构造函数 → 不列出。
    public static class AnonHolder
    {
        public static object WithProps() { return new { Name = "ann", Count = 3 }; }
        public static object Empty() { return new { }; }
    }

    // A：多个 from 加 let。编译器可能生成 <>h__TransparentIdentifier（spec 5.1 规定不排除），
    //    并生成一个 3 个属性的匿名类型 → 高。
    public static class LinqHolder
    {
        public static object Triples(int[] xs, int[] ys)
        {
            return from a in xs
                   from b in ys
                   let c = a + b
                   select new { a, b, c };
        }
    }
}

// A：Avalonia 规则（spec 5.1）。这些类型计入"Avalonia 规则跳过"，不列出。
namespace Avalonia.Fake
{
    internal sealed class AvHidden
    {
        public AvHidden(string s) { S = s; }
        public string S { get; }
    }
}

namespace CompiledAvaloniaXaml
{
    // 外层和它的嵌套类 Inner 都计入跳过（嵌套类取外层的命名空间）
    internal class XamlHolder
    {
        public XamlHolder(int x) { X = x; }
        public int X { get; }

        public class Inner
        {
            public Inner(int y) { Y = y; }
            public int Y { get; }
        }
    }
}

// 陷阱命名空间：不匹配 Avalonia 规则，所以是 高，不计入跳过
namespace AvaloniaApp
{
    internal sealed class TrapApp
    {
        public TrapApp(string s) { S = s; }
        public string S { get; }
    }
}

namespace CompiledAvaloniaXamlHelper
{
    internal sealed class TrapHelper
    {
        public TrapHelper(string s) { S = s; }
        public string S { get; }
    }
}

namespace MyApp.Avalonia
{
    internal sealed class TrapMy
    {
        public TrapMy(string s) { S = s; }
        public string S { get; }
    }
}
