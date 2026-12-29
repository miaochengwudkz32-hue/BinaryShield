// base_member_check 基准 B7 用的假程序集（程序集名 Avalonia.Stub）。它是测试替身，不是 Avalonia。
namespace Avalonia
{
    public class StubBase
    {
        public string Name { get { return "ann"; } }
        public string Greet() { return "hi"; }
        public string Greet(int n) { return "n"; }
    }
}
