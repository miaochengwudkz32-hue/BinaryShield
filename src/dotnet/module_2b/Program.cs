// BinaryShield — Module 2B: 统一命令行入口 bs.exe（规格见 spec.md）
//
// 用法:
//   bs analyze <输入.dll|exe> [输出.json]
//   bs protect <输入.dll|exe> --out <输出目录> [--confuser <Confuser.CLI.exe>] [--obfuscar <GlobalTools.dll>] [--bin-dir <目录>] [--keep-work] [--vm <vm.json>]
//   bs vm-candidates <受保护.dll> --out <输出目录> [--bin-dir <目录>]
//   bs protect <输入目录> --out <输出目录> [--obfuscar <GlobalTools.dll>] [--bin-dir <目录>] [--exclude <glob>]... [--keep-work]
//
// 路由: 先用 1A 读取 targetFramework（单文件输入）。
//   .NETFramework,Version=v4.*  -> 1C（ConfuserEx2）原样调用
//   .NETCoreApp,Version=v8.*    -> 1A -> 2A -> Obfuscar 3 -> 复核（本模块编排）
//   其他                        -> 拒绝（65）
// 目录输入（spec 16）只走 .NET 8 路由：2A 目录模式决定纳入与跳过，2B 编排 Obfuscar 并复核。
// 退出码: 0 成功 | 2 ConfuserEx2 版本不符（1C 透传）| 3 复核有 FAIL
//         | 64 用法错误 / 输出目录非空或与输入重叠 / 缺少路由所需参数
//         | 65 非托管、框架不受支持，或输入是自包含发布（目录，或位于自包含目录中的单个 DLL），或 *.runtimeconfig.json 无法读取
//         | 66 文件缺失 | 70 内部步骤失败 | 73 无法写入
//         | 75 外部工具失败：ConfuserEx2 或 Obfuscar 非 0；任何子工具（1A、2A、1C、4A、Obfuscar）超时或无法启动（N-T6）；
//           复核的 1A 超时或无法启动；ConfuserEx2 步骤失败
//
// 兼容性: 用 .NET Framework 自带 csc（C# 5）编译，不用字符串插值、?. 等新语法。

using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

namespace BinaryShield.Module2B
{
    // 带退出码的错误：Main 捕获后打印消息并以该退出码结束。
    internal sealed class Fail : Exception
    {
        public readonly int Code;
        public Fail(int code, string message) : base(message) { Code = code; }
    }

    internal static class Program
    {
        private const string Usage =
            "用法:\n" +
            "  bs analyze <输入.dll|exe> [输出.json]\n" +
            "  bs protect <输入.dll|exe|目录> --out <输出目录> [--confuser <Confuser.CLI.exe>] [--obfuscar <GlobalTools.dll>] [--bin-dir <目录>] [--exclude <glob>]... [--keep-work] [--vm <vm.json>]\n" +
            "  bs vm-candidates <受保护.dll> --out <输出目录> [--bin-dir <目录>]";

        // 与 1C 的单步超时相同。BS_TOOL_TIMEOUT_MS 只供测试缩短超时（毫秒，spec 17.2）。
        private static readonly int ToolTimeoutMs = ReadToolTimeoutMs();
        private const int DrainTimeoutMs = 5000;            // 进程结束后等待异步输出的上限
        private const int TailChars = 4000;

        private const string NetFxPrefix = ".NETFramework,Version=v4.";
        private const string Net8Prefix = ".NETCoreApp,Version=v8.";

        // 保护流程需要的工具（与 1C、2A 同目录）。dnlib.dll 供 1A 与 1C 加载。
        private static readonly string[] RequiredTools =
        {
            "module_1a.exe", "module_1b.exe", "module_1c.exe", "module_2a.exe", "dnlib.dll"
        };

        // 4A 运行所需的文件（spec 18.2）。module_4a.exe 是 apphost，需要同目录的 dll、runtimeconfig、deps 和依赖。
        private static readonly string[] VmRequiredTools =
        {
            "module_4a.exe", "module_4a.dll", "module_4a.runtimeconfig.json", "module_4a.deps.json", "BsVm.Runtime.dll",
            "AsmResolver.dll", "AsmResolver.DotNet.dll", "AsmResolver.PE.dll", "AsmResolver.PE.File.dll"
        };

        private static readonly UTF8Encoding Utf8NoBom = new UTF8Encoding(false);

        private static int Main(string[] args)
        {
            try
            {
                return Run(args);
            }
            catch (Fail f)
            {
                Console.Error.WriteLine("错误: " + f.Message);
                return f.Code;
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("内部错误: " + ex.GetType().Name + ": " + ex.Message);
                return 70;
            }
        }

        private static int Run(string[] args)
        {
            if (args.Length == 0) throw new Fail(64, Usage);
            if (args[0] == "analyze") return Analyze(args);
            if (args[0] == "protect") return Protect(args);
            if (args[0] == "vm-candidates") return VmCandidates(args);
            throw new Fail(64, Usage);
        }

        // --- analyze：原样转发给 module_1a.exe ---

        private static int Analyze(string[] args)
        {
            if (args.Length < 2 || args.Length > 3) throw new Fail(64, Usage);
            if (args[1].StartsWith("--", StringComparison.Ordinal)) throw new Fail(64, Usage);
            if (args.Length == 3 && args[2].StartsWith("--", StringComparison.Ordinal)) throw new Fail(64, Usage);

            string binDir = ExeDir();
            CheckFiles(binDir, new string[] { "module_1a.exe", "dnlib.dll" });

            string arguments = Quote(Path.GetFullPath(args[1]));
            if (args.Length == 3) arguments += " " + Quote(Path.GetFullPath(args[2]));

            string output;
            long code = RunTool(Path.Combine(binDir, "module_1a.exe"), arguments, binDir, false, out output);
            if (code == ToolTimedOut) throw new Fail(75, "1A 超时。\n" + Tail(output));
            if (code == ToolStartFailed) throw new Fail(75, "1A 无法启动。\n" + Tail(output));
            if (code < 0) throw new Fail(70, output);   // 1A 自己返回负数（不应发生）
            return (int)code;
        }

        // --- protect ---

        private static int Protect(string[] args)
        {
            if (args.Length < 2 || args[1].StartsWith("--", StringComparison.Ordinal)) throw new Fail(64, Usage);
            string inputPath = Path.GetFullPath(args[1]);

            string outArg = null, confuserArg = null, obfArg = null, binArg = null, vmArg = null;
            bool keepWork = false;
            List<string> excludes = new List<string>();
            for (int i = 2; i < args.Length; i++)
            {
                string a = args[i];
                if (a == "--out") outArg = NextValue(args, ref i, a);
                else if (a == "--confuser") confuserArg = NextValue(args, ref i, a);
                else if (a == "--obfuscar") obfArg = NextValue(args, ref i, a);
                else if (a == "--bin-dir") binArg = NextValue(args, ref i, a);
                else if (a == "--vm") vmArg = NextValue(args, ref i, a);
                else if (a == "--exclude") excludes.Add(NextValue(args, ref i, a));
                else if (a == "--keep-work") keepWork = true;   // 决定 2：成功时保留 out\work（默认删除）
                else throw new Fail(64, "未知参数: " + a + "\n" + Usage);
            }
            if (outArg == null) throw new Fail(64, "缺少 --out\n" + Usage);

            if (Directory.Exists(inputPath))
            {
                if (confuserArg != null) throw new Fail(64, "目录输入只走 .NET 8 路由，不接受 --confuser。");
                if (vmArg != null) throw new Fail(64, "目录输入不支持 --vm（v1 只支持单文件输入）。");
                return ProtectDirectory(inputPath, outArg, binArg, obfArg, excludes, keepWork);
            }
            if (!File.Exists(inputPath)) throw new Fail(66, "找不到输入: " + inputPath);
            if (excludes.Count > 0) throw new Fail(64, "--exclude 只用于目录输入。");

            string vmPath = null;
            if (vmArg != null)
            {
                vmPath = Path.GetFullPath(vmArg);
                if (!File.Exists(vmPath)) throw new Fail(66, "找不到 vm.json: " + vmPath);
            }

            string outPath = Path.GetFullPath(outArg);
            string binDir = binArg != null ? Path.GetFullPath(binArg) : ExeDir();
            string inputDir = Path.GetDirectoryName(inputPath);

            if (PathsOverlap(outPath, inputDir)) throw new Fail(64, "输出目录与输入目录相同或互相包含，拒绝执行。");
            if (File.Exists(outPath) || (Directory.Exists(outPath) && Directory.GetFileSystemEntries(outPath).Length > 0))
                throw new Fail(64, "输出目录已存在且非空，拒绝覆盖: " + outPath);

            CheckFiles(binDir, RequiredTools);
            if (vmPath != null) CheckFiles(binDir, VmRequiredTools);   // 4A 的运行文件（18.2）

            // 自包含发布不受支持（N-S1）。单个 DLL 位于自包含目录中时同样拒绝（N-S2，2026-12-24）。
            string scMarkerSingle = FindSelfContainedMarker(inputDir);
            if (scMarkerSingle != null)
                throw new Fail(65, "输入所在目录是自包含发布（" + scMarkerSingle + " 含 includedFrameworks），不受支持。请改用框架依赖发布（dotnet publish，不加 --self-contained）后再保护。");

            // 路由分析只读输入，结果写到临时目录，不写 --out（1C 要求输出目录为空）。
            string tmp = Path.Combine(Path.GetTempPath(), "bs_" + Guid.NewGuid().ToString("N").Substring(0, 8));
            Directory.CreateDirectory(tmp);
            try
            {
                string routeJson = Path.Combine(tmp, "route.json");
                string output;
                long c1a = RunTool(Path.Combine(binDir, "module_1a.exe"),
                    Quote(inputPath) + " " + Quote(routeJson), tmp, true, out output);
                if (c1a == ToolTimedOut) throw new Fail(75, "1A 超时（分析输入）。\n" + Tail(output));
                if (c1a == ToolStartFailed) throw new Fail(75, "1A 无法启动（分析输入）。\n" + Tail(output));
                if (c1a != 0) throw new Fail(70, "1A 分析输入失败（退出码 " + c1a + "）:\n" + Tail(output));

                IDictionary root = ReadJsonDict(routeJson);
                IDictionary inObj = AsDict(Get(root, "input"));
                if (inObj == null) throw new Fail(70, "1A 清单缺少 input 对象");

                object managed = Get(inObj, "isManaged");
                if (!IsTrue(managed)) throw new Fail(65, "输入不是托管 .NET 程序，无法保护。");

                string tfm = GetString(inObj, "targetFramework");
                if (tfm == null) throw new Fail(65, "1A 清单缺少 targetFramework，无法判断框架。");

                bool netFx = tfm.StartsWith(NetFxPrefix, StringComparison.Ordinal);
                bool net8 = tfm.StartsWith(Net8Prefix, StringComparison.Ordinal);
                if (!netFx && !net8) throw new Fail(65, "目标框架不受支持: " + tfm + "（仅支持 .NET Framework 4.x 与 .NET 8）");

                if (netFx && vmPath != null) throw new Fail(65, "--vm 只用于 .NET 8 程序（4A 不处理 .NET Framework）。");
                WarnOtherManagedDlls(inputPath, binDir, tmp);   // D3：同目录的其它托管 DLL 不会被保护
                if (netFx) return RouteNetFx(inputPath, outPath, binDir, confuserArg, keepWork);
                return RouteNet8(inputPath, outPath, binDir, obfArg, keepWork, vmPath);
            }
            finally
            {
                try { Directory.Delete(tmp, true); } catch (Exception) { }
            }
        }

