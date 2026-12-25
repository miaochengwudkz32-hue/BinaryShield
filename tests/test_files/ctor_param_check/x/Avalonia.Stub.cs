// ctor_param_check 基准 X 组：测试用的假程序集。文件名以 Avalonia 开头，但它不是 Avalonia。
// 编译为 Avalonia.Stub.dll（程序集名 Avalonia.Stub）。引用它的 DLL 在报告里应有提示行（spec 第 15.5 节）。
namespace Avalonia.Stub
{
    public static class Marker
    {
        public static string Name() { return "stub"; }
    }
}
