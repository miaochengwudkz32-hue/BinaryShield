// T 组用的合成标记：只写入 TargetFrameworkAttribute，让工具读到 .NETStandard,Version=v2.0。
// 用 csc 编译（不需要 netstandard 的 SDK 支持）。工具只读元数据，不运行这里的代码。
[assembly: System.Runtime.Versioning.TargetFramework(".NETStandard,Version=v2.0")]

public class TfmStdMarker
{
    public TfmStdMarker() { }
}