        // D3（spec 16.9）：单文件输入时，同目录的其它顶层 DLL 不会被保护。其中的托管程序数量写入 WARN。
        // 每个其它 DLL 运行一次 1A；结果只用于提示，不影响退出码。
        private static void WarnOtherManagedDlls(string inputPath, string binDir, string tmp)
        {
            string inputDir = Path.GetDirectoryName(inputPath);
            string targetName = Path.GetFileName(inputPath);
            List<string> managed = new List<string>();
            int n = 0;
            foreach (string f in Directory.GetFiles(inputDir, "*.dll"))
            {
                string name = Path.GetFileName(f);
                if (string.Equals(name, targetName, StringComparison.OrdinalIgnoreCase)) continue;
                n++;
                string json = Path.Combine(tmp, "other_" + n + ".json");
                string output;
                long c = RunTool(Path.Combine(binDir, "module_1a.exe"), Quote(f) + " " + Quote(json), tmp, true, out output);
                if (c == ToolTimedOut || c == ToolStartFailed)
                {
                    // 这一项没有检查出结果：只写 WARN，不影响保护结果与退出码（N-W1，2026-12-24）。
                    Console.Error.WriteLine("WARN: 无法检查 " + name + "（1A " + (c == ToolTimedOut ? "超时" : "无法启动") + "），不知道它是否为托管程序。");
                    continue;
                }
                IDictionary d = c == 0 ? TryReadJsonDict(json) : null;
                if (IsTrue(Get(AsDict(Get(d, "input")), "isManaged"))) managed.Add(name);
            }
            if (managed.Count > 0)
                Console.Error.WriteLine("WARN: 同一目录还有 " + managed.Count + " 个托管 DLL 不会被保护（本次只处理 " + targetName + "）: " + string.Join(", ", managed));
        }

        // --- .NET Framework 路由：原样调用 1C ---

        private static int RouteNetFx(string inputPath, string outPath, string binDir, string confuserArg, bool keepWork)
        {
            if (confuserArg == null) throw new Fail(64, ".NET Framework 路由需要 --confuser。");
            string confuser = Path.GetFullPath(confuserArg);
            if (!File.Exists(confuser)) throw new Fail(66, "找不到 ConfuserEx2 CLI: " + confuser);

            // 1C 直接输出到终端（进度可见），本模块只读取它的 report.json。
            string output;
            long c1c = RunTool(Path.Combine(binDir, "module_1c.exe"),
                "protect " + Quote(inputPath) + " --out " + Quote(outPath) + " --confuser " + Quote(confuser),
                binDir, false, out output);

            string rep1cPath = Path.Combine(outPath, "report.json");
            IDictionary rep1c = TryReadJsonDict(rep1cPath);
            int code = MapNetFxExit(c1c, rep1c);

            if (Directory.Exists(outPath))
            {
                Dictionary<string, object> steps = new Dictionary<string, object>(StringComparer.Ordinal);
                steps["module_1c"] = StepValue(c1c);
                List<object> checks = new List<object>();
                if (rep1c != null)
                {
                    List<object> cs = AsList(Get(rep1c, "checks"));
                    if (cs != null) checks = cs;
                }
                WriteReport(outPath, "netfx", steps, checks, code);
            }

            if (code == 0) { RemoveWork(outPath, keepWork); return 0; }   // 决定 2：成功后删除 out\work
            if (code == 3) throw new Fail(3, "复核有 FAIL，详见 " + Path.Combine(outPath, "bs-report.json"));
            if (c1c == ToolTimedOut)
            {
                RemoveProtected(Path.Combine(outPath, "protected"));   // 1C 没有完成：不留下未经验证的输出（N-T4 规则）
                throw new Fail(75, "1C 超时（超过 " + ToolTimeoutMs + " 毫秒），已结束进程树。");
            }
            if (c1c == ToolStartFailed)
            {
                RemoveProtected(Path.Combine(outPath, "protected"));
                throw new Fail(75, "1C 无法启动。\n" + Tail(output));
            }
            if (code == 75) throw new Fail(75, "ConfuserEx2 步骤失败，详见 " + rep1cPath);
            throw new Fail(code, "1C 返回退出码 " + c1c + "（上面是 1C 的输出）。");
        }

        // 1C 的退出码直接映射。1C 的 70 有两种来源：1A/1B 失败（仍是我们的问题，70），
        // 或 ConfuserEx2 步骤失败（外部工具，75）。只有 1A、1B 都成功、ConfuserEx2 非 0 时才映射为 75。
        // 超时与无法启动（ToolTimedOut、ToolStartFailed）映射为 75（N-T5、N-T6）；RouteNetFx 单独写出原因。
        private static int MapNetFxExit(long c, IDictionary rep1c)
        {
            if (c == ToolTimedOut || c == ToolStartFailed) return 75;
            if (c == 0 || c == 2 || c == 3 || c == 64 || c == 65 || c == 66 || c == 73) return (int)c;
            if (c == 70 && rep1c != null)
            {
                IDictionary steps = AsDict(Get(rep1c, "steps"));
                if (steps != null)
                {
                    IDictionary s1a = AsDict(Get(steps, "module_1a"));
                    IDictionary s1b = AsDict(Get(steps, "module_1b"));
                    IDictionary conf = AsDict(Get(steps, "confuser"));
                    if (ExitOf(s1a) == 0 && ExitOf(s1b) == 0 && conf != null && ExitOf(conf) != 0) return 75;
                }
            }
            return 70;
        }

        // --- .NET 8 路由：2B 编排 1A -> 2A -> Obfuscar -> 复核 ---

        private static int RouteNet8(string inputPath, string outPath, string binDir, string obfArg, bool keepWork, string vmPath)
        {
            if (obfArg == null) throw new Fail(64, ".NET 8 路由需要 --obfuscar。");
            string obf = Path.GetFullPath(obfArg);
            if (!File.Exists(obf)) throw new Fail(66, "找不到 Obfuscar: " + obf);

            Dictionary<string, object> steps = new Dictionary<string, object>(StringComparer.Ordinal);
            List<object> checks = new List<object>();
            int code;
            try
            {
                code = Net8Steps(inputPath, outPath, binDir, obf, vmPath, steps, checks);
            }
            catch (Fail f)
            {
                if (Directory.Exists(outPath)) WriteReport(outPath, "net8", steps, checks, f.Code);
                throw;
            }

            WriteReport(outPath, "net8", steps, checks, code);
            if (code == 3) throw new Fail(3, "复核有 FAIL，详见 " + Path.Combine(outPath, "bs-report.json"));
            RemoveWork(outPath, keepWork);   // 决定 2：成功后删除 out\work（--keep-work 时保留）
            return 0;
        }

