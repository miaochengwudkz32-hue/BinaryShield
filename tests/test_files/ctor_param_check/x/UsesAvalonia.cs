// ctor_param_check 基准 X 组：引用了 Avalonia.Stub.dll 的程序集（UsesAvalonia.dll）。
// 报告里应有一行："提示: 本程序集引用了 Avalonia。..."（spec 第 15.5 节）。
namespace UsesAvalonia
{
    internal class Vm
    {
        public Vm(string s) { S = s; }
        public string S { get; private set; }
    }

    public static class Entry
    {
        public static string Run() { return Avalonia.Stub.Marker.Name() + new Vm("x").S; }
    }
}
