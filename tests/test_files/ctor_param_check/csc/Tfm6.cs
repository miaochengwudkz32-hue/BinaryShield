// T 组用的合成标记：只写入 TargetFrameworkAttribute，让工具读到 .NETCoreApp,Version=v6.0。
// 用 csc 编译（不需要 net6.0 SDK）。工具只读元数据，不运行这里的代码。
[assembly: System.Runtime.Versioning.TargetFramework(".NETCoreApp,Version=v6.0")]

public class Tfm6Marker
{
    public Tfm6Marker() { }
}
