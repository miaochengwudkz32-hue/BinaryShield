// base_member_check 基准的探针类型（spec 第 11 节）。
// 语法限定为 C# 5，使 csc（.NET Framework 4.x）也能编译。每个方法对应 Program.cs 中的一个用例。
namespace BmcProbe
{
    // B1：公开外层类的方法，经派生类调用嵌套基类的 get 访问器和普通方法。三种访问级别各一组。
    public class OuterBaseAccess
    {
        internal class IntBase { public string Name { get { return "ann"; } } public string Greet() { return "hi"; } }
        internal class IntDer : IntBase { }
        protected class ProtBase { public string Name { get { return "ann"; } } public string Greet() { return "hi"; } }
        protected class ProtDer : ProtBase { }
        protected internal class PIBase { public string Name { get { return "ann"; } } public string Greet() { return "hi"; } }
        protected internal class PIDer : PIBase { }

        public static object ReadIntBaseGet() { return new IntDer().Name; }
        public static object CallIntBaseGreet() { return new IntDer().Greet(); }
        public static object ReadProtBaseGet() { return new ProtDer().Name; }
        public static object CallProtBaseGreet() { return new ProtDer().Greet(); }
        public static object ReadPIBaseGet() { return new PIDer().Name; }
        public static object CallPIBaseGreet() { return new PIDer().Greet(); }
    }

    // B2（S 型）：公开外层类的方法，对嵌套基类的 set 访问器赋值。每种访问级别各有直接赋值与经派生类赋值两个方法。
    public class OuterBaseSet
    {
        internal class ISetBase { public string Name { get; set; } }
        internal class ISetDer : ISetBase { }
        protected class PSetBase { public string Name { get; set; } }
        protected class PSetDer : PSetBase { }
        protected internal class PISetBase { public string Name { get; set; } }
        protected internal class PISetDer : PISetBase { }

        public static object SetIDirect() { return new ISetBase { Name = "ann" }; }
        public static object SetIViaDer() { return new ISetDer { Name = "ann" }; }
        public static object SetPDirect() { return new PSetBase { Name = "ann" }; }
        public static object SetPViaDer() { return new PSetDer { Name = "ann" }; }
        public static object SetPIDirect() { return new PISetBase { Name = "ann" }; }
        public static object SetPIViaDer() { return new PISetDer { Name = "ann" }; }
    }

    // B3：派生类的方法用 base. 调用基类成员。spec §5 规定不列出（D4 新增的探针）。
    public class OuterBaseCall
    {
        protected class CallBase { public string Name { get { return "ann"; } } public string Greet() { return "hi"; } }
        protected class CallDer : CallBase
        {
            public string ViaBase() { return base.Greet() + base.Name; }
        }

        public static object CallViaBase() { return new CallDer().ViaBase(); }
    }

    // B4：调用方在外层类之外（公开静态类 MainSide 的普通方法；不用 lambda，因为编译器生成的类不是公开的）。
    // 经派生类的 get、普通方法和 set。set 的两个与 ctor_param_check 的 S-I-4、S-PI-4 对应。
    public static class MainSide
    {
        public static object GetIntDerName() { return new OuterBaseAccess.IntDer().Name; }
        public static object CallIntDerGreet() { return new OuterBaseAccess.IntDer().Greet(); }
        public static object GetPIDerName() { return new OuterBaseAccess.PIDer().Name; }
        public static object CallPIDerGreet() { return new OuterBaseAccess.PIDer().Greet(); }
        public static object SetIntDer() { return new OuterBaseSet.ISetDer { Name = "ann" }; }
        public static object SetPIDer() { return new OuterBaseSet.PISetDer { Name = "ann" }; }
    }

    // B4d 对照（第一次运行后加入，只记录）：调用方类型是非公开的（internal）。早先的规则只看调用方类型是否公开，所以这里的调用不应计入风险。
    internal static class InternalSide
    {
        public static object GetIntDerName() { return new OuterBaseAccess.IntDer().Name; }
        public static object SetIntDer() { return new OuterBaseSet.ISetDer { Name = "ann" }; }
        public static object SetPIDer() { return new OuterBaseSet.PISetDer { Name = "ann" }; }
    }

    // B5：顶层（非嵌套）的内部基类，经嵌套派生类调用它的成员。N 不是嵌套类型，spec §5 记为 INFO（D4 新增）。
    internal class TopBase { public string Name { get { return "ann"; } } public string Greet() { return "hi"; } }

    public class OuterTop
    {
        internal class TopDer : TopBase { }

        public static object ReadTopGet() { return new TopDer().Name; }
        public static object CallTopGreet() { return new TopDer().Greet(); }
    }

    // B6：公开嵌套基类，经派生类调用它的成员。N 是公开的，spec §5 记为 INFO（D4 新增，未测）。
    public class OuterPub
    {
        public class PubBase { public string Name { get { return "ann"; } } public string Greet() { return "hi"; } }
        public class PubDer : PubBase { }

        public static object ReadPubGet() { return new PubDer().Name; }
        public static object CallPubGreet() { return new PubDer().Greet(); }
    }
}
