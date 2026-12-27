// platform_scan 基准 P 组的测试输入（编译成 PinvokeA.dll）。每个 DllImport 方法的期望结果写在
// tests\benchmarks\test_platform_scan.ps1 的 P 组里。
using System;
using System.Runtime.InteropServices;

namespace Fix.P
{
    public static class Native
    {
        // P1：列表里的 Windows 库
        [DllImport("kernel32.dll")]
        public static extern uint GetTickCount();

        // P1：没有 .dll 后缀
        [DllImport("user32")]
        public static extern bool MessageBeep(uint type);

        // P1：大写
        [DllImport("KERNEL32.DLL")]
        public static extern uint GetCurrentProcessId();

        // P1：入口名不同
        [DllImport("msvcrt.dll", EntryPoint = "puts")]
        public static extern int PutsWin(string s);

        // P1：入口名不同
        [DllImport("advapi32.dll", EntryPoint = "RegOpenKeyExW")]
        public static extern int RegOpen(IntPtr hKey, string subKey, int options, int access, out IntPtr result);

        // P0：Linux 库，不在列表里
        [DllImport("libc")]
        public static extern int getpid();

        // P0：不在列表里
        [DllImport("libSkiaSharp")]
        public static extern IntPtr sk_version();

        // P0：名字像 kernel32，但不是列表里的名字（精确匹配，不做前缀匹配）
        [DllImport("kernel32x.dll")]
        public static extern int NotWindows();

        // P0：Windows 库，但不在列表里（spec 第 9 节的已知限制）
        [DllImport("d3d11.dll")]
        public static extern int D3D11Stub();
    }
}