        private static int Net8Steps(string inputPath, string outPath, string binDir, string obf, string vmPath,
            Dictionary<string, object> steps, List<object> checks)
        {
            string targetName = Path.GetFileName(inputPath);
            string inputDir = Path.GetDirectoryName(inputPath);
            string workDir = Path.Combine(outPath, "work");
            string inDir = Path.Combine(workDir, "in");
            string manifest = Path.Combine(workDir, "manifest.json");
            string cfg = Path.Combine(workDir, "obf.xml");
            string obfLog = Path.Combine(workDir, "obfuscar.log");
            string workProt = Path.Combine(workDir, "protected");
            string manifestProt = Path.Combine(workDir, "manifest-protected.json");
            string protDir = Path.Combine(outPath, "protected");
            string protTarget = Path.Combine(protDir, targetName);
            string sha0 = Sha256File(inputPath);
            string output;

            // 原输入不动：只在 work\in\ 的副本上运行 1A、2A、Obfuscar（N1）。
            try
            {
                Directory.CreateDirectory(inDir);   // 同时创建 outPath 与 work
                File.Copy(inputPath, Path.Combine(inDir, targetName), true);
                foreach (string f in Directory.GetFiles(inputDir))
                {
                    string name = Path.GetFileName(f);
                    if (string.Equals(name, targetName, StringComparison.OrdinalIgnoreCase)) continue;
                    if (IsRuntimeInput(name)) File.Copy(f, Path.Combine(inDir, name), true);
                }
            }
            catch (IOException ex) { throw new Fail(73, "无法准备工作副本: " + ex.Message); }
            catch (UnauthorizedAccessException ex) { throw new Fail(73, "无法准备工作副本: " + ex.Message); }

            long c1a = RunTool(Path.Combine(binDir, "module_1a.exe"),
                Quote(Path.Combine(inDir, targetName)) + " " + Quote(manifest), workDir, true, out output);
            steps["module_1a"] = StepValue(c1a);
            if (c1a == ToolTimedOut) throw new Fail(75, "1A 超时（分析工作副本）。\n" + Tail(output));
            if (c1a == ToolStartFailed) throw new Fail(75, "1A 无法启动（分析工作副本）。\n" + Tail(output));
            if (c1a != 0) throw new Fail(70, "1A 分析工作副本失败（退出码 " + c1a + "）:\n" + Tail(output));

            long c2a = RunTool(Path.Combine(binDir, "module_2a.exe"),
                Quote(manifest) + " " + Quote(cfg), workDir, true, out output);
            steps["module_2a"] = StepValue(c2a);
            if (c2a != 0)
            {
                if (c2a == ToolTimedOut) throw new Fail(75, "2A 超时。\n" + Tail(output));
                if (c2a == ToolStartFailed) throw new Fail(75, "2A 无法启动。\n" + Tail(output));
                // 2A 的输入类错误原样传出；其余视为内部步骤失败。
                if (c2a == 64 || c2a == 65 || c2a == 66 || c2a == 73) throw new Fail((int)c2a, "2A 失败:\n" + Tail(output));
                throw new Fail(70, "2A 失败（退出码 " + c2a + "）:\n" + Tail(output));
            }

            long cOb = RunTool("dotnet", Quote(obf) + " " + Quote(cfg), workDir, true, out output);
            steps["obfuscar"] = StepValue(cOb);
            WriteText(obfLog, output);
            if (cOb == ToolTimedOut) throw new Fail(75, "Obfuscar 超时，日志: " + obfLog);
            if (cOb == ToolStartFailed) throw new Fail(75, "Obfuscar 无法启动（运行 dotnet 失败），日志: " + obfLog);
            if (cOb != 0) throw new Fail(75, "Obfuscar 失败（退出码 " + cOb + "），日志: " + obfLog);
            if (!File.Exists(Path.Combine(workProt, targetName)))
                throw new Fail(75, "Obfuscar 返回 0，但没有生成 protected\\" + targetName);

            // 产物 + 依赖放入 out\protected（依赖规则同 1C；运行所需的 deps/runtimeconfig 也在内，N2）。
            try
            {
                Directory.CreateDirectory(protDir);
                // 只复制被保护的程序。Obfuscar 还会写 Mapping.txt（原名与新名的对照表）；它留在 work\ 中，不进入 out\protected。
                File.Copy(Path.Combine(workProt, targetName), protTarget, true);
                CopyDependencies(inputDir, protDir, targetName, true);   // 决定 3：不复制 *.pdb
            }
            catch (IOException ex) { throw new Fail(73, "无法写入输出: " + ex.Message); }
            catch (UnauthorizedAccessException ex) { throw new Fail(73, "无法写入输出: " + ex.Message); }

            // 4A 虚拟化（仅 --vm，18.4）：在 out\protected 上运行；之后才做 1A 复核和 n1–n6（4A 必须最后运行，D7）。
            if (vmPath != null)
            {
                int vmCode = RunVirtualization(protDir, protTarget, vmPath, binDir, outPath, workDir, steps, checks);
                if (vmCode != 0) return vmCode;   // 3：v1 或 v2 有 FAIL，输出已移走
            }

            // 复核（第 8 节 n1–n6）：再次用 1A 读取保护后的程序。
            long c1aProt = RunTool(Path.Combine(binDir, "module_1a.exe"),
                Quote(protTarget) + " " + Quote(manifestProt), workDir, true, out output);
            if (c1aProt == ToolTimedOut)
            {
                RemoveProtected(protDir);   // N-T4：复核没有完成，不留下未经复核的 out\protected（out\work 保留）
                throw new Fail(75, "复核时 1A 超时（保护后的程序）。\n" + Tail(output));
            }
            if (c1aProt == ToolStartFailed)
            {
                RemoveProtected(protDir);   // 复核的 1A 无法启动：处理同超时（N-T4 规则，N-T5、N-T6）
                throw new Fail(75, "复核时 1A 无法启动（保护后的程序）。\n" + Tail(output));
            }
            IDictionary inM = ReadJsonDict(manifest);
            IDictionary outM = c1aProt == 0 ? TryReadJsonDict(manifestProt) : null;

            IDictionary inInput = AsDict(Get(inM, "input"));
            string tfmIn = inInput == null ? null : GetString(inInput, "targetFramework");
            IDictionary outInput = outM == null ? null : AsDict(Get(outM, "input"));

            bool protExists = File.Exists(protTarget);
            bool outManaged = outInput != null && IsTrue(Get(outInput, "isManaged"));
            string sha1 = Sha256File(inputPath);
            string shaOut = protExists ? Sha256File(protTarget) : "";

            // n1：保护后的程序存在，且为托管程序
            bool n1 = protExists && outManaged;
            AddCheck(checks, "n1", n1 ? "PASS" : "FAIL",
                n1 ? "保护后的程序存在，且为托管程序"
                   : (protExists ? "保护后的程序无法作为托管程序分析" : "保护后的程序不存在"));

            // n2：Avalonia 相关类型（skip == true）的全名集合与输入一致
            List<IDictionary> inTypes = CollectTypes(inM);
            List<string> inSkip = SkipNames(inTypes, true);
            if (outM == null)
            {
                AddCheck(checks, "n2", "FAIL", "无法分析保护后的程序集");
            }
            else
            {
                List<string> outSkip = SkipNames(CollectTypes(outM), true);
                bool same = string.Join("\n", inSkip) == string.Join("\n", outSkip);
                AddCheck(checks, "n2", same ? "PASS" : "FAIL",
                    "Avalonia 相关类型：输入 " + inSkip.Count + " 个，输出 " + outSkip.Count + " 个" + (same ? "，名称一致" : "，名称不一致"));
            }

            // n3：至少一个非 Avalonia 类型被改名。只作信息，不判失败（N5）。
            List<string> inPlain = SkipNames(inTypes, false);
            if (outM == null)
            {
                AddCheck(checks, "n3", "WARN", "无法分析保护后的程序集");
            }
            else if (inPlain.Count == 0)
            {
                AddCheck(checks, "n3", "WARN", "输入中没有 Avalonia 以外的类型可检查");
            }
            else
            {
                HashSet<string> outAll = new HashSet<string>(AllNames(CollectTypes(outM)), StringComparer.Ordinal);
                int renamed = 0;
                foreach (string name in inPlain) if (!outAll.Contains(name)) renamed++;
                if (renamed > 0)
                    AddCheck(checks, "n3", "PASS", "改名 " + renamed + " / " + inPlain.Count + " 个非 Avalonia 类型");
                else
                    AddCheck(checks, "n3", "WARN", "没有类型被改名（KeepPublicApi=true 时公开类型保持名字）");
            }

            // n4：输入文件运行前后未改变
            bool n4 = sha0 == sha1;
            AddCheck(checks, "n4", n4 ? "PASS" : "FAIL", "输入 SHA256 运行前后" + (n4 ? "相同" : "不同"));

            // n5：保护后的程序与输入不同
            bool n5 = protExists && shaOut != sha0;
            AddCheck(checks, "n5", n5 ? "PASS" : "FAIL", n5 ? "保护后的程序与输入不同" : "保护后的程序与输入相同或不存在");

            // n6：目标框架未改变
            bool n6 = outInput != null && tfmIn != null && string.Equals(GetString(outInput, "targetFramework"), tfmIn, StringComparison.Ordinal);
            AddCheck(checks, "n6", n6 ? "PASS" : "FAIL", "目标框架 " + (n6 ? "保持不变" : "与输入不一致或无法读取"));

            int fails = 0;
            foreach (object c in checks)
            {
                if (GetString((IDictionary)c, "status") == "FAIL") fails++;
            }
            return fails > 0 ? 3 : 0;
        }

        // --- 目录输入（spec 16）：只走 .NET 8 路由。纳入与跳过由 2A 目录模式决定；2B 编排 Obfuscar 并复核 ---

        private static readonly string[] DirRequiredTools = { "module_1a.exe", "module_2a.exe", "dnlib.dll" };

        // 2A 目录模式标准输出中的标题行，例如 "纳入 (2):" 或 "跳过 (3):"。只用 ASCII 的括号与数字，不依赖中文编码。
        private static readonly Regex ListHeader = new Regex(@"^\S.*\((\d+)\):\s*$");

        // 2A 目录模式的结果：纳入的文件名，以及跳过的（文件名，原因）。
        private sealed class DirListing
        {
            public readonly List<string> Included = new List<string>();
            public readonly List<KeyValuePair<string, string>> Skipped = new List<KeyValuePair<string, string>>();
        }

        private static int ProtectDirectory(string inputDir, string outArg, string binArg, string obfArg, List<string> excludes, bool keepWork)
        {
            inputDir = inputDir.TrimEnd('\\');   // 末尾的 \ 作为命令行参数时会转义结尾的引号，所以去掉
            string outPath = Path.GetFullPath(outArg);
            string binDir = binArg != null ? Path.GetFullPath(binArg) : ExeDir();
            bool outExisted = Directory.Exists(outPath);

            if (PathsOverlap(outPath, inputDir)) throw new Fail(64, "输出目录与输入目录相同或互相包含，拒绝执行。");
            if (File.Exists(outPath) || (outExisted && Directory.GetFileSystemEntries(outPath).Length > 0))
                throw new Fail(64, "输出目录已存在且非空，拒绝覆盖: " + outPath);
            if (obfArg == null) throw new Fail(64, "目录输入需要 --obfuscar（目录输入只走 .NET 8 路由）。\n" + Usage);
            string obf = Path.GetFullPath(obfArg);
            if (!File.Exists(obf)) throw new Fail(66, "找不到 Obfuscar: " + obf);
            CheckFiles(binDir, DirRequiredTools);
            if (Directory.GetFiles(inputDir, "*.dll").Length == 0)
                throw new Fail(65, "输入目录顶层没有 *.dll: " + inputDir);
            // 自包含发布不受支持（spec 17.1，决定 N-S1）：在创建 --out 与运行 2A 之前拒绝。
            string scMarker = FindSelfContainedMarker(inputDir);
            if (scMarker != null)
                throw new Fail(65, "输入目录是自包含发布（" + scMarker + " 含 includedFrameworks），不受支持。请改用框架依赖发布（dotnet publish，不加 --self-contained）后再保护。");

            Dictionary<string, object> steps = new Dictionary<string, object>(StringComparer.Ordinal);
            List<object> checks = new List<object>();
            Dictionary<string, object> extra = new Dictionary<string, object>(StringComparer.Ordinal);
            extra["mode"] = "directory";

            int code;
            try
            {
                code = DirectorySteps(inputDir, outPath, binDir, obf, excludes, steps, checks, extra);
            }
            catch (Fail f)
            {
                // 只有本次运行创建了 --out，才写报告（同第 3 节）。
                if (!outExisted && Directory.Exists(outPath)) WriteReport(outPath, "net8", extra, steps, checks, f.Code);
                throw;
            }

            WriteReport(outPath, "net8", extra, steps, checks, code);
            if (code == 3) throw new Fail(3, "复核有 FAIL，详见 " + Path.Combine(outPath, "bs-report.json"));
            RemoveWork(outPath, keepWork);   // 决定 2：成功后删除 out\work（--keep-work 时保留）
            Console.WriteLine("完成: " + Path.Combine(outPath, "protected"));
            return 0;
        }

