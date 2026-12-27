// platform_scan：只读检查 .NET 程序集里与平台有关的用法，供人工复核（不修改输入，不运行输入中的代码）。
// 三类：P1/P0 P/Invoke（看 DLL 名）；R1 注册表类型（Microsoft.Win32）；S1 含反斜杠的字符串字面量。
// 规格：src\dotnet\platform_scan\spec.md（修订 4，第 2–5 节与第 11 节）。依赖：dnlib 4.5.0（与 module_1a 相同，见 build.ps1）。
// 输入文件读入内存后用 dnlib 解析元数据；不加载、不执行输入程序集。
// 退出码：0 完成（有发现也是 0）；64 用法错误；65 不是可读的托管程序集，或文件夹里没有可检查的文件；66 无法读取；70 内部错误；73 无法写出报告。
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using dnlib.DotNet;
using dnlib.DotNet.Emit;

internal static class Program
{
    private const int ExitOk = 0;
    private const int ExitUsage = 64;
    private const int ExitBadInput = 65;
    private const int ExitUnreadable = 66;
    private const int ExitInternal = 70;
    private const int ExitWriteFailed = 73;

    // 测试开关（spec 第 5 节，基准 A-15）：环境变量为 "1" 时，检查阶段人为失败，退出码 70。正常使用不设置它。
    private const string TestFailVariable = "BS_PLATFORM_SCAN_TEST_FAIL";

    // 标题以 "platform_scan 报告（只读）" 开头（spec 第 11 节）
    private const string Title = "platform_scan 报告（只读）：没有修改输入，没有运行输入中的代码";
    private const string NoTarget = "（未标注）";
    private const string NoFindings = "  （无发现）";
    private const string NoFiles = "（文件夹顶层没有 .dll 或 .exe）";
    private const string TargetFrameworkAttribute = "System.Runtime.Versioning.TargetFrameworkAttribute";
    private const int MaxBasisLength = 160;
    private static readonly string NL = Environment.NewLine;

    // P1 的 Windows 专用库（spec 第 4 节，D2 已确认）。比较时去掉 .dll 后缀，忽略大小写。
    private static readonly HashSet<string> WindowsLibraries = new HashSet<string>(new[]
    {
        "kernel32", "user32", "advapi32", "gdi32", "gdi32full", "shell32", "ole32", "oleaut32", "ntdll", "comdlg32",
        "shlwapi", "winmm", "ws2_32", "crypt32", "secur32", "netapi32", "wininet", "winspool", "version", "setupapi",
        "psapi", "iphlpapi", "dwmapi", "uxtheme", "userenv", "bcrypt", "ncrypt", "msvcrt"
    }, StringComparer.OrdinalIgnoreCase);

    // R1 的注册表类型（spec 第 4 节）。全名精确匹配，不做前缀匹配。
    private static readonly HashSet<string> RegistryTypes = new HashSet<string>(new[]
    {
        "Microsoft.Win32.Registry", "Microsoft.Win32.RegistryKey", "Microsoft.Win32.RegistryHive",
        "Microsoft.Win32.RegistryValueKind", "Microsoft.Win32.RegistryView"
    }, StringComparer.Ordinal);

    // S1 中：盘符开头（C:\...），或 UNC（\\服务器\...）
    private static readonly Regex DrivePath = new Regex(@"^[A-Za-z]:\\");
    private static readonly Regex UncPath = new Regex(@"^\\\\[^\\]+\\");

    private static int Main(string[] args)
    {
        try
        {
            return Run(args);
        }
        catch (Exception e)
        {
            Err("内部错误（" + e.GetType().Name + "）");
            return ExitInternal;
        }
    }

