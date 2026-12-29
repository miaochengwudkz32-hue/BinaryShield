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
    // D11（2026-12-29 加入，只记录）：派生类内的调用。调用方是派生类，直接引用继承成员，不写 base.。
    // 三组基类分别是内部、受保护、受保护的内部。每组的派生类有 Method（普通方法）、Get（读 Name）、Set（写 Name）。
    // Self 方法在基类自己的方法体里调用同样的成员（调用方是 N 本身）。
    public class OuterSelf
    {
        internal class IBase
        {
            public string Name { get { return "ann"; } set { } }
            public string Greet() { return "hi"; }
            public object SelfMethod() { return Greet(); }
            public object SelfGet() { return Name; }
            public object SelfSet() { Name = "ann"; return "ok"; }
        }
        internal class IDer : IBase
        {
            public object Method() { return Greet(); }
            public object Get() { return Name; }
            public object Set() { Name = "ann"; return "ok"; }
            // D11：派生类的方法调用继承的自调用方法；基类方法体内的 Greet、Name 才是要测的调用（经派生类进入，避开外层直接调用内部基类）。
            public object CallSelfMethod() { return SelfMethod(); }
            public object CallSelfGet() { return SelfGet(); }
            public object CallSelfSet() { return SelfSet(); }
        }
        protected class PBase
        {
            public string Name { get { return "ann"; } set { } }
            public string Greet() { return "hi"; }
            public object SelfMethod() { return Greet(); }
            public object SelfGet() { return Name; }
            public object SelfSet() { Name = "ann"; return "ok"; }
        }
        protected class PDer : PBase
        {
            public object Method() { return Greet(); }
            public object Get() { return Name; }
            public object Set() { Name = "ann"; return "ok"; }
        }
        protected internal class PIBase
        {
            public string Name { get { return "ann"; } set { } }
            public string Greet() { return "hi"; }
            public object SelfMethod() { return Greet(); }
            public object SelfGet() { return Name; }
            public object SelfSet() { Name = "ann"; return "ok"; }
        }
        protected internal class PIDer : PIBase
        {
            public object Method() { return Greet(); }
            public object Get() { return Name; }
            public object Set() { Name = "ann"; return "ok"; }
        }

        public static object IDerMethod() { return new IDer().Method(); }
        public static object IDerGet() { return new IDer().Get(); }
        public static object IDerSet() { return new IDer().Set(); }
        public static object IDerCallSelfMethod() { return new IDer().CallSelfMethod(); }
        public static object IDerCallSelfGet() { return new IDer().CallSelfGet(); }
        public static object IDerCallSelfSet() { return new IDer().CallSelfSet(); }
        public static object PDerMethod() { return new PDer().Method(); }
        public static object PDerGet() { return new PDer().Get(); }
        public static object PDerSet() { return new PDer().Set(); }
        public static object PIDerMethod() { return new PIDer().Method(); }
        public static object PIDerGet() { return new PIDer().Get(); }
        public static object PIDerSet() { return new PIDer().Set(); }
        public static object IBaseSelfMethod() { return new IBase().SelfMethod(); }
        public static object IBaseSelfGet() { return new IBase().SelfGet(); }
        public static object IBaseSelfSet() { return new IBase().SelfSet(); }
        public static object PBaseSelfMethod() { return new PBase().SelfMethod(); }
        public static object PBaseSelfGet() { return new PBase().SelfGet(); }
        public static object PBaseSelfSet() { return new PBase().SelfSet(); }
        public static object PIBaseSelfMethod() { return new PIBase().SelfMethod(); }
        public static object PIBaseSelfGet() { return new PIBase().SelfGet(); }
        public static object PIBaseSelfSet() { return new PIBase().SelfSet(); }
    }

    // D11（嵌套派生类，2026-12-29 加入，只记录）：派生类嵌套在它的基类之内。三组与 OuterSelf 相同。
    public class OuterNested
    {
        internal class IBase
        {
            public string Name { get { return "ann"; } set { } }
            public string Greet() { return "hi"; }
            internal class INest : IBase
            {
                public object Method() { return Greet(); }
                public object Get() { return Name; }
                public object Set() { Name = "ann"; return "ok"; }
            }
        }
        protected class PBase
        {
            public string Name { get { return "ann"; } set { } }
            public string Greet() { return "hi"; }
            public class PNest : PBase
            {
                public object Method() { return Greet(); }
                public object Get() { return Name; }
                public object Set() { Name = "ann"; return "ok"; }
            }
        }
        protected internal class PIBase
        {
            public string Name { get { return "ann"; } set { } }
            public string Greet() { return "hi"; }
            public class PINest : PIBase
            {
                public object Method() { return Greet(); }
                public object Get() { return Name; }
                public object Set() { Name = "ann"; return "ok"; }
            }
        }

        public static object INestMethod() { return new IBase.INest().Method(); }
        public static object INestGet() { return new IBase.INest().Get(); }
        public static object INestSet() { return new IBase.INest().Set(); }
        public static object PNestMethod() { return new PBase.PNest().Method(); }
        public static object PNestGet() { return new PBase.PNest().Get(); }
        public static object PNestSet() { return new PBase.PNest().Set(); }
        public static object PINestMethod() { return new PIBase.PINest().Method(); }
        public static object PINestGet() { return new PIBase.PINest().Get(); }
        public static object PINestSet() { return new PIBase.PINest().Set(); }
    }
    // 补测（2026-12-29 加入，只记录）：派生类覆写（override）的方法与属性。经派生类引用（成员声明在派生类中）与经基类引用（成员声明在内部基类中）各一组；受保护基类的覆写也测一个。
    public class OuterOverride
    {
        internal class OBase
        {
            public virtual string Name { get { return "ann"; } }
            public virtual string Greet() { return "hi"; }
        }
        internal class ODer : OBase
        {
            public override string Name { get { return "bob"; } }
            public override string Greet() { return "hey"; }
        }
        protected class PBase
        {
            public virtual string Greet() { return "hi"; }
        }
        protected class PDer : PBase
        {
            public override string Greet() { return "yo"; }
        }

        public static object OvGetDer() { return new ODer().Name; }
        public static object OvMethodDer() { return new ODer().Greet(); }
        public static object OvGetBase() { OBase b = new ODer(); return b.Name; }
        public static object OvMethodBase() { OBase b = new ODer(); return b.Greet(); }
        public static object OvMethodProtBase() { PBase b = new PDer(); return b.Greet(); }
    }

    // 补测（泛型，2026-12-29 加入，只记录）：内部泛型基类经派生类引用，直接引用泛型实例，以及受保护泛型基类经派生类引用。
    public class OuterGeneric
    {
        internal class GBase<T>
        {
            public T Value { get; set; }
            public string Name { get { return "ann"; } }
            public string Greet() { return "hi"; }
        }
        internal class GDer : GBase<string> { }
        protected class PGBase<T>
        {
            public string Greet() { return "hi"; }
        }
        protected class PGDer : PGBase<int> { }

        public static object GnGetDer() { return new GDer().Name; }
        public static object GnMethodDer() { return new GDer().Greet(); }
        public static object GnSetDer() { GDer g = new GDer(); g.Value = "x"; return "ok"; }
        public static object GnGetDirect() { return new GBase<int>().Name; }
        public static object GnMethodDirect() { return new GBase<int>().Greet(); }
        public static object GnMethodProtDer() { return new PGDer().Greet(); }
    }

    // 补测（接口，2026-12-29 加入，只记录）：经接口引用调用非公开接口的成员。接口不是基类，工具不列出；这里只记录保护版的运行结果。
    public class OuterInterface
    {
        internal interface IGreeter
        {
            string Greet();
            string Name { get; }
        }
        internal class IImpl : IGreeter
        {
            public string Greet() { return "hi"; }
            public string Name { get { return "ann"; } }
        }

        public static object IfMethodIface() { IGreeter g = new IImpl(); return g.Greet(); }
        public static object IfGetIface() { IGreeter g = new IImpl(); return g.Name; }
        public static object IfMethodImpl() { return new IImpl().Greet(); }
    }

    // 补测（非派生的嵌套调用方，2026-12-29 加入，只记录）：调用方嵌套在基类之内，但不是它的派生类（工具记为信息）。内部与受保护两组。
    public class OuterNonDerived
    {
        internal class NBase
        {
            public string Name { get { return "ann"; } }
            public string Greet() { return "hi"; }
            internal class Helper
            {
                public object ReadName(NBase b) { return b.Name; }
                public object CallGreet(NBase b) { return b.Greet(); }
                public object ReadDerName() { return new NDer().Name; }
            }
        }
        internal class NDer : NBase { }
        protected class PNBase
        {
            public string Greet() { return "hi"; }
            protected internal class PHelper
            {
                public object CallGreet(PNBase b) { return b.Greet(); }
            }
        }

        protected class PNDer : PNBase { }

        public static object NcReadNameHelper() { return new NBase.Helper().ReadName(new NBase()); }
        public static object NcCallGreetHelper() { return new NBase.Helper().CallGreet(new NBase()); }
        public static object NcReadDerNameHelper() { return new NBase.Helper().ReadDerName(); }
        public static object NcCallGreetProtHelper() { return new PNBase.PHelper().CallGreet(new PNBase()); }
    }
    // 对照（2026-12-29 加入，只记录）：虚方法与虚属性声明在内部类型中，这个类型不是任何类型的基类（工具不列出）。用来判断保护版的抛出是否只与虚成员有关。
    public class OuterVirtual
    {
        internal class VNotBase
        {
            public virtual string Hi() { return "hi"; }
            public virtual string Name { get { return "ann"; } }
        }

        public static object VMethod() { return new VNotBase().Hi(); }
        public static object VGet() { return new VNotBase().Name; }
    }
}
