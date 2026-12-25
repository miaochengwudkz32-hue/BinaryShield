// ctor_param_check：只读检查 .NET 程序集中"非公开"类型的带参数构造函数和公开属性。
// 规格：src\dotnet\ctor_param_check\spec.md（修订 1）。依赖：dnlib 4.5.0（与 module_1a 相同，见 build.ps1）。
// 输入文件读入内存后用 dnlib 解析元数据；不加载、不执行输入程序集；不修改输入。
// 退出码：0 完成；64 用法错误；65 不是可读的托管 .NET 程序集；66 无法读取；70 内部错误；73 无法写出报告。
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using dnlib.DotNet;

internal static class Program
{
    private const int ExitOk = 0;
    private const int ExitUsage = 64;
    private const int ExitBadInput = 65;
    private const int ExitUnreadable = 66;
    private const int ExitInternal = 70;
    private const int ExitWriteFailed = 73;

    private const string Title = "ctor_param_check 报告（只读：没有修改输入，没有运行输入中的代码；只提示，不改保护）";
    private const string HighHeader = "[高] 非公开；有带参数的构造函数（保护后 STJ 可能抛异常）或有公开属性（保护后 STJ 可能输出 {}，不报错）";
    private const string LowHeader = "[低] 公开类型，但带参数的构造函数不是 public 也不是 protected";
    private const string Conclusion = "结论: 列出的类型可能受影响。是否真的出问题，要看目标程序是否真的用 STJ 等库序列化它们。";
    private const string AbstractNote = "备注: 抽象类型通常不直接创建，风险可能较低";
    private const string EmptyName = "（空）";
    private const string NoTarget = "（未标注）";
    private const string AvaloniaRule = @"^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z";
    private const string AnonymousPrefix = "<>f__AnonymousType";
    private const string Net8Prefix = ".NETCoreApp,Version=v8.";
    private const string TargetFrameworkAttribute = "System.Runtime.Versioning.TargetFrameworkAttribute";
    private const string DelegateBase = "System.MulticastDelegate";
    private static readonly string NL = Environment.NewLine;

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
        if (input == null) return Usage("缺少输入路径（一个 DLL 或一个文件夹）");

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

        if (!isFolder)
        {
            int single = AnalyzeFile(input, false, report);
            if (single != ExitOk) return single;
        }
        else
        {
            // 只看第一层的 .dll（spec 3）；按文件名排序，保证报告顺序固定
            string[] files = Directory.GetFiles(input, "*", SearchOption.TopDirectoryOnly)
                .Where(f => string.Equals(Path.GetExtension(f), ".dll", StringComparison.OrdinalIgnoreCase))
                .OrderBy(f => Path.GetFileName(f), StringComparer.Ordinal)
                .ToArray();
            if (files.Length == 0)
            {
                Err("文件夹里没有 .dll 文件");
                return ExitBadInput;
            }
            int analyzed = 0;
            foreach (string f in files)
            {
                int st = AnalyzeFile(f, true, report);
                if (st == ExitOk) analyzed++;
                else if (st == ExitInternal) return ExitInternal;
            }
            if (analyzed == 0)
            {
                Err("没有可检查的托管 .NET 程序集");
                return ExitBadInput;
            }
        }

        string text = report.ToString();
        if (outFull == null)
        {
            WriteAll(Console.OpenStandardOutput(), text);
            return ExitOk;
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
        return ExitOk;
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

    // 检查一个文件，结果写入报告。返回 0（已写入）、65/66（跳过）、70（内部错误）。
    // 单个文件时，65/66 直接作为退出码；文件夹时，65/66 写一行 WARN 并继续。
    private static int AnalyzeFile(string path, bool folderMode, StringBuilder report)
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
        ModelData model;
        try
        {
            model = ReadModel(bytes);
        }
        catch (Exception e)
        {
            return Skip(name, ExitBadInput, "不是可读的托管 .NET 程序集（" + e.GetType().Name + "）", folderMode, report);
        }

        try
        {
            string block = Analyze(name, sha, model);
            if (Sha256Hex(File.ReadAllBytes(path)) != sha)
            {
                Err("检查期间输入文件被改动，结果作废: " + name);
                return ExitInternal;
            }
            report.Append(block);
            return ExitOk;
        }
        catch (Exception e)
        {
            Err("内部错误（" + e.GetType().Name + "）");
            return ExitInternal;
        }
    }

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

