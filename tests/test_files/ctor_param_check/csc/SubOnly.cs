// F 组用：放在子文件夹里的 DLL。工具只看输入文件夹第一层，不应检查它。
namespace CtorCheck.Sub
{
    internal class SubOnlyType
    {
        internal SubOnlyType(int x) { X = x; }
        public int X;
    }
}
