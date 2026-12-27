// platform_scan 基准 S 组的测试输入（编译成 StringsA.dll）。
// spec 第 4 节 S1 看的是运行时的字符串内容（ldstr 的值），不是源码的写法。
namespace Fix.S
{
    public static class Paths
    {
        // 中：盘符开头
        public static string Drive() { return @"C:\Temp\out.txt"; }

        // 中：UNC 路径
        public static string Unc() { return @"\\server\share\file.txt"; }

        // 低：相对路径
        public static string Relative() { return @"data\config.xml"; }

        // 低：正则
        public static string RegexLike() { return @"\d+"; }

        // 不列出：不含反斜杠
        public static string Plain() { return "plain text"; }

        // 不列出：源码里写的是 \n，运行时字符串里是换行符，不含反斜杠
        public static string Escape() { return "line1\nline2"; }

        // 不列出：只有盘符，没有反斜杠
        public static string DriveOnly() { return "C:"; }

        // 运行时拼接：盘符来自变量，拼接的结果不查（所以不是中）；只有字面量 @"\Temp" 是低
        public static string Concat()
        {
            string drive = "C:";
            return drive + @"\Temp";
        }
    }
}
