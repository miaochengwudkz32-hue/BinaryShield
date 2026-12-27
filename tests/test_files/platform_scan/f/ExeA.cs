// platform_scan 基准 F 组的测试输入（编译成 ExeA.exe，托管的可执行文件；spec 第 2 节：.dll 或 .exe）。
using System.Runtime.InteropServices;

namespace Fix.F
{
    public static class Program
    {
        [DllImport("user32.dll")]
        static extern bool MessageBeep(uint type);

        public static int Main()
        {
            return MessageBeep(0) ? 0 : 1;
        }
    }
}