    private static int Run(string[] args)
    {
        string input = null;
        string outArg = null;
        for (int i = 0; i < args.Length; i++)
        {
            string a = args[i];
            if (a == "--out")
            {
                if (i + 1 >= args.Length) return Usage("--out 后面要有报告文件名");
                outArg = args[++i];
            }
            else if (a.StartsWith("--", StringComparison.Ordinal))
            {
                return Usage("未知参数: " + a);
            }
            else if (input == null)
            {
                input = a;
            }
            else
            {
                return Usage("只能指定一个输入路径");
            }
        }
        if (input == null) return Usage("缺少输入路径（一个 .dll 或 .exe，或一个文件夹）");

        bool isFolder = Directory.Exists(input);
        if (!isFolder && !File.Exists(input))
        {
            Err("输入路径不存在: " + input);
            return ExitUnreadable;
        }

        string outFull = null;
        if (outArg != null)
        {
            int check = CheckOutPath(outArg, input, isFolder, out outFull);
            if (check != ExitOk) return check;
        }

        var report = new StringBuilder();
        report.Append(Title).Append(NL).Append(NL);
        int exitCode = ExitOk;   // 文件夹里一个文件都没检查时改为 ExitBadInput（spec 第 2、5 节）

        if (!isFolder)
        {
            int single = ScanFile(input, false, report);
            if (single != ExitOk) return single;
        }
        else
        {
            string[] all;
            try
            {
                all = Directory.GetFiles(input, "*", SearchOption.TopDirectoryOnly);
            }
            catch (Exception e)
            {
                Err("无法读取文件夹（" + e.GetType().Name + "）");
                return ExitUnreadable;
            }
            // 只看文件夹顶层的 .dll 和 .exe（spec 第 2 节）；按文件名排序，保证报告顺序固定
            string[] files = all
                .Where(f => IsCandidate(f))
                .OrderBy(f => Path.GetFileName(f), StringComparer.Ordinal)
                .ToArray();
            if (files.Length == 0)
            {
                report.Append(NoFiles).Append(NL).Append(NL);
            }
            int analyzed = 0;
            foreach (string f in files)
            {
                int result = ScanFile(f, true, report);
                if (result == ExitInternal) return ExitInternal;
                if (result == ExitOk) analyzed++;
            }
            // 一个文件都没检查（顶层没有 .dll 或 .exe，或全部跳过）：报告照常写出，退出码 65（spec 第 2、5 节）
            if (analyzed == 0)
            {
                Err(files.Length == 0 ? "文件夹顶层没有 .dll 或 .exe 文件" : "没有可检查的托管 .NET 程序集（全部已跳过）");
                exitCode = ExitBadInput;
            }
        }

        string text = report.ToString();
        if (outFull == null)
        {
            // 标准输出写不出去（例如管道已关闭）→ 73
            try
            {
                WriteStdout(text);
            }
            catch (Exception)
            {
                Err("无法写出报告");
                return ExitWriteFailed;
            }
            return exitCode;
        }
        try
        {
            File.WriteAllText(outFull, text, new UTF8Encoding(false));
        }
        catch (Exception e)
        {
            Err("无法写出报告文件（" + e.GetType().Name + "）");
            return ExitWriteFailed;
        }
        return exitCode;
    }

    // 检查 --out。返回 ExitOk 表示可以写；否则返回要用的退出码（64 或 73）。
    private static int CheckOutPath(string outArg, string input, bool inputIsFolder, out string outFull)
    {
        outFull = null;
        try
        {
            outFull = Path.GetFullPath(outArg);
        }
        catch (Exception)
        {
            return Usage("--out 路径无效");
        }
        if (Directory.Exists(outFull)) return Usage("--out 不能是已存在的文件夹");
        string inputFolder = inputIsFolder ? Path.GetFullPath(input) : Path.GetDirectoryName(Path.GetFullPath(input));
        if (IsInside(outFull, inputFolder)) return Usage("报告文件不能位于输入文件夹之内");
        string parent = Path.GetDirectoryName(outFull);
        if (string.IsNullOrEmpty(parent) || !Directory.Exists(parent))
        {
            Err("--out 的上级文件夹不存在（工具不会自动创建文件夹）");
            return ExitWriteFailed;
        }
        return ExitOk;
    }

