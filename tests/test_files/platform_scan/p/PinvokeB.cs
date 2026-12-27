// platform_scan 基准 F 组的测试输入（编译成 PinvokeB.dll，放在输入文件夹的子文件夹 sub 里）。
// 文件夹模式只看第一层，所以它不应出现在报告里（spec 第 2 节，不递归）。
using System.Runtime.InteropServices;

namespace Fix.P.Sub
{
    public static class SubNative
    {
        [DllImport("kernel32.dll")]
        public static extern uint GetTickCount();
    }
}