        // 自包含发布的 runtimeconfig.json 在 runtimeOptions 中含 includedFrameworks（框架依赖发布含 frameworks）。
        // 返回第一个含该键的文件名；没有则返回 null。无法读取或解析的 *.runtimeconfig.json 以 65 拒绝（N-S3，2026-12-24）：
        // 不能判断它是不是自包含发布，所以不继续。
        private static string FindSelfContainedMarker(string dir)
        {
            foreach (string f in Directory.GetFiles(dir, "*.runtimeconfig.json"))
            {
                IDictionary root = TryReadJsonDict(f);
                if (root == null) throw new Fail(65, "无法读取或解析 " + Path.GetFileName(f) + "（须为有效的 JSON 对象），无法判断输入是否为自包含发布，拒绝。");
                IDictionary opts = AsDict(Get(root, "runtimeOptions"));
                if (opts != null && opts.Contains("includedFrameworks")) return Path.GetFileName(f);
            }
            return null;
        }

        // 16.4 的第 2–11 步。返回 0 或 3（复核有 FAIL）；其它失败以 Fail 抛出。
        private static int DirectorySteps(string inputDir, string outPath, string binDir, string obf, List<string> excludes,
            Dictionary<string, object> steps, List<object> checks, Dictionary<string, object> extra)
        {
            string module1a = Path.Combine(binDir, "module_1a.exe");
            string module2a = Path.Combine(binDir, "module_2a.exe");
            string exArgs = ExcludeArgs(excludes);
            Dictionary<string, string> inSha0 = HashTree(inputDir);   // n4 的基准：运行前的输入

            // 第 2–3 步：只读路由（16.4、16.6）。不继续时不创建 --out。
            DirListing lst = RouteDirectory(inputDir, module2a, exArgs);

            List<object> skipped = new List<object>();
            List<string> unprotManaged = new List<string>();
            foreach (KeyValuePair<string, string> s in lst.Skipped)
            {
                Dictionary<string, object> item = new Dictionary<string, object>(StringComparer.Ordinal);
                item["file"] = s.Key;
                item["reason"] = s.Value;
                skipped.Add(item);
                if (s.Value.StartsWith("not .NET 8", StringComparison.Ordinal)) unprotManaged.Add(s.Key);
            }
            extra["included"] = lst.Included;
            extra["skipped"] = skipped;

            Console.WriteLine("纳入保护 (" + lst.Included.Count + "): " + string.Join(", ", lst.Included));
            foreach (KeyValuePair<string, string> s in lst.Skipped) Console.WriteLine("未纳入 " + s.Key + ": " + s.Value);
            if (unprotManaged.Count > 0)
                Console.Error.WriteLine("WARN: 以下托管 DLL 不是 .NET 8，未被保护，已原样复制: " + string.Join(", ", unprotManaged));

            // 第 5 步：工作副本（整个输入目录，含子目录）。原输入不动（N1）。
            string workDir = Path.Combine(outPath, "work");
            string inDir = Path.Combine(workDir, "in");
            string protWork = Path.Combine(workDir, "protected");
            string protDir = Path.Combine(outPath, "protected");
            string cfg = Path.Combine(workDir, "obf.xml");
            string manIn = Path.Combine(workDir, "manifests-in");
            string manOut = Path.Combine(workDir, "manifests-out");
            try
            {
                Directory.CreateDirectory(inDir);                  // 同时创建 outPath 与 work
                CopyDependencies(inputDir, inDir, null, false);   // 工作副本保留 *.pdb（与输入一致）
                Directory.CreateDirectory(manIn);
                Directory.CreateDirectory(manOut);
            }
            catch (IOException ex) { throw new Fail(73, "无法准备工作副本: " + ex.Message); }
            catch (UnauthorizedAccessException ex) { throw new Fail(73, "无法准备工作副本: " + ex.Message); }

            // 第 6 步：在副本上对纳入的 DLL 运行 1A（供 n2、n6 比较）。
            Dictionary<string, IDictionary> inMan = new Dictionary<string, IDictionary>(StringComparer.OrdinalIgnoreCase);
            foreach (string name in lst.Included)
            {
                string json = Path.Combine(manIn, name + ".json");
                string out6;
                long c6 = RunTool(module1a, Quote(Path.Combine(inDir, name)) + " " + Quote(json), workDir, true, out out6);
                if (c6 == ToolTimedOut) throw new Fail(75, "1A 超时（分析工作副本中的 " + name + "）。\n" + Tail(out6));
                if (c6 == ToolStartFailed) throw new Fail(75, "1A 无法启动（分析工作副本中的 " + name + "）。\n" + Tail(out6));
                if (c6 != 0) throw new Fail(70, "1A 分析工作副本中的 " + name + " 失败（退出码 " + c6 + "）:\n" + Tail(out6));
                inMan[name] = ReadJsonDict(json);
            }

            // 第 7 步：2A 在副本上生成 obf.xml（OutPath 为 work\protected）。纳入列表必须与第 2 步相同。
            string out7;
            long c7 = RunTool(module2a, Quote(inDir) + " " + Quote(cfg) + exArgs, workDir, true, out out7);
            steps["module_2a"] = StepValue(c7);
            if (c7 == ToolTimedOut) throw new Fail(75, "2A（工作副本）超时。\n" + Tail(out7));
            if (c7 == ToolStartFailed) throw new Fail(75, "2A（工作副本）无法启动。\n" + Tail(out7));
            if (c7 != 0) throw new Fail(70, "2A（工作副本）失败（退出码 " + c7 + "）:\n" + Tail(out7));
            if (!SameNames(lst.Included, ParseDirListing(out7).Included))
                throw new Fail(70, "第 2 步与第 7 步的纳入列表不一致，拒绝继续。");

            // 第 8 步：Obfuscar（外部工具；超时、非 0 或无法启动 → 75）。
            string obfLog = Path.Combine(workDir, "obfuscar.log");
            string out8;
            long c8 = RunTool("dotnet", Quote(obf) + " " + Quote(cfg), workDir, true, out out8);
            steps["obfuscar"] = StepValue(c8);
            WriteText(obfLog, out8);
            if (c8 == ToolTimedOut) throw new Fail(75, "Obfuscar 超时，日志: " + obfLog);
            if (c8 == ToolStartFailed) throw new Fail(75, "Obfuscar 无法启动（运行 dotnet 失败），日志: " + obfLog);
            if (c8 != 0) throw new Fail(75, "Obfuscar 失败（退出码 " + c8 + "），日志: " + obfLog);
            foreach (string name in lst.Included)
            {
                if (!File.Exists(Path.Combine(protWork, name)))
                    throw new Fail(75, "Obfuscar 返回 0，但没有生成 protected\\" + name);
            }

            // 第 9 步：保护后的 DLL 优先；其余文件按 CopyDependencies 规则复制（已存在的不覆盖）。
            try
            {
                Directory.CreateDirectory(protDir);
                // 只复制被保护的 DLL。Mapping.txt（Obfuscar 的对照表）留在 work\ 中，不进入 out\protected。
                foreach (string name in lst.Included)
                    File.Copy(Path.Combine(protWork, name), Path.Combine(protDir, name), true);
                CopyDependencies(inputDir, protDir, null, true);   // 决定 3：不复制 *.pdb
            }
            catch (IOException ex) { throw new Fail(73, "无法写入输出: " + ex.Message); }
            catch (UnauthorizedAccessException ex) { throw new Fail(73, "无法写入输出: " + ex.Message); }

            // 第 10 步：复核（16.5）。对 out\protected 中纳入的 DLL 运行 1A。
            Dictionary<string, IDictionary> outMan = new Dictionary<string, IDictionary>(StringComparer.OrdinalIgnoreCase);
            foreach (string name in lst.Included)
            {
                string json = Path.Combine(manOut, name + ".json");
                string out10;
                long c10 = RunTool(module1a, Quote(Path.Combine(protDir, name)) + " " + Quote(json), workDir, true, out out10);
                if (c10 == ToolTimedOut)
                {
                    RemoveProtected(protDir);   // N-T4：复核没有完成，不留下未经复核的 out\protected（out\work 保留）
                    throw new Fail(75, "复核时 1A 超时（" + name + "）。\n" + Tail(out10));
                }
                if (c10 == ToolStartFailed)
                {
                    RemoveProtected(protDir);   // 复核的 1A 无法启动：处理同超时（N-T4 规则，N-T5、N-T6）
                    throw new Fail(75, "复核时 1A 无法启动（" + name + "）。\n" + Tail(out10));
                }
                outMan[name] = c10 == 0 ? TryReadJsonDict(json) : null;
            }
            Dictionary<string, string> protSha = HashTree(protDir);
            Dictionary<string, string> inSha1 = HashTree(inputDir);
            HashSet<string> incSet = new HashSet<string>(lst.Included, StringComparer.OrdinalIgnoreCase);
            List<string> bad;

            // n1：纳入的 DLL 存在，且为托管程序
            bad = new List<string>();
            foreach (string name in lst.Included)
            {
                IDictionary o = outMan[name];
                bool ok = File.Exists(Path.Combine(protDir, name)) && o != null && IsTrue(Get(AsDict(Get(o, "input")), "isManaged"));
                if (!ok) bad.Add(name);
            }
            AddCheck(checks, "n1", bad.Count == 0 ? "PASS" : "FAIL",
                bad.Count == 0 ? "每个纳入的 DLL 在 out\\protected 中存在，且为托管程序" : "不存在或不是托管程序: " + string.Join(", ", bad));

            // n2：每个纳入的 DLL，skip == true 的类型名与输入一致
            bad = new List<string>();
            foreach (string name in lst.Included)
            {
                IDictionary o = outMan[name];
                if (o == null) { bad.Add(name); continue; }
                string a = string.Join("\n", SkipNames(CollectTypes(inMan[name]), true));
                string b = string.Join("\n", SkipNames(CollectTypes(o), true));
                if (a != b) bad.Add(name);
            }
            AddCheck(checks, "n2", bad.Count == 0 ? "PASS" : "FAIL",
                bad.Count == 0 ? "每个纳入的 DLL 的 Avalonia 相关类型名称与输入一致" : "名称不一致或无法分析: " + string.Join(", ", bad));

            // n3：每个纳入的 DLL 至少一个非 Avalonia 类型被改名。只作信息（同单文件的 N5）。
            int renamedTotal = 0, plainTotal = 0;
            List<string> noRename = new List<string>();
            foreach (string name in lst.Included)
            {
                List<string> plain = SkipNames(CollectTypes(inMan[name]), false);
                IDictionary o = outMan[name];
                if (plain.Count == 0 || o == null) { noRename.Add(name); continue; }
                HashSet<string> outAll = new HashSet<string>(AllNames(CollectTypes(o)), StringComparer.Ordinal);
                int renamed = 0;
                foreach (string t in plain) if (!outAll.Contains(t)) renamed++;
                renamedTotal += renamed;
                plainTotal += plain.Count;
                if (renamed == 0) noRename.Add(name);
            }
            if (noRename.Count == 0)
                AddCheck(checks, "n3", "PASS", "改名 " + renamedTotal + " / " + plainTotal + " 个非 Avalonia 类型（每个 DLL 至少一个）");
            else
                AddCheck(checks, "n3", "WARN", "没有改名的非 Avalonia 类型（只作信息）: " + string.Join(", ", noRename));

            // n4：输入目录中每个文件的 SHA256 运行前后相同
            bool n4 = SameMap(inSha0, inSha1);
            AddCheck(checks, "n4", n4 ? "PASS" : "FAIL", "输入目录中每个文件的 SHA256 运行前后" + (n4 ? "相同" : "不同"));

            // n5：纳入的 DLL 的保护后 SHA256 与输入不同
            bad = new List<string>();
            foreach (string name in lst.Included)
            {
                string pIn, pOut;
                bool differs = inSha0.TryGetValue(name, out pIn) && protSha.TryGetValue(name, out pOut) && pIn != pOut;
                if (!differs) bad.Add(name);
            }
            AddCheck(checks, "n5", bad.Count == 0 ? "PASS" : "FAIL",
                bad.Count == 0 ? "每个纳入的 DLL 的保护后 SHA256 与输入不同" : "与输入相同或不存在: " + string.Join(", ", bad));

            // n6：纳入的 DLL 的 targetFramework 未改变
            bad = new List<string>();
            foreach (string name in lst.Included)
            {
                IDictionary o = outMan[name];
                string tIn = GetString(AsDict(Get(inMan[name], "input")), "targetFramework");
                string tOut = o == null ? null : GetString(AsDict(Get(o, "input")), "targetFramework");
                if (tIn == null || tOut == null || tIn != tOut) bad.Add(name);
            }
            AddCheck(checks, "n6", bad.Count == 0 ? "PASS" : "FAIL",
                bad.Count == 0 ? "每个纳入的 DLL 的 targetFramework 保持不变" : "与输入不一致或无法读取: " + string.Join(", ", bad));

            // n7：未纳入的文件（原生库、其它框架、被排除的 DLL、配置、子目录）在 out\protected 中与输入逐字节相同。
            // *.pdb 不进入输出（决定 3），不参与比较。
            bad = new List<string>();
            foreach (KeyValuePair<string, string> kv in inSha1)
            {
                if (incSet.Contains(kv.Key)) continue;
                if (IsPdb(kv.Key)) continue;
                string pSha;
                if (!protSha.TryGetValue(kv.Key, out pSha)) bad.Add("缺少 " + kv.Key);
                else if (pSha != kv.Value) bad.Add("已改变 " + kv.Key);
            }
            AddCheck(checks, "n7", bad.Count == 0 ? "PASS" : "FAIL",
                bad.Count == 0 ? "未纳入的文件在 out\\protected 中与输入逐字节相同" : "不同: " + string.Join("; ", bad));

            // n8：out\protected 的文件清单与输入目录相同（纳入的 DLL 由保护版替换），不含 *.pdb；
            // out\protected 中不得有 *.pdb（决定 3）。
            int inNoPdb = 0;
            bool n8 = true;
            foreach (string k in inSha1.Keys)
            {
                if (IsPdb(k)) continue;
                inNoPdb++;
                if (!protSha.ContainsKey(k)) n8 = false;
            }
            foreach (string k in protSha.Keys)
            {
                if (IsPdb(k)) n8 = false;
            }
            if (protSha.Count != inNoPdb) n8 = false;
            AddCheck(checks, "n8", n8 ? "PASS" : "FAIL", n8 ? "out\\protected 的文件清单与输入相同（不含 .pdb）" : "文件清单与输入不同，或 out\\protected 含 .pdb");

            // n9：列出未保护的托管 DLL（非 .NET 8，原样复制）
            AddCheck(checks, "n9", unprotManaged.Count == 0 ? "PASS" : "WARN",
                unprotManaged.Count == 0 ? "没有未保护的托管 DLL" : "未保护的托管 DLL（非 .NET 8，原样复制）: " + string.Join(", ", unprotManaged));

            int fails = 0;
            foreach (object c in checks)
            {
                if (GetString((IDictionary)c, "status") == "FAIL") fails++;
            }
            return fails > 0 ? 3 : 0;
        }

