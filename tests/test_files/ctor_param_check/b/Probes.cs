// ctor_param_check 基准 B 组的附加探针（修订 4，spec 第 15.11 节；D11、D12）。
// 只由 b\CtorCheckB.csproj 编译，不进入 edge\CtorCheckEdge.dll，所以分类检查（I、V、G、C 组）不受影响。
// NS 组（D12）：基类只有 get 属性，没有 set 方法。用来区分保护版的 JSON 丢失是不是只和 set 方法有关。
// V-2 组（D11）：set 方法的崩溃范围，见 Program.cs 的 S-* 行。
namespace CtorCheck.Probe
{
    public class OuterN
    {
        // NS-4：protected internal 基类，只有 get 属性（没有 set）
        protected internal class NBasePI
        {
            private readonly string _n = "base";
            public string Name { get { return _n; } }
        }

        // NS-1：受保护的派生类，继承 NBasePI.Name（只读），自己没有属性
        protected class NDerP : NBasePI
        {
        }

        // NS-2：内部派生类，继承 NBasePI.Name（只读），自己没有属性
        internal class NDerI : NBasePI
        {
        }

        // NS-5：内部类，只有 get 属性；也是 NS-3 的基类
        internal class NBaseI
        {
            private readonly string _n = "baseI";
            public string Name { get { return _n; } }
        }

        // NS-3：内部派生类，继承 NBaseI.Name（只读），自己没有属性。与 D4 规则 2 的情形相同（D4 已确认，见 15.4）
        internal class NDerII : NBaseI
        {
        }

        public static object MakeNS1() { return new NDerP(); }
        public static object MakeNS2() { return new NDerI(); }
        public static object MakeNS3() { return new NDerII(); }
        public static object MakeNS4() { return new NBasePI(); }
        public static object MakeNS5() { return new NBaseI(); }
    }

    // V-2：set 方法的崩溃范围。下面的工厂方法在外层类 OuterS 里面做 set（Program.cs 的 S-PI-1/2、S-P-1/2、S-I-1/2）。
    // 在 Main 里做 set 的版本见 Program.cs 的 S-PI-3/4、S-I-3/4。
    public class OuterS
    {
        // S-PI：protected internal 类型，set 的声明在它自己身上
        protected internal class SPI
        {
            public string Name { get; set; }
        }

        // S-PI：protected internal 派生类，set 的声明在基类 SPI 上
        protected internal class SPIDer : SPI
        {
        }

        // S-P：protected 类型（Main 访问不到）
        protected class SP
        {
            public string Name { get; set; }
        }

        // S-P：protected 派生类，set 的声明在基类 SP 上（Main 访问不到）
        protected class SPDer : SP
        {
        }

        // S-I：内部类型
        internal class SI
        {
            public string Name { get; set; }
        }

        // S-I：内部派生类，set 的声明在基类 SI 上
        internal class SIDer : SI
        {
        }

        public static object MakeSPI() { return new SPI { Name = "ann" }; }
        public static object MakeSPIDer() { return new SPIDer { Name = "ann" }; }
        public static object MakeSP() { return new SP { Name = "ann" }; }
        public static object MakeSPDer() { return new SPDer { Name = "ann" }; }
        public static object MakeSI() { return new SI { Name = "ann" }; }
        public static object MakeSIDer() { return new SIDer { Name = "ann" }; }
    }

    // V-3（修订 4，spec 15.12）：set 方法的崩溃范围，第二轮。调用方在 Program.cs 的 V3-* 行（只记录，不判定）。
    // 顶层公开类：被另一个类设置（V3-T1）、被 Main 设置（V3-T2）、被自己设置（V3-T4、V3-T5）
    public class V3TopPub
    {
        public string Name { get; set; }
        public void SetSelf(string v) { this.Name = v; }
        public static object MakeSelf() { V3TopPub t = new V3TopPub(); t.Name = "ann"; return t; }
    }