    private static int Usage(string message)
    {
        Err(message);
        Err("用法: ctor_param_check <DLL 或文件夹> [--out <报告文件>]");
        return ExitUsage;
    }

    // 读取阶段：所有 dnlib 解析都在这里完成（失败 → 65）。之后只用普通数据。
    private static ModelData ReadModel(byte[] bytes)
    {
        using (ModuleDefMD mod = ModuleDefMD.Load(bytes))
        {
            if (mod.Assembly == null) throw new BadImageFormatException("没有程序集清单");
            var model = new ModelData();
            model.TargetFramework = TargetFrameworkOf(mod.Assembly);
            foreach (TypeDef t in mod.GetTypes()) model.Types.Add(ReadType(t));
            return model;
        }
    }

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

    private static TypeRow ReadType(TypeDef t)
    {
        var row = new TypeRow();
        row.FullName = t.FullName;
        row.Name = Str(t.Name);
        TypeDef outer = t;
        while (outer.DeclaringType != null) outer = outer.DeclaringType;
        row.OuterNamespace = Str(outer.Namespace);
        row.ObfPublic = IsObfPublic(t);
        row.Visibility = VisibilityLabel(t.Attributes);
        // 嵌套在非公开外层里的 public/protected 类型：写明外层的情况，避免报告里出现"[public]"却被列为高的困惑
        if (!row.ObfPublic && IsPublicLike(t.Attributes)) row.Visibility += "；外层类型非公开";
        row.IsDelegate = t.BaseType != null && t.BaseType.FullName == DelegateBase;
        row.IsAbstract = (t.Attributes & TypeAttributes.Abstract) != 0;

        // 带参数的实例构造函数（.ctor；不含 .cctor）
        foreach (MethodDef m in t.Methods)
        {
            if (Str(m.Name) != ".ctor") continue;
            if (m.MethodSig.Params.Count == 0) continue;
            var ctor = new CtorRow();
            ctor.PublicOrFamily = IsPublicOrFamily(m.Attributes);
            for (int i = 0; i < m.MethodSig.Params.Count; i++) ctor.Types.Add(RenderType(m.MethodSig.Params[i]));
            // 参数名：去掉隐含的 this 和返回值（spec 5.3）
            foreach (Parameter prm in m.Parameters)
            {
                if (!prm.IsNormalMethodParameter) continue;
                ctor.Names.Add(Str(prm.Name));
            }
            row.ParamCtors.Add(ctor);
        }

        // 公开实例属性（spec 5.2）：声明在本类型上；不是 static；不是索引器；get 或 set 之一是 public
        foreach (PropertyDef prop in t.Properties)
        {
            if (prop.PropertySig != null && prop.PropertySig.Params.Count > 0) continue;
            if (IsStaticAccessor(prop.GetMethod) || IsStaticAccessor(prop.SetMethod)) continue;
            if (IsPublicAccessor(prop.GetMethod) || IsPublicAccessor(prop.SetMethod)) row.PublicProps.Add(Str(prop.Name));
        }
        return row;
    }

