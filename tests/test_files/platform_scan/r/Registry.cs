// platform_scan 基准 R 组的测试输入（编译成 RegistryA.dll）。
using System;
using Microsoft.Win32;

namespace Fix.R
{
    // 本程序集自己的类型。全名是 Fix.R.Registry，不是 Microsoft.Win32.Registry，所以 R1 不应计（全名精确匹配）
    public static class Registry
    {
        public static int Value() { return 7; }
    }

    public static class Reads
    {
        // R1，成员引用：Microsoft.Win32.Registry.CurrentUser 和 RegistryKey.OpenSubKey
        public static bool MemberRead()
        {
            using (RegistryKey key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey("Software"))
            {
                return key != null;
            }
        }

        // R1，类型引用：typeof(RegistryView)
        public static Type ViewType() { return typeof(RegistryView); }

        // R1，方法签名中的类型引用：RegistryKey 参数
        public static int KeyParam(RegistryKey key) { return key == null ? 0 : 1; }

        // 不列出：只用了本程序集的 Fix.R.Registry
        public static int CustomRegistryUse() { return Registry.Value(); }

        // 不列出：Microsoft.Win32.RegistryHelper 的名字以 Registry 开头，但全名不同（不做前缀匹配）
        public static int PrefixLookalike() { return Microsoft.Win32.RegistryHelper.Get(); }

        // 已知局限（spec 第 4 节、第 9 节）：只声明了 RegistryKey 局部变量，没有调用它的成员。不计（基准记为 INFO）
        public static void DeclaredOnly()
        {
            RegistryKey unused = null;
            GC.KeepAlive(unused);
        }
    }
}

namespace Microsoft.Win32
{
    public static class RegistryHelper
    {
        public static int Get() { return 1; }
    }
}