        // 第 2 步（16.4）：只读路由。2A 的输出写到临时目录，不写 --out。
        private static DirListing RouteDirectory(string inputDir, string module2a, string exArgs)
        {
            string tmp = Path.Combine(Path.GetTempPath(), "bs_" + Guid.NewGuid().ToString("N").Substring(0, 8));
            Directory.CreateDirectory(tmp);
            try
            {
                string output;
                long c = RunTool(module2a, Quote(inputDir) + " " + Quote(Path.Combine(tmp, "obf.xml")) + exArgs, tmp, true, out output);
                if (c == ToolTimedOut) throw new Fail(75, "2A 超时（列出输入目录）。\n" + Tail(output));
                if (c == ToolStartFailed) throw new Fail(75, "2A 无法启动（列出输入目录）。\n" + Tail(output));
                if (c == 65) throw new Fail(65, "没有任何 .NET 8 DLL 可以保护（2A 退出码 65）:\n" + Tail(output));
                if (c == 64 || c == 66 || c == 73) throw new Fail((int)c, "2A 失败:\n" + Tail(output));
                if (c == 75)
                {
                    // 目录模式下 2A 的 75 表示"某个 DLL 的 1A 失败"（16.6，决定 D2），必须映射为 70。
                    throw new Fail(70, "有 DLL 的 1A 分析失败，整次运行失败，未写入输出（决定 D2）: "
                        + FailedNames(ParseDirListing(output)) + "\n" + Tail(output));
                }
                if (c != 0) throw new Fail(70, "2A 失败（退出码 " + c + "）:\n" + Tail(output));

                DirListing lst = ParseDirListing(output);
                if (lst.Included.Count == 0) throw new Fail(65, "没有任何 .NET 8 DLL 被纳入。");
                PrintWarningLines(output);
                return lst;
            }
            finally
            {
                try { Directory.Delete(tmp, true); } catch (Exception) { }
            }
        }

        // 解析 2A 目录模式的标准输出：第一个标题 "纳入 (N):" 后是 "  文件名"；第二个标题 "跳过 (M):" 后是 "  文件名: 原因"。
        // 标题计数或条目数与 N、M 不符，视为输出无效（70）。
        private static DirListing ParseDirListing(string output)
        {
            DirListing d = new DirListing();
            int headers = 0, wantIn = -1, wantSkip = -1;
            string section = null;
            foreach (string raw in output.Split('\n'))
            {
                string line = raw.TrimEnd('\r');
                Match m = ListHeader.Match(line);
                if (m.Success)
                {
                    headers++;
                    int n = int.Parse(m.Groups[1].Value);
                    if (headers == 1) { section = "in"; wantIn = n; }
                    else if (headers == 2) { section = "skip"; wantSkip = n; }
                    else section = null;
                    continue;
                }
                if (!line.StartsWith("  ", StringComparison.Ordinal)) { section = null; continue; }
                if (section == null) continue;
                string item = line.Substring(2);
                if (section == "in") { d.Included.Add(item); continue; }
                int colon = item.IndexOf(": ", StringComparison.Ordinal);
                if (colon < 0) throw new Fail(70, "无法解析 2A 的跳过列表: " + line);
                d.Skipped.Add(new KeyValuePair<string, string>(item.Substring(0, colon), item.Substring(colon + 2)));
            }
            if (headers != 2 || wantIn != d.Included.Count || wantSkip != d.Skipped.Count)
                throw new Fail(70, "无法解析 2A 的输出（纳入或跳过的数量与列表不一致）:\n" + Tail(output));
            return d;
        }

        private static string FailedNames(DirListing d)
        {
            List<string> names = new List<string>();
            foreach (KeyValuePair<string, string> s in d.Skipped)
            {
                if (s.Value.StartsWith("module_1a", StringComparison.Ordinal)) names.Add(s.Key);
            }
            return string.Join(", ", names);
        }

        // 2A 的 WARNING（写到 stderr）原样转给用户。
        private static void PrintWarningLines(string output)
        {
            foreach (string raw in output.Split('\n'))
            {
                string line = raw.TrimEnd('\r');
                if (line.StartsWith("WARNING", StringComparison.Ordinal)) Console.Error.WriteLine(line);
            }
        }

        private static string ExcludeArgs(List<string> excludes)
        {
            StringBuilder sb = new StringBuilder();
            foreach (string e in excludes) sb.Append(" --exclude ").Append(Quote(e));
            return sb.ToString();
        }

        // 目录中所有文件的 SHA256（键为相对路径，不区分大小写）。
        private static Dictionary<string, string> HashTree(string root)
        {
            Dictionary<string, string> map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            string full = Path.GetFullPath(root).TrimEnd('\\');
            HashTreeInto(full, full, map);
            return map;
        }

        private static void HashTreeInto(string root, string dir, Dictionary<string, string> map)
        {
            foreach (string f in Directory.GetFiles(dir))
                map[Path.GetFullPath(f).Substring(root.Length + 1)] = Sha256File(f);
            foreach (string d in Directory.GetDirectories(dir))
                HashTreeInto(root, d, map);
        }

        private static bool SameMap(Dictionary<string, string> a, Dictionary<string, string> b)
        {
            if (a.Count != b.Count) return false;
            foreach (KeyValuePair<string, string> kv in a)
            {
                string v;
                if (!b.TryGetValue(kv.Key, out v) || v != kv.Value) return false;
            }
            return true;
        }

        private static bool SameNames(List<string> a, List<string> b)
        {
            List<string> x = new List<string>(a);
            List<string> y = new List<string>(b);
            x.Sort(StringComparer.OrdinalIgnoreCase);
            y.Sort(StringComparer.OrdinalIgnoreCase);
            return string.Join("\n", x) == string.Join("\n", y);
        }

        // --- 4A 虚拟化（spec 18.4、18.6）：只在给出 --vm 时调用 ---