    // 顶层内部类：被另一个类设置（V3-T3，预测 JSON 为 {}）
    internal class V3TopInt
    {
        public string Name { get; set; }
    }

    // 另一个顶层类里的工厂方法：设置 V3TopPub（V3-T1）和 V3TopInt（V3-T3）
    public static class V3Caller
    {
        public static object SetFromOtherClass() { return new V3TopPub { Name = "ann" }; }
        public static object SetInternal() { return new V3TopInt { Name = "ann" }; }
    }

    // 外层类 V3Outer，里面是公开嵌套类 V3Nested：外层类设置（V3-N1）、Main 设置（V3-N2）、嵌套类自己设置（V3-N3）
    public class V3Outer
    {
        public class V3Nested
        {
            public string Name { get; set; }
            public void SetSelf(string v) { this.Name = v; }
        }

        public static object MakeSet() { V3Nested n = new V3Nested(); n.Name = "ann"; return n; }
    }

    // 外层类 V3GetOuter，里面是公开嵌套类 V3GetNested（只读，用构造函数创建）：外层类读取 get 访问器（V3-G1）
    public class V3GetOuter
    {
        public class V3GetNested
        {
            private readonly string _n;
            public V3GetNested(string n) { _n = n; }
            public string Name { get { return _n; } }
        }

        public static object ReadNested() { return new V3GetNested("ann").Name; }
    }

    // 外层类 V3MethOuter，里面是公开嵌套类 V3MethNested：外层类调用普通方法（V3-M1）
    public class V3MethOuter
    {
        public class V3MethNested
        {
            public string Greet() { return "hi"; }
        }

        public static object CallNested() { return new V3MethNested().Greet(); }
    }

    // W2（修订 5，spec 15.16）：外层公开类直接读取或调用非公开嵌套类的成员（不经反射）。只记录（INFO）。
    // 非基类：没有其它类型从这些嵌套类派生，所以它们不在"基类"的情形里。
    public class OuterW2
    {
        // 内部嵌套类：get 访问器和普通方法
        internal class IntGet
        {
            private readonly string _n;
            public IntGet(string n) { _n = n; }
            public string Name { get { return _n; } }
            public string Greet() { return "hi"; }
        }

        // 受保护嵌套类：get 访问器和普通方法
        protected class ProtGet
        {
            private readonly string _n;
            public ProtGet(string n) { _n = n; }
            public string Name { get { return _n; } }
            public string Greet() { return "hi"; }
        }

        // 内部嵌套类：可读写属性（由外层类设置）
        internal class IntSet
        {
            public string Name { get; set; }
        }

        // 受保护嵌套类：可读写属性（由外层类设置）
        protected class ProtSet
        {
            public string Name { get; set; }
        }

        // 内部嵌套类：只读公开属性（由 Main 序列化）
        internal class IntGetOnly
        {
            private readonly string _n;
            public IntGetOnly(string n) { _n = n; }
            public string Name { get { return _n; } }
        }

        // 内部嵌套类：公开字段（G-3，IncludeFields = true）
        internal class IntNestedFieldDto
        {
            public int F = 2;
        }

        public static object ReadIntGet() { return new IntGet("ann").Name; }
        public static object CallIntGet() { return new IntGet("ann").Greet(); }
        public static object ReadProtGet() { return new ProtGet("ann").Name; }
        public static object CallProtGet() { return new ProtGet("ann").Greet(); }
        public static object SetIntSet() { return new IntSet { Name = "ann" }; }
        public static object SetProtSet() { return new ProtSet { Name = "ann" }; }
        public static object MakeIntGetOnly() { return new IntGetOnly("ann"); }
        public static object MakeIntNestedField() { return new IntNestedFieldDto(); }
    }

    // G-2（修订 5，spec 15.16）：公开类、公开字段（IncludeFields = true）。KeepPublicApi 应保留字段名。
    public class PubFieldDto
    {
        public int F = 2;
    }
}