    // 分析阶段：只用 ModelData，不再碰 dnlib。
    private static string Analyze(string fileName, string sha, ModelData model)
    {
        var high = new List<TypeRow>();
        var low = new List<TypeRow>();
        int generated = 0;
        int delegates = 0;
        int avalonia = 0;
        var avaloniaRule = new Regex(AvaloniaRule);

        foreach (TypeRow t in model.Types)
        {
            // 第一道筛选（spec 5.1）：既没有带参数的构造函数，也没有公开实例属性 → 不检查，不计数
            if (t.ParamCtors.Count == 0 && t.PublicProps.Count == 0) continue;

            // 先排除（spec 5.2）：编译器生成（匿名类型除外）、委托、Avalonia 规则
            if (t.Name.StartsWith("<", StringComparison.Ordinal) && !t.Name.StartsWith(AnonymousPrefix, StringComparison.Ordinal))
            {
                generated++;
                continue;
            }
            if (t.IsDelegate)
            {
                delegates++;
                continue;
            }
            if (avaloniaRule.IsMatch(t.OuterNamespace))
            {
                avalonia++;
                continue;
            }

            // 分类（spec 5.3）
            if (!t.ObfPublic)
            {
                high.Add(t);
            }
            else if (t.ParamCtors.Any(c => !c.PublicOrFamily))
            {
                low.Add(t);
            }
        }

        high.Sort((a, b) => string.CompareOrdinal(a.FullName, b.FullName));
        low.Sort((a, b) => string.CompareOrdinal(a.FullName, b.FullName));

        string target = model.TargetFramework;
        bool protect = target != null && target.StartsWith(Net8Prefix, StringComparison.Ordinal);

        var sb = new StringBuilder();
        sb.Append("== " + fileName + " ==" + NL);
        sb.Append("SHA256: " + sha + NL);
        sb.Append("目标框架: " + (target ?? NoTarget) + NL);
        sb.Append("目录模式下 bs.exe 会保护: " + (protect ? "是" : "否") + NL);
        sb.Append(NL);

        sb.Append(HighHeader + NL);
        if (high.Count == 0) sb.Append("  （无）" + NL);
        for (int i = 0; i < high.Count; i++) AppendItem(sb, i + 1, high[i], true);
        sb.Append(NL);

        sb.Append(LowHeader + NL);
        if (low.Count == 0) sb.Append("  （无）" + NL);
        for (int i = 0; i < low.Count; i++) AppendItem(sb, i + 1, low[i], false);
        sb.Append(NL);

        sb.Append("跳过（不列出）: 编译器生成 " + generated + " 个；委托 " + delegates + " 个；Avalonia 规则跳过 " + avalonia + " 个" + NL);
        sb.Append("汇总: 高 " + high.Count + "，低 " + low.Count + NL);
        sb.Append(Conclusion + NL);
        sb.Append(NL);
        return sb.ToString();
    }

    private static void AppendItem(StringBuilder sb, int number, TypeRow t, bool isHigh)
    {
        sb.Append("  " + number + ". " + t.FullName + "  [" + t.Visibility + "]" + NL);
        foreach (CtorRow c in t.ParamCtors) sb.Append("     " + CtorText(c) + NL);
        // 公开属性只写在高组（低组的类型是公开的，属性不受影响）
        if (isHigh && t.PublicProps.Count > 0) sb.Append("     公开属性: " + string.Join(", ", t.PublicProps) + NL);
        if (t.IsAbstract) sb.Append("     " + AbstractNote + NL);
    }

    private static string CtorText(CtorRow c)
    {
        var parts = new List<string>();
        var names = new List<string>();
        for (int i = 0; i < c.Types.Count; i++)
        {
            string n = (i < c.Names.Count && c.Names[i].Length > 0) ? c.Names[i] : EmptyName;
            parts.Add(c.Types[i] + " " + n);
            names.Add(n);
        }
        return ".ctor(" + string.Join(", ", parts) + ")  参数名（保护前）: " + string.Join(", ", names);
    }

    private static string VisibilityLabel(TypeAttributes attrs)
    {
        switch (attrs & TypeAttributes.VisibilityMask)
        {
            case TypeAttributes.Public:
            case TypeAttributes.NestedPublic:
                return "public";
            case TypeAttributes.NestedFamily:
                return "protected";
            case TypeAttributes.NestedFamORAssem:
                return "protected internal";
            case TypeAttributes.NestedFamANDAssem:
                return "private protected";
            case TypeAttributes.NestedPrivate:
                return "private";
            default:
                return "internal";
        }
    }