        // 18.4 的 10a–10d。返回 0：通过，虚拟化后的程序已写入 out\protected；返回 3：v1 或 v2 有 FAIL，输出已移走。
        // 4A 失败时抛出 Fail，输出同样已移走（18.3）。
        private static int RunVirtualization(string protDir, string protTarget, string vmPath, string binDir,
            string outPath, string workDir, Dictionary<string, object> steps, List<object> checks)
        {
            string targetName = Path.GetFileName(protTarget);
            string stem = Path.GetFileNameWithoutExtension(targetName);
            string vmDir = Path.Combine(workDir, "vm");
            string vmReport = Path.Combine(vmDir, "vm-report.json");
            string log4a = Path.Combine(workDir, "module_4a.log");
            string output;

            Directory.CreateDirectory(vmDir);   // 10a：空目录，由 bs 创建
            long c4a = RunTool(Path.Combine(binDir, "module_4a.exe"),
                Quote(protTarget) + " " + Quote(vmPath) + " " + Quote(vmDir), workDir, true, out output);
            steps["module_4a"] = StepValue(c4a);
            WriteText(log4a, output);
            if (c4a == ToolTimedOut)
            {
                MoveAsObfuscarOnly(protDir, workDir);
                throw new Fail(75, "4A 超时（虚拟化）。日志: " + log4a);
            }
            if (c4a == ToolStartFailed)
            {
                MoveAsObfuscarOnly(protDir, workDir);
                throw new Fail(75, "4A 无法启动（虚拟化）。日志: " + log4a + "\n" + Tail(output));
            }
            if (c4a != 0)
            {
                MoveAsObfuscarOnly(protDir, workDir);
                throw new Fail(MapVmExit((int)c4a), "4A 失败（退出码 " + c4a + "），日志: " + log4a + "\n" + Tail(output));
            }

            // v1：4A 退出码为 0，且报告中选中的方法全部为 rewritten。
            IDictionary rep = TryReadJsonDict(vmReport);
            IDictionary sum = rep == null ? null : AsDict(Get(rep, "summary"));
            int selected = sum == null ? -1 : IntOf(Get(sum, "selected"));
            int rewritten = sum == null ? -1 : IntOf(Get(sum, "rewritten"));
            bool v1 = selected > 0 && rewritten == selected;
            AddCheck(checks, "v1", v1 ? "PASS" : "FAIL", v1
                ? "4A 退出码 0，选中 " + selected + " 个方法全部改写"
                : "4A 报告不符合要求（选中 " + selected + "，改写 " + rewritten + "）");

            // v2：虚拟化后的程序仍是托管程序集，目标框架仍为 .NET 8。
            string manifestVm = Path.Combine(workDir, "manifest-vm.json");
            long c1aVm = RunTool(Path.Combine(binDir, "module_1a.exe"),
                Quote(Path.Combine(vmDir, targetName)) + " " + Quote(manifestVm), workDir, true, out output);
            if (c1aVm == ToolTimedOut)
            {
                MoveAsObfuscarOnly(protDir, workDir);
                throw new Fail(75, "复核时 1A 超时（虚拟化后的程序）。");
            }
            if (c1aVm == ToolStartFailed)
            {
                MoveAsObfuscarOnly(protDir, workDir);   // 复核的 1A 无法启动：处理同超时（N-T5、N-T6）
                throw new Fail(75, "复核时 1A 无法启动（虚拟化后的程序）。\n" + Tail(output));
            }
            IDictionary mVm = c1aVm == 0 ? TryReadJsonDict(manifestVm) : null;
            IDictionary inVm = mVm == null ? null : AsDict(Get(mVm, "input"));
            string tfmVm = inVm == null ? null : GetString(inVm, "targetFramework");
            bool v2 = inVm != null && IsTrue(Get(inVm, "isManaged"))
                && tfmVm != null && tfmVm.StartsWith(Net8Prefix, StringComparison.Ordinal);
            AddCheck(checks, "v2", v2 ? "PASS" : "FAIL", v2
                ? "虚拟化后的程序仍是托管程序集，目标框架 " + tfmVm
                : "虚拟化后的程序无法作为 .NET 8 托管程序分析");

            if (!v1 || !v2)
            {
                MoveAsObfuscarOnly(protDir, workDir);
                return 3;
            }

            // 10d：两项都通过后才写入交付目录。
            string vmProgram = Path.Combine(vmDir, targetName);
            string vmRuntime = Path.Combine(vmDir, "BsVm.Runtime.dll");
            if (!File.Exists(vmProgram) || !File.Exists(vmRuntime))
                throw new Fail(70, "4A 返回 0，但输出缺少被保护的程序或 BsVm.Runtime.dll。");
            try
            {
                File.Copy(vmProgram, protTarget, true);
                File.Copy(vmRuntime, Path.Combine(protDir, "BsVm.Runtime.dll"), true);
                string vmDeps = Path.Combine(vmDir, stem + ".deps.json");
                if (File.Exists(vmDeps)) File.Copy(vmDeps, Path.Combine(protDir, stem + ".deps.json"), true);
                File.Copy(vmReport, Path.Combine(outPath, "vm-report.json"), true);
            }
            catch (IOException ex) { throw new Fail(73, "无法写入输出: " + ex.Message); }
            catch (UnauthorizedAccessException ex) { throw new Fail(73, "无法写入输出: " + ex.Message); }
            return 0;
        }

        // 18.6：4A 退出码映射为 bs.exe 退出码。
        private static int MapVmExit(int c)
        {
            switch (c)
            {
                case 0: return 0;
                case 65: return 65;
                case 66: return 66;
                case 73: return 73;
                default: return 70;   // 64（bs 传错了参数）、70（4A 内部错误）。超时与无法启动在调用处处理（75）
            }
        }

        // 18.3：out\protected（Obfuscar 的输出）移到 out\work\obfuscar-only，交付目录里不留未虚拟化的程序。
        private static void MoveAsObfuscarOnly(string protDir, string workDir)
        {
            string dest = Path.Combine(workDir, "obfuscar-only");
            try
            {
                if (Directory.Exists(dest)) Directory.Delete(dest, true);
                if (Directory.Exists(protDir)) Directory.Move(protDir, dest);
            }
            catch (IOException ex) { throw new Fail(73, "无法移走 Obfuscar 的输出: " + ex.Message); }
            catch (UnauthorizedAccessException ex) { throw new Fail(73, "无法移走 Obfuscar 的输出: " + ex.Message); }
        }

        private static int IntOf(object o)
        {
            if (o is int) return (int)o;
            if (o is long) return (int)(long)o;
            return -1;
        }

        // --- vm-candidates（spec 18.8）：列出 4A 可以处理的 (类型, 方法)，写出 vm.json 格式的候选名单 ---

