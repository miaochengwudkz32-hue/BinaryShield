// ctor_param_check 基准：边缘情况的测试类型（spec 第 15 节，修订 3；修订 4 按 D10 改了部分预期，见 15.11）。
// 同一个文件由两个项目编译：edge\CtorCheckEdge.csproj（分类检查：I、V、G、C 组）和 b\CtorCheckB.csproj（STJ 探针）。
// 每个类型上方的注释写明：对应 spec 第 15 节的哪一项，以及期望的结果。
// C# 规定：派生类的可访问性不能比基类窄（CS0060）。所以 C 组的派生类按可访问性选择修饰符，见各类型上方的注释。
using System.Text.Json.Serialization;

namespace CtorCheck.Edge
{
    // I：非公开接口，有公开属性 → 不列出，计入"接口"计数（spec 15.1）
    internal interface IFoo
    {
        string Name { get; }
    }

    // I：公开接口，有公开属性 → 不列出，也计入"接口"计数（有公开属性的接口都计数）
    public interface IPubFoo
    {
        int Id { get; }
    }

    // I：接口没有属性 → 不计数，不列出
    internal interface IMarker
    {
    }

    // I：非公开实现类，有带参数的构造函数和公开属性 → 高
    internal class FooInt : IFoo
    {
        public FooInt(string n) { Name = n; }
        public string Name { get; }
    }

    // I：公开实现类 → 不列出（公开类型，构造函数是 public）。探针 I-1 的内层对象用它
    public class FooPub : IFoo
    {
        public FooPub(string n) { Name = n; }
        public string Name { get; }
    }

    // I：公开泛型容器，属性的类型是 T。探针 I-1 用 Holder<IFoo>（只做序列化）→ 不列出
    public class Holder<T>
    {
        public T Item { get; set; }
    }

    // V：protected internal 嵌套类，带参数的构造函数 → 不列出（修订 4，D10：protected internal 按实测不列出）。
    //    探针 V-1a：保护版的构造函数参数名和属性都保留
    public class OuterV
    {
        protected internal class PI
        {
            public PI(int x) { X = x; }
            public int X { get; }
        }

        public static object MakePI() { return new PI(3); }
    }

    // V：公开类型，protected internal 带参数的构造函数（不标记）→ 不列出（修订 4，D10）。探针 V-1b
    public class PubLowPI
    {
        public PubLowPI() { }
        protected internal PubLowPI(int x) { X = x; }
        public int X { get; set; }
    }

    // V：同 PubLowPI，但 protected internal 构造函数加了 [JsonConstructor]（V-1c）→ 不列出（修订 4，D10）
    public class PubLowPIAnn
    {
        public PubLowPIAnn() { }
        [JsonConstructor]
        protected internal PubLowPIAnn(int x) { X = x; }
        public int X { get; set; }
    }

    // V：非公开类型，只有 protected internal 属性（两个访问器都不是 public）→ 不列出
    internal class PIPropOnly
    {
        protected internal string Note { get; set; }
    }

    // V：非公开类型，属性的 get 是 public，set 是 protected internal → 公开属性计入 → 高
    internal class PIMixed
    {
        public string Name { get; protected internal set; }
    }

    // V（修订 4 新增，D8、D10）：内部类，protected internal 带参数的构造函数，公开属性 X → 高，标签 [internal]。
    //    构造函数行写 [protected internal]（构造函数自己声明的级别）。这个类型不用于 B 组探针
    internal class InternalPICtor
    {
        protected internal InternalPICtor(int x) { X = x; }
        public int X { get; }
    }

    // V：公开外层里的 private protected 嵌套类，带参数的构造函数 → 高，标签 [private protected]
    public class OuterPP
    {
        private protected class PP
        {
            public PP(int x) { X = x; }
            public int X { get; }
        }
    }

    // G：非公开类型，有公开字段 F 和公开属性 Name → 高；报告的公开属性只有 Name（字段不列）
    internal class FieldAndProp
    {
        public int F = 1;
        public string Name { get; set; }
    }

    // G：非公开类型，只有公开字段 → 不列出（字段不计）。探针 G-1 用它（IncludeFields 的输出只记录，不判定）
    internal class OnlyFieldsDto
    {
        public int F = 2;
    }

    // C（修订 4 新增，D4 规则 2，2026-12-25 确认）：非公开基类，声明了公开属性 Name → 高，标签 [internal]
    internal class InhBaseInt
    {
        public string Name { get; set; }
    }

    // C（修订 4 新增，D4 规则 2）：非公开派生类，自己没有属性，继承了 InhBaseInt.Name → 高，标签 [internal]，
    //    并写一行"继承的公开属性（声明在 CtorCheck.Edge.InhBaseInt 上）: Name"（基准 C10）
    internal class InhDerivedInt : InhBaseInt
    {
        public InhDerivedInt() { }
    }

    // C：公开外层，里面是继承关系的各种组合
    public class OuterC
    {
        // C：protected internal 基类，声明了公开属性 Name → 不列出（修订 4，D10：protected internal 按公开处理）。
        //    探针 C-1a–e：保护版在外层类里创建对象时抛 MissingMethodException（见 15.11）
        protected internal class BaseC
        {
            public string Name { get; set; }
        }

        // C：受保护的派生类，继承了 BaseC.Name → 不列出（修订 4，D10）。探针 C-1a
        protected class DerivedC : BaseC
        {
            public DerivedC() { }
        }

        // C：沿继承链（DeepC → DerivedC → BaseC），继承了 Name → 不列出（修订 4，D10）。探针 C-1b
        protected class DeepC : DerivedC
        {
            public DeepC() { }
        }

        // C：非公开派生类，自己没有属性，继承了 BaseC.Name → 不列出（修订 4，D10：BaseC 按公开处理，所以不属于 D4 规则 2，见 15.4）。探针 C-1c
        internal class IntDerivedC : BaseC
        {
            public IntDerivedC() { }
        }

        // C：protected internal 基类，声明了 virtual 的公开属性 → 不列出（修订 4，D10）
        protected internal class BaseV
        {
            public virtual string Name { get; set; }
        }

        // C：受保护的派生类，override 了 Name → 不列出（以派生类自己的声明为准）。探针 C-1d
        protected class OverC : BaseV
        {
            public OverC() { }
            public override string Name { get; set; }
        }

        public static object MakeDerivedC() { return new DerivedC { Name = "ann" }; }
        public static object MakeDeepC() { return new DeepC { Name = "ann" }; }
        public static object MakeIntDerivedC() { return new IntDerivedC { Name = "ann" }; }
        public static object MakeOverC() { return new OverC { Name = "ann" }; }
    }

    // C：派生类的基类在 Avalonia 规则的命名空间里（Avalonia.Fake）。规则 4：该基类的属性不计 → 不列出
    public class OuterAv
    {
        // C：非公开派生类。用 internal 而不用 protected：protected 的访问域比 AvBase 大，会报 CS0060。探针 C-1e
        internal class DerivedAv : Avalonia.Fake.AvOuter.AvBase
        {
            public DerivedAv() { }
        }

        public static object MakeDerivedAv() { return new DerivedAv { Name = "ann" }; }
    }
}

namespace Avalonia.Fake
{
    public class AvOuter
    {
        // Avalonia 规则跳过：命名空间 Avalonia.Fake（嵌套类取外层的命名空间），计入"Avalonia 规则跳过"
        protected internal class AvBase
        {
            public string Name { get; set; }
        }
    }
}