    // Obfuscar 视为公开：类型本身和所有外层类型都是 public 或 protected（spec 5.2）
    private static bool IsObfPublic(TypeDef t)
    {
        for (TypeDef x = t; x != null; x = x.DeclaringType)
        {
            if (!IsPublicLike(x.Attributes)) return false;
        }
        return true;
    }

    // 类型自身的可见性是 public 或 protected（不看外层）
    private static bool IsPublicLike(TypeAttributes attrs)
    {
        TypeAttributes v = attrs & TypeAttributes.VisibilityMask;
        return v == TypeAttributes.Public || v == TypeAttributes.NestedPublic || v == TypeAttributes.NestedFamily;
    }

    private static bool IsPublicOrFamily(MethodAttributes attrs)
    {
        MethodAttributes access = attrs & MethodAttributes.MemberAccessMask;
        return access == MethodAttributes.Public || access == MethodAttributes.Family;
    }

    private static bool IsPublicAccessor(MethodDef m)
    {
        return m != null && (m.Attributes & MethodAttributes.MemberAccessMask) == MethodAttributes.Public;
    }

    private static bool IsStaticAccessor(MethodDef m)
    {
        return m != null && (m.Attributes & MethodAttributes.Static) != 0;
    }

    private static string RenderType(TypeSig s)
    {
        if (s == null) return "?";
        switch (s.ElementType)
        {
            case ElementType.Void: return "void";
            case ElementType.Boolean: return "bool";
            case ElementType.Char: return "char";
            case ElementType.I1: return "sbyte";
            case ElementType.U1: return "byte";
            case ElementType.I2: return "short";
            case ElementType.U2: return "ushort";
            case ElementType.I4: return "int";
            case ElementType.U4: return "uint";
            case ElementType.I8: return "long";
            case ElementType.U8: return "ulong";
            case ElementType.R4: return "float";
            case ElementType.R8: return "double";
            case ElementType.I: return "nint";
            case ElementType.U: return "nuint";
            case ElementType.String: return "string";
            case ElementType.Object: return "object";
            case ElementType.SZArray: return RenderType(s.Next) + "[]";
            case ElementType.ByRef: return "ref " + RenderType(s.Next);
            case ElementType.Var: return "T" + ((GenericVar)s).Number;
            case ElementType.MVar: return "M" + ((GenericMVar)s).Number;
            case ElementType.GenericInst:
            {
                var gi = (GenericInstSig)s;
                var args = new List<string>();
                foreach (TypeSig a in gi.GenericArguments) args.Add(RenderType(a));
                return RenderType(gi.GenericType) + "<" + string.Join(", ", args) + ">";
            }
            default:
            {
                var cv = s as ClassOrValueTypeSig;
                if (cv != null && cv.TypeDefOrRef != null) return Str(cv.TypeDefOrRef.Name);
                return s.ElementType.ToString();
            }
        }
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

    private static void Err(string message)
    {
        using (Stream s = Console.OpenStandardError())
        {
            WriteAll(s, message + NL);
        }
    }

    private static void WriteAll(Stream s, string text)
    {
        byte[] bytes = new UTF8Encoding(false).GetBytes(text);
        s.Write(bytes, 0, bytes.Length);
        s.Flush();
    }

    private sealed class ModelData
    {
        public string TargetFramework;
        public readonly List<TypeRow> Types = new List<TypeRow>();
    }

    private sealed class TypeRow
    {
        public string FullName;
        public string Name;
        public string OuterNamespace;
        public string Visibility;
        public bool ObfPublic;
        public bool IsDelegate;
        public bool IsAbstract;
        public readonly List<CtorRow> ParamCtors = new List<CtorRow>();
        public readonly List<string> PublicProps = new List<string>();
    }

    private sealed class CtorRow
    {
        public bool PublicOrFamily;
        public readonly List<string> Types = new List<string>();
        public readonly List<string> Names = new List<string>();
    }
}