    private static bool IsInside(string path, string folder)
    {
        return path.StartsWith(folder.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase);
    }

    private static bool IsCandidate(string path)
    {
        string ext = Path.GetExtension(path);
        return string.Equals(ext, ".dll", StringComparison.OrdinalIgnoreCase)
            || string.Equals(ext, ".exe", StringComparison.OrdinalIgnoreCase);
    }

    // 检查一个文件，结果写入报告。返回 0（已写入）、65/66（跳过）、70（内部错误）。
    // 单个文件时，65/66 直接作为退出码；文件夹时，65/66 写一行 WARN 并继续（spec 第 2、5 节）。
    private static int ScanFile(string path, bool folderMode, StringBuilder report)
    {
        string name = Path.GetFileName(path);
        byte[] bytes;
        try
        {
            bytes = File.ReadAllBytes(path);
        }
        catch (Exception e)
        {
            return Skip(name, ExitUnreadable, "无法读取（" + e.GetType().Name + "）", folderMode, report);
        }

        string sha = Sha256Hex(bytes);
        ModuleDefMD mod = null;
        try
        {
            mod = ModuleDefMD.Load(bytes);
            if (mod.Assembly == null) throw new BadImageFormatException("没有程序集清单");
        }
        catch (Exception e)
        {
            if (mod != null) mod.Dispose();
            return Skip(name, ExitBadInput, "不是可读的托管程序集（" + e.GetType().Name + "）", folderMode, report);
        }

        string block;
        try
        {
            using (mod)
            {
                block = Render(name, sha, Scan(mod));
            }
            // 检查期间输入被改动时，结果作废（与 ctor_param_check 相同）
            if (Sha256Hex(File.ReadAllBytes(path)) != sha)
            {
                Err("检查期间输入文件被改动，结果作废: " + name);
                return ExitInternal;
            }
        }
        catch (Exception e)
        {
            Err("内部错误（" + e.GetType().Name + "）");
            return ExitInternal;
        }
        report.Append(block);
        return ExitOk;
    }

    // 跳过的文件（spec 第 2 节，第 11 节）：单个文件只设退出码；文件夹时报告里写一个段，段里一行 WARN，标准错误另输出一行
    private static int Skip(string name, int code, string reason, bool folderMode, StringBuilder report)
    {
        Err((folderMode ? "WARN " : "") + name + ": " + reason);
        if (folderMode)
        {
            report.Append("== " + name + " ==" + NL);
            report.Append("WARN: " + reason + "，已跳过" + NL + NL);
        }
        return code;
    }

    // 扫描阶段：只用 dnlib 的元数据对象。发现按严重度排序（高、中、低、信息），同一严重度保持发现的先后。
    private static ModuleScan Scan(ModuleDefMD mod)
    {
        if (Environment.GetEnvironmentVariable(TestFailVariable) == "1") throw new InvalidOperationException("测试开关（" + TestFailVariable + "）");
        var scan = new ModuleScan();
        scan.TargetFramework = TargetFrameworkOf(mod.Assembly);
        var found = new List<Finding>();
        foreach (TypeDef t in mod.GetTypes())
        {
            string typeName = Str(t.FullName);
            foreach (MethodDef m in t.Methods)
            {
                string location = typeName + "." + Str(m.Name);
                CheckPInvoke(m, location, found);
                string registry = FindRegistryUse(m);
                if (registry != null) found.Add(new Finding(0, "高", "R1", location, Clip(registry)));
                CheckStringLiterals(m, location, found);
            }
        }
        scan.Findings.AddRange(found.OrderBy(x => x.Rank));
        foreach (Finding f in scan.Findings)
        {
            if (f.Rule == "P1") scan.P1++;
            else if (f.Rule == "P0") scan.P0++;
            else if (f.Rule == "R1") scan.R1++;
            else if (f.Severity == "中") scan.Mid++;
            else if (f.Severity == "低") scan.Low++;
        }
        return scan;
    }