        private static int VmCandidates(string[] args)
        {
            if (args.Length < 2 || args[1].StartsWith("--", StringComparison.Ordinal)) throw new Fail(64, Usage);
            string inputPath = Path.GetFullPath(args[1]);
            string outArg = null, binArg = null;
            for (int i = 2; i < args.Length; i++)
            {
                string a = args[i];
                if (a == "--out") outArg = NextValue(args, ref i, a);
                else if (a == "--bin-dir") binArg = NextValue(args, ref i, a);
                else throw new Fail(64, "未知参数: " + a + "\n" + Usage);
            }
            if (outArg == null) throw new Fail(64, "缺少 --out\n" + Usage);
            if (Directory.Exists(inputPath)) throw new Fail(64, "vm-candidates 只接受一个 DLL，不接受目录。");
            if (!File.Exists(inputPath)) throw new Fail(66, "找不到输入: " + inputPath);

            string outPath = Path.GetFullPath(outArg);
            string binDir = binArg != null ? Path.GetFullPath(binArg) : ExeDir();
            if (File.Exists(outPath) || (Directory.Exists(outPath) && Directory.GetFileSystemEntries(outPath).Length > 0))
                throw new Fail(64, "输出目录已存在且非空，拒绝覆盖: " + outPath);
            CheckFiles(binDir, new string[] { "module_1a.exe", "dnlib.dll" });
            CheckFiles(binDir, VmRequiredTools);

            string tmp = Path.Combine(Path.GetTempPath(), "bs_" + Guid.NewGuid().ToString("N").Substring(0, 8));
            Directory.CreateDirectory(tmp);
            try
            {
                string output;
                string manifest = Path.Combine(tmp, "manifest.json");
                long c1a = RunTool(Path.Combine(binDir, "module_1a.exe"),
                    Quote(inputPath) + " " + Quote(manifest), tmp, true, out output);
                if (c1a == ToolTimedOut) throw new Fail(75, "1A 超时（分析输入）。\n" + Tail(output));
                if (c1a == ToolStartFailed) throw new Fail(75, "1A 无法启动（分析输入）。\n" + Tail(output));
                if (c1a != 0) throw new Fail(c1a == 65 || c1a == 66 ? (int)c1a : 70, "1A 分析输入失败（退出码 " + c1a + "）:\n" + Tail(output));

                IDictionary root = ReadJsonDict(manifest);
                IDictionary inObj = AsDict(Get(root, "input"));
                if (inObj == null) throw new Fail(70, "1A 清单缺少 input 对象");
                if (!IsTrue(Get(inObj, "isManaged"))) throw new Fail(65, "输入不是托管 .NET 程序。");
                string tfm = GetString(inObj, "targetFramework");
                if (tfm == null || !tfm.StartsWith(Net8Prefix, StringComparison.Ordinal))
                    throw new Fail(65, "vm-candidates 只支持 .NET 8 程序（目标框架: " + (tfm ?? "未知") + "）。");

                // 规则（18.8）：每个非 Avalonia、非编译器生成、非泛型类型的每个不以 '<' 开头的方法名。
                SortedDictionary<string, SortedSet<string>> byType = new SortedDictionary<string, SortedSet<string>>(StringComparer.Ordinal);
                foreach (IDictionary t in CollectTypes(root))
                {
                    if (IsTrue(Get(t, "skip"))) continue;
                    string full = GetString(t, "fullName");
                    if (full == null || full.IndexOfAny(new char[] { '<', '{', '`' }) >= 0) continue;
                    if (InAvaloniaNamespace(full)) continue;   // 1A 对嵌套类型记 skip=false，所以这里按最外层类型的命名空间再判断
                    // 嵌套类型统一写成 4A 的形式 Outer+Inner（4A 的报告也用这个形式；1A 用 Outer/Inner）。
                    string tname = full.Replace('/', '+');
                    List<object> ms = AsList(Get(t, "methods"));
                    if (ms == null) continue;
                    foreach (object mo in ms)
                    {
                        string mn = GetString(AsDict(mo), "name");
                        if (mn == null || mn.StartsWith("<", StringComparison.Ordinal)) continue;
                        SortedSet<string> set;
                        if (!byType.TryGetValue(tname, out set))
                        {
                            set = new SortedSet<string>(StringComparer.Ordinal);
                            byType[tname] = set;
                        }
                        set.Add(mn);
                    }
                }
                List<KeyValuePair<string, string>> rules = new List<KeyValuePair<string, string>>();
                foreach (KeyValuePair<string, SortedSet<string>> kv in byType)
                    foreach (string mn in kv.Value) rules.Add(new KeyValuePair<string, string>(kv.Key, mn));

                // 4A 资格检查（--report-only）。每条规则来自清单，所以每条都能匹配到方法。
                Dictionary<string, string> status = new Dictionary<string, string>(StringComparer.Ordinal);
                if (rules.Count > 0)
                {
                    string rulesPath = Path.Combine(tmp, "rules.json");
                    WriteText(rulesPath, VmJson(rules));
                    string repDir = Path.Combine(tmp, "rep");
                    Directory.CreateDirectory(repDir);
                    long c4a = RunTool(Path.Combine(binDir, "module_4a.exe"),
                        Quote(inputPath) + " " + Quote(rulesPath) + " " + Quote(repDir) + " --report-only", tmp, true, out output);
                    if (c4a == ToolTimedOut) throw new Fail(75, "4A 超时（资格检查）。\n" + Tail(output));
                    if (c4a == ToolStartFailed) throw new Fail(75, "4A 无法启动（资格检查）。\n" + Tail(output));
                    if (c4a != 0) throw new Fail(MapVmExit((int)c4a), "4A 资格检查失败（退出码 " + c4a + "）:\n" + Tail(output));
                    IDictionary rep = ReadJsonDict(Path.Combine(repDir, "vm-report.json"));
                    foreach (object ro in AsList(Get(rep, "methods")) ?? new List<object>())
                    {
                        IDictionary row = AsDict(ro);
                        string key = GetString(row, "type") + "\t" + GetString(row, "method");
                        string st = GetString(row, "status");
                        string value = st == "eligible" ? "eligible" : (GetString(row, "reason") ?? "UNKNOWN");
                        string cur;
                        // 同名方法（重载）只要有一个不合格，整个名字不列入。
                        if (!status.TryGetValue(key, out cur)) status[key] = value;
                        else if (cur == "eligible" && value != "eligible") status[key] = value;
                    }
                }

                List<KeyValuePair<string, string>> eligible = new List<KeyValuePair<string, string>>();
                SortedDictionary<string, int> reasons = new SortedDictionary<string, int>(StringComparer.Ordinal);
                int excluded = 0;
                foreach (KeyValuePair<string, string> rule in rules)
                {
                    string key = rule.Key + "\t" + rule.Value;
                    string st;
                    if (!status.TryGetValue(key, out st)) st = "NOREPORT";
                    if (st == "eligible") { eligible.Add(rule); continue; }
                    excluded++;
                    int n;
                    reasons.TryGetValue(st, out n);
                    reasons[st] = n + 1;
                }

                try
                {
                    Directory.CreateDirectory(outPath);
                    WriteText(Path.Combine(outPath, "vm-candidates.json"), VmJson(eligible));
                    if (rules.Count > 0)
                        File.Copy(Path.Combine(tmp, "rep", "vm-report.json"), Path.Combine(outPath, "vm-candidates-report.json"), true);
                }
                catch (IOException ex) { throw new Fail(73, "无法写入输出: " + ex.Message); }
                catch (UnauthorizedAccessException ex) { throw new Fail(73, "无法写入输出: " + ex.Message); }

                List<string> parts = new List<string>();
                foreach (KeyValuePair<string, int> kv in reasons) parts.Add(kv.Key + " " + kv.Value);
                Console.WriteLine("候选名单: " + Path.Combine(outPath, "vm-candidates.json"));
                Console.WriteLine("可用 " + eligible.Count + " 个方法；排除 " + excluded + " 个" + (parts.Count > 0 ? "（" + string.Join("，", parts) + "）" : "") + "。");
                if (eligible.Count == 0)
                    Console.Error.WriteLine("WARN: 没有可用的方法。用这个文件运行 --vm 会因白名单为空而退出 65。");
                return 0;
            }
            finally
            {
                try { Directory.Delete(tmp, true); } catch (Exception) { }
            }
        }

        // 类型名的命名空间：嵌套类型取最外层类型（1A 的写法 Outer/Inner）。与 1A 的 IsExcluded 规则相同。
        private static bool InAvaloniaNamespace(string fullName)
        {
            string outer = fullName;
            int slash = outer.IndexOf('/');
            if (slash >= 0) outer = outer.Substring(0, slash);
            int dot = outer.LastIndexOf('.');
            string ns = dot < 0 ? string.Empty : outer.Substring(0, dot);
            return ns == "Avalonia" || ns.StartsWith("Avalonia.", StringComparison.Ordinal)
                || ns == "CompiledAvaloniaXaml" || ns.StartsWith("CompiledAvaloniaXaml.", StringComparison.Ordinal);
        }

        // vm.json 文本，每条规则一行，便于用户编辑。格式与 4A 规格第 3 节一致。
        private static string VmJson(List<KeyValuePair<string, string>> rules)
        {
            StringBuilder sb = new StringBuilder();
            sb.Append("{\r\n  \"schemaVersion\": \"0.1\",\r\n  \"methods\": [");
            for (int i = 0; i < rules.Count; i++)
            {
                sb.Append(i == 0 ? "\r\n" : ",\r\n");
                sb.Append("    { \"type\": " + JsonStr(rules[i].Key) + ", \"method\": " + JsonStr(rules[i].Value) + " }");
            }
            sb.Append(rules.Count == 0 ? "]\r\n}\r\n" : "\r\n  ]\r\n}\r\n");
            return sb.ToString();
        }

        private static string JsonStr(string s)
        {
            return new JavaScriptSerializer().Serialize(s);
        }

        // --- 报告与检查项 ---

        private static void AddCheck(List<object> checks, string id, string status, string detail)
        {
            Dictionary<string, object> c = new Dictionary<string, object>(StringComparer.Ordinal);
            c["id"] = id;
            c["status"] = status;
            c["detail"] = detail;
            checks.Add(c);
        }

        // 报告中的步骤值：子进程的退出码；超时与无法启动写成文字，不与退出码混淆（N-T6）。
        private static object StepValue(long c)
        {
            if (c == ToolStartFailed) return "start-failed";
            if (c == ToolTimedOut) return "timed-out";
            return (int)c;
        }

        private static void WriteReport(string outPath, string route, Dictionary<string, object> steps, List<object> checks, int exitCode)
        {
            WriteReport(outPath, route, null, steps, checks, exitCode);
        }

        // extra（可为 null）：目录模式的 mode、included、skipped，写在 route 之后。
        private static void WriteReport(string outPath, string route, Dictionary<string, object> extra,
            Dictionary<string, object> steps, List<object> checks, int exitCode)
        {
            Dictionary<string, object> r = new Dictionary<string, object>(StringComparer.Ordinal);
            r["tool"] = "BinaryShield";
            r["module"] = "2b";
            r["schemaVersion"] = "0.1";
            r["route"] = route;
            if (extra != null)
            {
                foreach (KeyValuePair<string, object> kv in extra) r[kv.Key] = kv.Value;
            }
            r["steps"] = steps;
            r["checks"] = checks;
            r["exitCode"] = exitCode;

            JavaScriptSerializer js = new JavaScriptSerializer();
            js.MaxJsonLength = int.MaxValue;
            File.WriteAllText(Path.Combine(outPath, "bs-report.json"), js.Serialize(r), Utf8NoBom);
        }

        private static List<IDictionary> CollectTypes(IDictionary manifest)
        {
            List<IDictionary> list = new List<IDictionary>();
            List<object> asms = AsList(Get(manifest, "assemblies"));
            if (asms == null) return list;
            foreach (object a in asms)
            {
                IDictionary asm = AsDict(a);
                if (asm == null) continue;
                List<object> mods = AsList(Get(asm, "modules"));
                if (mods == null) continue;
                foreach (object m in mods)
                {
                    IDictionary mod = AsDict(m);
                    if (mod == null) continue;
                    List<object> types = AsList(Get(mod, "types"));
                    if (types == null) continue;
                    foreach (object t in types)
                    {
                        IDictionary td = AsDict(t);
                        if (td != null) list.Add(td);
                    }
                }
            }
            return list;
        }

        // 按 skip 值筛选类型全名，并排序（用于逐项比较）。
        private static List<string> SkipNames(List<IDictionary> types, bool wantSkip)
        {
            List<string> names = new List<string>();
            foreach (IDictionary t in types)
            {
                if (IsTrue(Get(t, "skip")) != wantSkip) continue;
                string n = GetString(t, "fullName");
                if (n != null) names.Add(n);
            }
            names.Sort(StringComparer.Ordinal);
            return names;
        }

        private static List<string> AllNames(List<IDictionary> types)
        {
            List<string> names = new List<string>();
            foreach (IDictionary t in types)
            {
                string n = GetString(t, "fullName");
                if (n != null) names.Add(n);
            }
            return names;
        }

        // --- 进程 ---

        // 默认 10 分钟。BS_TOOL_TIMEOUT_MS（毫秒）只供测试缩短超时；未设置或不是正整数时用默认值。
        private static int ReadToolTimeoutMs()
        {
            const int defaultMs = 10 * 60 * 1000;
            string raw = Environment.GetEnvironmentVariable("BS_TOOL_TIMEOUT_MS");
            if (string.IsNullOrEmpty(raw)) return defaultMs;
            int ms;
            if (int.TryParse(raw, out ms) && ms > 0) return ms;
            Console.Error.WriteLine("WARN: BS_TOOL_TIMEOUT_MS 不是正整数，使用默认的 10 分钟: " + raw);
            return defaultMs;
        }

        // RunTool 的返回值：子进程的退出码，或下面两个特殊值（N-T6，2026-12-24）。
        // 子进程自己返回 -1 或 -2 时，那是普通的退出码，不会与这两个值混淆。
        // 哨兵值不在 int 范围内（子进程退出码是 int；真实的 0x80000000、0x80000001 不会再与哨兵相等，N-SENT，2026-12-24）。
        private const long ToolStartFailed = long.MinValue;   // 无法启动：路径不存在、不是可执行文件、系统拒绝启动等
        private const long ToolTimedOut = long.MinValue + 1;  // 超过 ToolTimeoutMs；进程树已结束

