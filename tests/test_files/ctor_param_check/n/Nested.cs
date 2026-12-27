// ctor_param_check 基准：嵌套类的有效可见性（spec 第 15.4 节第 2 条，2026-12-27）。
// 由 tests\benchmarks\test_ctor_param_check.ps1 的 SETUP-4 用 csc 编译成 CtorCheckN.dll（不用 dotnet build）。
// 有效可见性 = 类型自己和所有外层类型的可见性的组合。公开的嵌套类放在 internal 外层里，有效可见性是 internal。
// C# 规定：派生类的可访问性不能比基类窄（CS0060）。下面的写法都已用 csc（C# 5）编译通过。
namespace CtorCheck.Nested
{
    // N1（正例）：internal 外层里的公开嵌套类，派生自 internal 顶层基类 NBaseTop（公开属性 Name）。
    // 期望：[高]，标签 [public；外层类型非公开]，继承行：声明在 CtorCheck.Nested.NBaseTop 上: Name。
    // 旧代码只看类型自己的声明（public），直接返回，不写继承行（漏报）。
    internal class NOuter1
    {
        public class NDerivedNested : NBaseTop
        {
        }
    }

    // 被 N1 和 N6 继承。期望：[高]，公开属性 Name（类型自己是 internal）。
    internal class NBaseTop
    {
        public string Name { get; set; }
    }

    // N2（正例）：internal 顶层类派生自 internal 外层里的公开嵌套类 NBaseNested（公开属性 Count）。
    // 期望：NDerivedTop 为 [高]，标签 [internal]，继承行：声明在 CtorCheck.Nested.NOuter2/NBaseNested 上: Count。
    // 旧代码看基类自己的声明（public），不计入（漏报）。
    internal class NOuter2
    {
        public class NBaseNested
        {
            public int Count { get; set; }
        }
    }

    internal class NDerivedTop : NOuter2.NBaseNested
    {
    }

    // N3（负例）：公开外层里的公开嵌套类 NBasePub 是有效公开的基类，它的属性保护后仍然公开，不计。
    // 期望：NDerivedFromPub 不列出。
    public class NOuter3
    {
        public class NBasePub
        {
            public string Label { get; set; }
        }
    }

    internal class NDerivedFromPub : NOuter3.NBasePub
    {
    }

    // N4（负例）：internal 外层里的公开嵌套类派生自公开顶层基类 PublicBaseTop。基类有效公开，不计。
    // 期望：NOuter4/NDerivedFromPubTop 和 PublicBaseTop 都不列出。
    public class PublicBaseTop
    {
        public string Title { get; set; }
    }

    internal class NOuter4
    {
        public class NDerivedFromPubTop : PublicBaseTop
        {
        }
    }

    // N5（负例）：非公开基类没有公开实例属性（只有公开字段和方法）。期望：NBaseNoProp 和 NDerivedNoProp 都不列出。
    internal class NBaseNoProp
    {
        public int Field = 1;

        public void Method()
        {
        }
    }

    internal class NDerivedNoProp : NBaseNoProp
    {
    }

    // N6（链）：internal 外层里的公开嵌套类 NMid6 派生自 NBaseTop，自己有公开属性 Tag。
    // NDeep6 是 internal 顶层类，派生自 NMid6。
    // 期望：NMid6 为 [高]，公开属性 Tag，继承行 Name（声明在 NBaseTop 上）；
    //       NDeep6 为 [高]，两行继承：声明在 CtorCheck.Nested.NOuter6/NMid6 上: Tag，和 声明在 CtorCheck.Nested.NBaseTop 上: Name。
    // 旧代码：NMid6 没有继承行；NDeep6 没有 Tag 那一行（NMid6 的有效可见性没有计入）。
    internal class NOuter6
    {
        public class NMid6 : NBaseTop
        {
            public string Tag { get; set; }
        }
    }

    internal class NDeep6 : NOuter6.NMid6
    {
    }
}