    // P1 / P0：带 P/Invoke 信息（ImplMap）的方法。每个方法一条。依据写 DLL 名；入口名不同时加上入口名。
    private static void CheckPInvoke(MethodDef m, string location, List<Finding> found)
    {
        ImplMap map = m.ImplMap;
        if (map == null) return;
        string dll = map.Module == null ? "" : Str(map.Module.Name);
        string entry = Str(map.Name);
        string basis = dll;
        if (entry.Length > 0 && entry != Str(m.Name)) basis = dll + "，入口 " + entry;
        basis = Clip(basis);
        if (WindowsLibraries.Contains(StripDllSuffix(dll))) found.Add(new Finding(0, "高", "P1", location, basis));
        else found.Add(new Finding(3, "信息", "P0", location, basis));
    }

    // S1：方法体里的字符串字面量（ldstr），每个字面量一条。只看含 \ 的字符串；盘符或 UNC 开头为中，其它为低。
    // 运行时拼接出的路径不查（只看字面量，spec 第 4 节）。
    private static void CheckStringLiterals(MethodDef m, string location, List<Finding> found)
    {
        if (!m.HasBody) return;
        foreach (Instruction ins in m.Body.Instructions)
        {
            if (ins.OpCode.Code != Code.Ldstr || ins.Operand == null) continue;
            string text = ins.Operand.ToString();   // ldstr 的操作数是字符串；ToString 得到原文，不论 dnlib 用的是 string 还是 UTF8String
            if (text.IndexOf('\\') < 0) continue;
            string basis = "\"" + Clip(OneLine(text)) + "\"";
            if (DrivePath.IsMatch(text) || UncPath.IsMatch(text)) found.Add(new Finding(1, "中", "S1", location, basis));
            else found.Add(new Finding(2, "低", "S1", location, basis));
        }
    }

    // R1：方法自己的签名，或方法体的操作数，引用了注册表类型。每个方法最多一条。返回依据文字；没有引用时返回 null。
    private static string FindRegistryUse(MethodDef m)
    {
        string inSig = RegistryInMethodSig(m.MethodSig);
        if (inSig != null) return "签名含 " + inSig;
        if (!m.HasBody) return null;
        foreach (Instruction ins in m.Body.Instructions)
        {
            string hit = RegistryInOperand(ins.Operand);
            if (hit != null) return hit;
        }
        return null;
    }

    // 操作数：类型引用（ldtoken、castclass 等）、成员引用（call、ldfld 等）、本程序集的方法或字段
    private static string RegistryInOperand(object op)
    {
        if (op == null) return null;
        ITypeDefOrRef type = op as ITypeDefOrRef;
        if (type != null) return RegistryNameOf(type);
        MemberRef memberRef = op as MemberRef;
        if (memberRef != null && memberRef.FieldSig != null) return RegistryInField(op, memberRef.FieldSig);
        FieldDef fieldDef = op as FieldDef;
        if (fieldDef != null) return RegistryInField(op, fieldDef.FieldSig);
        IMethod method = op as IMethod;   // MethodDef、MemberRef（方法）、MethodSpec
        if (method != null) return RegistryInMethod(op, method.MethodSig);
        return null;
    }

    // 成员的声明类型是注册表类型时，依据写 "类型全名::成员名"；否则看成员的签名
    private static string RegistryInField(object op, FieldSig sig)
    {
        string owner = RegistryOwnerOf(op);
        if (owner != null) return owner;
        string inType = sig == null ? null : RegistryInSig(sig.Type);
        return inType == null ? null : "成员签名含 " + inType;
    }

