// base_member_check 基准 B7 的输入：公开嵌套类派生自另一个程序集（Avalonia.Stub.dll）里的公开类型。
using Avalonia;

namespace BmcProbe.Cross
{
    public class OuterCross
    {
        public class CrossDer : StubBase { }

        public static object ReadCross() { return new CrossDer().Name; }
        public static object CallCross() { return new CrossDer().Greet(); }
    }

    // B13（D10）：外部基类的重载。OvDer 自己声明了 Greet(string)；Greet() 和 Greet(int) 属于外部基类 StubBase。
    public class OuterOverload
    {
        public class OvDer : StubBase
        {
            public string Greet(string s) { return s; }
        }

        public static object CallNoArg() { return new OvDer().Greet(); }
        public static object CallInt() { return new OvDer().Greet(5); }
        public static object CallStr() { return new OvDer().Greet("x"); }
    }
}