        // 返回子进程退出码；超时返回 ToolTimedOut；无法启动返回 ToolStartFailed（原因写入 output）。
        // capture = true 时收集子进程输出（写日志用）；false 时输出直接显示在终端。
        private static long RunTool(string exe, string arguments, string workDir, bool capture, out string output)
        {
            output = "";
            StringBuilder log = new StringBuilder();
            ProcessStartInfo psi = new ProcessStartInfo(exe, arguments);
            psi.WorkingDirectory = workDir;
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardInput = true;   // 子进程不会因等待输入而挂住
            if (capture)
            {
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
            }

            using (Process p = new Process())
            {
                p.StartInfo = psi;
                if (capture)
                {
                    p.OutputDataReceived += delegate(object s, DataReceivedEventArgs e)
                    {
                        if (e.Data != null) lock (log) log.AppendLine(e.Data);
                    };
                    p.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e)
                    {
                        if (e.Data != null) lock (log) log.AppendLine(e.Data);
                    };
                }
                // 只有 Start 自己抛出的异常才表示"无法启动"；其它异常照常传出（Main 报为内部错误，70）。
                try
                {
                    p.Start();
                }
                catch (Exception ex)
                {
                    output = "无法启动 " + Path.GetFileName(exe) + ": " + ex.Message;
                    return ToolStartFailed;
                }
                try { p.StandardInput.Close(); } catch (Exception) { }   // 关不上时子进程最多等到超时
                if (capture)
                {
                    p.BeginOutputReadLine();
                    p.BeginErrorReadLine();
                }

                if (!p.WaitForExit(ToolTimeoutMs))
                {
                    KillTree(p);
                    DrainAsyncOutput(p);
                    lock (log) output = log.ToString();
                    output += "超时：" + Path.GetFileName(exe) + " 超过 " + ToolTimeoutMs + " 毫秒，已结束进程树。" + Environment.NewLine;
                    return ToolTimedOut;
                }

                if (capture) DrainAsyncOutput(p);
                lock (log) output = log.ToString();
                return p.ExitCode;
            }
        }

        // 异步输出的回调只有无参 WaitForExit() 才能保证全部处理完。放到后台线程并设上限，
        // 孙进程占住管道时不能无限等。
        private static void DrainAsyncOutput(Process p)
        {
            Thread t = new Thread(delegate()
            {
                try { p.WaitForExit(); }
                catch (Exception) { }
            });
            t.IsBackground = true;
            t.Start();
            t.Join(DrainTimeoutMs);
        }

        // 先用 taskkill 结束整棵进程树；失败时退回到只结束本进程。
        // taskkill 的输出用不到：异步读取并丢弃。不用 ReadToEnd，它在 taskkill 挂住时会一直等。
        // 等待有上限（DrainTimeoutMs）：超时后不再等，也不结束 taskkill（N-KT，2026-12-23）。
        private static void KillTree(Process p)
        {
            try
            {
                ProcessStartInfo k = new ProcessStartInfo("taskkill", "/T /F /PID " + p.Id);
                k.UseShellExecute = false;
                k.CreateNoWindow = true;
                k.RedirectStandardOutput = true;
                k.RedirectStandardError = true;
                using (Process tk = Process.Start(k))
                {
                    tk.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) { };
                    tk.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { };
                    tk.BeginOutputReadLine();
                    tk.BeginErrorReadLine();
                    tk.WaitForExit(DrainTimeoutMs);
                }
            }
            catch (Exception) { }

            try
            {
                if (!p.HasExited) p.Kill();
            }
            catch (Exception) { }
        }

        // --- 文件与路径 ---

        // 递归复制依赖目录（规则同 1C）。顶层跳过目标程序本身，已存在的文件不覆盖。
        // excludePdb：输出时为 true（决定 3，*.pdb 不进入输出）；工作副本 work\in 为 false，与输入保持一致。
        private static void CopyDependencies(string srcDir, string dstDir, string skipTopLevelName, bool excludePdb)
        {
            Directory.CreateDirectory(dstDir);
            foreach (string f in Directory.GetFiles(srcDir))
            {
                string name = Path.GetFileName(f);
                if (skipTopLevelName != null && string.Equals(name, skipTopLevelName, StringComparison.OrdinalIgnoreCase)) continue;
                if (excludePdb && IsPdb(name)) continue;
                string dst = Path.Combine(dstDir, name);
                if (!File.Exists(dst)) File.Copy(f, dst, true);
            }
            foreach (string d in Directory.GetDirectories(srcDir))
            {
                CopyDependencies(d, Path.Combine(dstDir, Path.GetFileName(d)), null, excludePdb);
            }
        }

        // 调试符号文件（决定 3：不进入输出）。
        private static bool IsPdb(string name)
        {
            return name.EndsWith(".pdb", StringComparison.OrdinalIgnoreCase);
        }

        // 决定 2：运行成功（退出码 0）后删除 out\work；--keep-work 时保留。
        // 失败与复核 FAIL 时不调用本函数，保留 work 以便诊断。
        // 调用前 out 已确认为空或不存在（Protect 检查），所以 out\work 只可能由本工具创建。
        private static void RemoveWork(string outPath, bool keepWork)
        {
            if (keepWork) return;
            string workDir = Path.Combine(outPath, "work");
            if (!Directory.Exists(workDir)) return;
            try { Directory.Delete(workDir, true); }
            catch (Exception ex) { Console.Error.WriteLine("WARN: 无法删除中间目录 " + workDir + "（" + ex.Message + "），请手动删除。"); }
        }

        // N-T4（2026-12-23）：复核超时（退出码 75）时删除 out\protected。复核没有完成，输出不应留在发布位置。
        // 没有数据丢失：Obfuscar 的输出仍在 out\work\protected\，输入副本在 out\work\in\；out\work 保留供排查。
        // 调用前 out 已确认为空或不存在（Protect 检查），所以 out\protected 只可能由本次运行创建。
        private static void RemoveProtected(string protDir)
        {
            if (!Directory.Exists(protDir)) return;
            try { Directory.Delete(protDir, true); }
            catch (Exception ex) { Console.Error.WriteLine("WARN: 无法删除 " + protDir + "（" + ex.Message + "），请手动删除。"); }
        }

        // 工作副本需要的运行时文件：*.dll、*.deps.json、*.runtimeconfig.json（N1）。
        private static bool IsRuntimeInput(string name)
        {
            return name.EndsWith(".dll", StringComparison.OrdinalIgnoreCase)
                || name.EndsWith(".deps.json", StringComparison.OrdinalIgnoreCase)
                || name.EndsWith(".runtimeconfig.json", StringComparison.OrdinalIgnoreCase);
        }

        private static void CheckFiles(string dir, string[] names)
        {
            if (!Directory.Exists(dir)) throw new Fail(66, "工具目录不存在: " + dir);
            List<string> missing = new List<string>();
            foreach (string n in names)
            {
                if (!File.Exists(Path.Combine(dir, n))) missing.Add(n);
            }
            if (missing.Count > 0) throw new Fail(66, "工具目录 " + dir + " 缺少: " + string.Join(", ", missing));
        }

        private static string ExeDir()
        {
            return Path.GetFullPath(AppDomain.CurrentDomain.BaseDirectory);
        }

        // 两个路径是否相同，或一个位于另一个之内（与 1C 的判断相同）。
        private static bool PathsOverlap(string a, string b)
        {
            string na = EnsureTrailingSeparator(Path.GetFullPath(a));
            string nb = EnsureTrailingSeparator(Path.GetFullPath(b));
            return na.StartsWith(nb, StringComparison.OrdinalIgnoreCase)
                || nb.StartsWith(na, StringComparison.OrdinalIgnoreCase);
        }

        private static string EnsureTrailingSeparator(string p)
        {
            return p.EndsWith("\\", StringComparison.Ordinal) ? p : p + "\\";
        }

        private static string Sha256File(string path)
        {
            using (FileStream fs = File.OpenRead(path))
            using (SHA256 sha = SHA256.Create())
            {
                return BitConverter.ToString(sha.ComputeHash(fs)).Replace("-", "");
            }
        }

        private static void WriteText(string path, string text)
        {
            try
            {
                File.WriteAllText(path, text, Utf8NoBom);
            }
            catch (IOException ex) { throw new Fail(73, "无法写入 " + path + ": " + ex.Message); }
            catch (UnauthorizedAccessException ex) { throw new Fail(73, "无法写入 " + path + ": " + ex.Message); }
        }

        private static string NextValue(string[] args, ref int i, string name)
        {
            if (i + 1 >= args.Length) throw new Fail(64, name + " 缺少值");
            i++;
            return args[i];
        }

        private static string Quote(string p)
        {
            return "\"" + p + "\"";
        }

        // 超长输出只保留末尾（错误通常在最后）。
        private static string Tail(string s)
        {
            if (s == null) return "";
            if (s.Length <= TailChars) return s;
            return s.Substring(s.Length - TailChars);
        }

        // --- JSON（System.Web.Extensions，与 1A、1B、1C、2A 相同）---

        private static IDictionary ReadJsonDict(string path)
        {
            IDictionary d = TryReadJsonDict(path);
            if (d == null) throw new Fail(70, "无法读取 JSON 清单: " + path);
            return d;
        }

        private static IDictionary TryReadJsonDict(string path)
        {
            if (!File.Exists(path)) return null;
            try
            {
                JavaScriptSerializer js = new JavaScriptSerializer();
                js.MaxJsonLength = int.MaxValue;
                return js.DeserializeObject(File.ReadAllText(path, Encoding.UTF8)) as IDictionary;
            }
            catch (Exception)
            {
                return null;
            }
        }

        // JavaScriptSerializer 返回的数组类型不是固定的 object[]，按"可枚举、非字符串、非字典"判断。
        private static List<object> AsList(object o)
        {
            if (o == null || o is string || o is IDictionary) return null;
            IEnumerable e = o as IEnumerable;
            if (e == null) return null;
            List<object> list = new List<object>();
            foreach (object x in e) list.Add(x);
            return list;
        }

        private static IDictionary AsDict(object o)
        {
            return o as IDictionary;
        }

        // 缺少键时返回 null（IDictionary 的索引器对缺失的键会抛异常）。
        private static object Get(IDictionary d, string key)
        {
            if (d == null) return null;
            return d.Contains(key) ? d[key] : null;
        }

        private static string GetString(IDictionary d, string key)
        {
            return Get(d, key) as string;
        }

        private static bool IsTrue(object o)
        {
            return o is bool && (bool)o;
        }

        private static int ExitOf(IDictionary d)
        {
            if (d == null) return 0;
            object e = Get(d, "exit");
            return e is int ? (int)e : 0;
        }
    }
}