    private static string RegistryInMethod(object op, MethodSig sig)
    {
        string owner = RegistryOwnerOf(op);
        if (owner != null) return owner;
        string inSig = RegistryInMethodSig(sig);
        if (inSig != null) return "成员签名含 " + inSig;
        MethodSpec spec = op as MethodSpec;
        if (spec != null && spec.GenericInstMethodSig != null)
        {
            foreach (TypeSig arg in spec.GenericInstMethodSig.GenericArguments)
            {
                string hit = RegistryInSig(arg);
                if (hit != null) return "成员泛型参数含 " + hit;
            }
        }
        return null;
    }

    // 成员引用的声明类型是注册表类型时，返回 "类型全名::成员名"；否则返回 null
    private static string RegistryOwnerOf(object op)
    {
        MemberRef memberRef = op as MemberRef;
        if (memberRef != null)
        {
            string owner = RegistryNameOf(memberRef.DeclaringType);
            return owner == null ? null : owner + "::" + Str(memberRef.Name);
        }
        MethodSpec spec = op as MethodSpec;
        if (spec != null)
        {
            string owner2 = RegistryNameOf(spec.DeclaringType);
            return owner2 == null ? null : owner2 + "::" + Str(spec.Name);
        }
        return null;
    }

    // 类型引用：返回注册表类型的全名；不是注册表类型时返回 null。泛型实例（TypeSpec）看它的类型参数。
    private static string RegistryNameOf(ITypeDefOrRef type)
    {
        if (type == null) return null;
        TypeSpec spec = type as TypeSpec;
        if (spec != null) return RegistryInSig(spec.TypeSig);
        string full = Str(type.FullName);
        return RegistryTypes.Contains(full) ? full : null;
    }

    private static string RegistryInMethodSig(MethodSig sig)
    {
        if (sig == null) return null;
        string hit = RegistryInSig(sig.RetType);
        if (hit != null) return hit;
        foreach (TypeSig p in sig.Params)
        {
            hit = RegistryInSig(p);
            if (hit != null) return hit;
        }
        return null;
    }

    // 类型签名里找注册表类型：泛型实例的类型和参数；数组、引用、指针等的元素用 Next 继续往下看
    private static string RegistryInSig(TypeSig sig)
    {
        for (TypeSig cur = sig; cur != null; cur = cur.Next)
        {
            GenericInstSig generic = cur as GenericInstSig;
            if (generic != null)
            {
                string hit = RegistryInSig(generic.GenericType);
                if (hit != null) return hit;
                foreach (TypeSig arg in generic.GenericArguments)
                {
                    hit = RegistryInSig(arg);
                    if (hit != null) return hit;
                }
                return null;
            }
            ClassOrValueTypeSig named = cur as ClassOrValueTypeSig;
            if (named != null && named.TypeDefOrRef != null)
            {
                string full = Str(named.TypeDefOrRef.FullName);
                if (RegistryTypes.Contains(full)) return full;
            }
        }
        return null;
    }

    // 目标框架：TargetFrameworkAttribute 的第一个参数；没有时返回 null（报告里写 NoTarget）
    private static string TargetFrameworkOf(AssemblyDef asm)
    {
        foreach (CustomAttribute ca in asm.CustomAttributes)
        {
            if (ca.TypeFullName == TargetFrameworkAttribute && ca.ConstructorArguments.Count > 0)
            {
                object v = ca.ConstructorArguments[0].Value;
                return v == null ? null : v.ToString();
            }
        }
        return null;
    }

    // 每个程序集一节（spec 第 3 节）：段头、SHA256、目标框架、各条发现、汇总行
    private static string Render(string fileName, string sha, ModuleScan scan)
    {
        var sb = new StringBuilder();
        sb.Append("== " + fileName + " ==" + NL);
        sb.Append("SHA256: " + sha + NL);
        sb.Append("目标框架: " + (scan.TargetFramework ?? NoTarget) + NL);
        if (scan.Findings.Count == 0) sb.Append(NoFindings + NL);
        foreach (Finding f in scan.Findings)
        {
            sb.Append("[" + f.Severity + "] " + f.Rule + " " + f.Location + " " + f.Basis + NL);
        }
        sb.Append("汇总: P1 " + scan.P1 + "、P0 " + scan.P0 + "、R1 " + scan.R1 + "、S1 中 " + scan.Mid + " / 低 " + scan.Low + NL);
        sb.Append(NL);
        return sb.ToString();
    }

    private static string StripDllSuffix(string name)
    {
        if (name.EndsWith(".dll", StringComparison.OrdinalIgnoreCase)) return name.Substring(0, name.Length - 4);
        return name;
    }

    private static string OneLine(string s)
    {
        return s.Replace('\r', ' ').Replace('\n', ' ');
    }

    private static string Clip(string s)
    {
        if (s.Length <= MaxBasisLength) return s;
        return s.Substring(0, MaxBasisLength) + "...";
    }

    private static string Sha256Hex(byte[] data)
    {
        using (SHA256 sha = SHA256.Create())
        {
            return BitConverter.ToString(sha.ComputeHash(data)).Replace("-", "");
        }
    }

    private static string Str(object value)
    {
        return value == null ? "" : value.ToString();
    }

    private static int Usage(string message)
    {
        Err(message);
        Err("用法: platform_scan <程序集（.dll 或 .exe）或文件夹> [--out <报告文件>]");
        return ExitUsage;
    }

    // 错误输出写不出去（例如已被关闭）时什么也不做；退出码仍由调用方决定
    private static void Err(string message)
    {
        try
        {
            using (Stream s = Console.OpenStandardError())
            {
                WriteAll(s, message + NL);
            }
        }
        catch (Exception)
        {
        }
    }

    private static void WriteAll(Stream s, string text)
    {
        byte[] bytes = new UTF8Encoding(false).GetBytes(text);
        s.Write(bytes, 0, bytes.Length);
        s.Flush();
    }

    // 标准输出：直接调用 WriteFile，写失败时抛出异常，调用方返回退出码 73（spec 第 5 节）。
    // Console.OpenStandardOutput() 会忽略管道已关闭时的写入错误（2026-12-27 实测：读端关闭后仍退出码 0，报告丢失），所以这里不用它。
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GetStdHandle(int nStdHandle);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool WriteFile(IntPtr hFile, byte[] lpBuffer, uint nNumberOfBytesToWrite, out uint lpNumberOfBytesWritten, IntPtr lpOverlapped);

    private static void WriteStdout(string text)
    {
        const int StdOutputHandle = -11;
        IntPtr handle = GetStdHandle(StdOutputHandle);
        if (handle == IntPtr.Zero || handle == new IntPtr(-1)) throw new IOException("没有标准输出");
        byte[] bytes = new UTF8Encoding(false).GetBytes(text);
        int done = 0;
        while (done < bytes.Length)
        {
            int n = Math.Min(65536, bytes.Length - done);
            byte[] part = new byte[n];
            Buffer.BlockCopy(bytes, done, part, 0, n);
            uint written;
            bool ok = WriteFile(handle, part, (uint)n, out written, IntPtr.Zero);
            if (!ok || written == 0)
            {
                int error = Marshal.GetLastWin32Error();
                throw new IOException("WriteFile 失败（错误码 " + error + "）");
            }
            done += (int)written;
        }
    }

    private sealed class Finding
    {
        public readonly int Rank;       // 排序用：0 高，1 中，2 低，3 信息
        public readonly string Severity;
        public readonly string Rule;
        public readonly string Location;
        public readonly string Basis;

        public Finding(int rank, string severity, string rule, string location, string basis)
        {
            Rank = rank;
            Severity = severity;
            Rule = rule;
            Location = location;
            Basis = basis;
        }
    }

    private sealed class ModuleScan
    {
        public string TargetFramework;
        public readonly List<Finding> Findings = new List<Finding>();
        public int P1;
        public int P0;
        public int R1;
        public int Mid;
        public int Low;
    }
}
