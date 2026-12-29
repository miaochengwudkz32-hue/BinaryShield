// base_member_check：只读检查 .NET 程序集中，哪些调用点会调用非公开嵌套基类的成员。
// 规格：src\dotnet\base_member_check\spec.md（第 5、6、7 节）。依赖：dnlib 4.5.0（与 module_1a 相同，见 build.ps1）。
// 输入读入内存后用 dnlib 解析元数据和方法体；不加载、不执行输入程序集；不修改输入。
// 退出码：0 完成；64 用法错误；65 不是可读的托管 .NET 程序集；66 无法读取；70 内部错误；73 无法写出报告。
// 只提示，不改保护：报告列出调用点，不判断程序会不会走到这些调用点。
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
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

    private const string Title = "base_member_check 报告（只读：没有修改输入，没有运行输入中的代码；只提示，不改保护）";
    private const string Legend = "等级（只提示）：高、中、低、信息。判定规则见 spec.md 第 5 节。本报告不判断程序会不会走到这些调用点。";
    private const string NoRows = "  （没有列出的调用点）";
    private static readonly string NL = Environment.NewLine;

    // 等级的下标：0 高、1 中、2 低、3 信息
    private const int TierHigh = 0;
    private const int TierMid = 1;
    private const int TierLow = 2;
    private const int TierInfo = 3;
    private static readonly string[] TierLabels = { "高", "中", "低", "信息" };

    // 可见性用 4 位表示，四个区域为：同一程序集且派生、同一程序集但不派生、其它程序集且派生、其它程序集且不派生。
    // 有效可见性取交集（按位与）。公开 15，内部 12，受保护 10，受保护的内部 14，私有受保护 8，私有 0。
    private const int MaskPublic = 15;
    private const int MaskInternal = 12;
    private const int MaskProtected = 10;
    private const int MaskProtInternal = 14;
    private const int MaskPrivProtected = 8;
    private const int MaskPrivate = 0;

    private const string AccessorGet = "get_";
    private const string AccessorSet = "set_";
    private const string EventAdd = "add_";
    private const string EventRemove = "remove_";
    private const string CtorName = ".ctor";
    private const string CctorName = ".cctor";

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

        var body = new StringBuilder();
        var counts = new int[4];
        if (!isFolder)
        {
            int single = AnalyzeFile(input, false, body, counts);
            if (single != ExitOk) return single;
        }
        else
        {
            // 只看第一层的 .dll；按文件名排序，保证报告顺序固定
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
            string[] files = all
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
                int st = AnalyzeFile(f, true, body, counts);
                if (st == ExitOk) analyzed++;
                else if (st == ExitInternal) return ExitInternal;
            }
            if (analyzed == 0)
            {
                Err("没有可检查的托管 .NET 程序集");
                return ExitBadInput;
            }
        }

        var report = new StringBuilder();
        report.Append(Title).Append(NL).Append(Legend).Append(NL).Append(NL);
        report.Append(body.ToString());
        report.Append("汇总: 高 " + counts[TierHigh] + "，中 " + counts[TierMid] + "，低 " + counts[TierLow] + "，信息 " + counts[TierInfo] + NL);
        string text = report.ToString();

        if (outFull == null)
        {
            // 标准输出写不出去（如管道已关闭）→ 73。不用 Console.OpenStandardOutput()，它会忽略写入错误（见 WriteStdout）
            try
            {
                WriteStdout(text);
            }
            catch (Exception)
            {
                Err("无法写出报告");
                return ExitWriteFailed;
            }
            return ExitOk;
        }
        try
        {
            File.WriteAllText(outFull, text, new UTF8Encoding(false));
        }
        catch (Exception)
        {
            Err("无法写出报告文件");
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

    // 检查一个文件，结果追加到 body。返回 0（已写入）、65/66（跳过）、70（内部错误）。
    // 单个文件时，65/66 直接作为退出码；文件夹时，65/66 写一行 WARN 并继续。
    private static int AnalyzeFile(string path, bool folderMode, StringBuilder body, int[] counts)
    {
        string name = Path.GetFileName(path);
        byte[] bytes;
        try
        {
            bytes = File.ReadAllBytes(path);
        }
        catch (Exception e)
        {
            return Skip(name, ExitUnreadable, "无法读取（" + e.GetType().Name + "）", folderMode, body);
        }

        string sha = Sha256Hex(bytes);
        ModuleDefMD mod;
        try
        {
            mod = LoadModule(bytes);
        }
        catch (Exception e)
        {
            return Skip(name, ExitBadInput, "不是可读的托管 .NET 程序集（" + e.GetType().Name + "）", folderMode, body);
        }

        List<Row> rows;
        try
        {
            using (mod)
            {
                rows = Collect(mod);
            }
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

        body.Append(FileBlock(name, sha, rows, counts));
        return ExitOk;
    }

    private static int Skip(string name, int code, string reason, bool folderMode, StringBuilder body)
    {
        Err((folderMode ? "WARN " : "") + name + ": " + reason);
        if (folderMode)
        {
            body.Append("== " + name + " ==" + NL);
            body.Append("WARN: " + reason + "，已跳过" + NL + NL);
        }
        return code;
    }

    private static int Usage(string message)
    {
        Err(message);
        Err("用法: base_member_check <DLL 或文件夹> [--out <报告文件>]");
        return ExitUsage;
    }

    // 读取阶段：dnlib 解析程序集清单，并预先解析所有方法体（损坏的方法体在这里失败，报告为 65）。
    private static ModuleDefMD LoadModule(byte[] bytes)
    {
        ModuleDefMD mod = ModuleDefMD.Load(bytes);
        try
        {
            if (mod.Assembly == null) throw new BadImageFormatException("没有程序集清单");
            foreach (TypeDef t in mod.GetTypes())
            {
                foreach (MethodDef m in t.Methods)
                {
                    if (m.HasBody) { int n = m.Body.Instructions.Count; }
                }
            }
            return mod;
        }
        catch (Exception)
        {
            mod.Dispose();
            throw;
        }
    }

    // 分析阶段：找出本程序集里的基类和外部基类，再找出所有引用这些基类成员的调用点。
    private static List<Row> Collect(ModuleDefMD mod)
    {
        List<TypeDef> types = mod.GetTypes().ToList();
        var inputSet = new HashSet<TypeDef>(types);

        // 基类集合 B：本程序集里被其它类型当作基类使用的类型。
        // 外部基类集合 E：其它程序集里的基类（排除 System. 和 Microsoft.，运行库类型都是公开的）。
        var baseSet = new HashSet<TypeDef>();
        var extBases = new HashSet<string>(StringComparer.Ordinal);
        foreach (TypeDef t in types)
        {
            ITypeDefOrRef b = BaseRefOf(t);
            if (b == null) continue;
            TypeDef bd = b as TypeDef;
            if (bd != null)
            {
                if (inputSet.Contains(bd)) baseSet.Add(bd);
                continue;
            }
            string n = Str(b.FullName);
            if (!n.StartsWith("System.", StringComparison.Ordinal) && !n.StartsWith("Microsoft.", StringComparison.Ordinal))
            {
                extBases.Add(n);
            }
        }

        var rows = new Dictionary<string, Row>(StringComparer.Ordinal);
        foreach (TypeDef ct in types)
        {
            foreach (MethodDef cm in ct.Methods)
            {
                if (!cm.HasBody) continue;
                foreach (Instruction ins in cm.Body.Instructions)
                {
                    Code code = ins.OpCode.Code;
                    bool isMethodOp = code == Code.Call || code == Code.Callvirt || code == Code.Ldftn || code == Code.Ldvirtftn;
                    bool isFieldOp = code == Code.Ldfld || code == Code.Ldflda || code == Code.Stfld
                        || code == Code.Ldsfld || code == Code.Ldsflda || code == Code.Stsfld;
                    if (!isMethodOp && !isFieldOp) continue;

                    RefInfo r = isMethodOp ? ReadMethodRef(ins.Operand) : ReadFieldRef(ins.Operand);
                    if (r == null) continue;
                    if (r.Input == null && r.External == null) continue;   // 声明类型无法确定
                    AddRow(ct, cm, r, baseSet, extBases, rows);
                }
            }
        }
        return new List<Row>(rows.Values);
    }

    // 方法引用（call、callvirt、ldftn、ldvirtftn）。构造函数不检查（spec.md 第 5 节：不列出）。
    private static RefInfo ReadMethodRef(object operand)
    {
        object op = operand;
        MethodSpec ms = op as MethodSpec;
        if (ms != null) op = ms.Method;
        MethodDef mdef = op as MethodDef;
        MemberRef mref = op as MemberRef;
        if (mdef == null && mref == null) return null;

        string name = Str(mdef != null ? mdef.Name : mref.Name);
        if (name == CtorName || name == CctorName) return null;

        MethodBaseSig sig = mdef != null ? mdef.MethodSig : mref.MethodSig;
        var r = new RefInfo();
        r.Name = name;
        r.IsField = false;
        r.ParamKey = ParamKey(sig);
        r.SigKey = r.ParamKey + "->" + (sig == null ? "?" : RenderType(sig.RetType));
        r.Direct = mdef;
        ResolveDeclaring(mdef, null, mref, name, r.ParamKey, false, r);
        return r;
    }

    // 字段引用（ldfld、ldflda、stfld、ldsfld、ldsflda、stsfld）
    private static RefInfo ReadFieldRef(object operand)
    {
        FieldDef fdef = operand as FieldDef;
        MemberRef mref = operand as MemberRef;
        if (fdef == null && mref == null) return null;

        string name = Str(fdef != null ? fdef.Name : mref.Name);
        FieldSig fs = fdef != null ? fdef.FieldSig : mref.FieldSig;
        var r = new RefInfo();
        r.Name = name;
        r.IsField = true;
        r.ParamKey = "";
        r.SigKey = fs == null ? "?" : RenderType(fs.Type);
        ResolveDeclaring(null, fdef, mref, name, "", true, r);
        return r;
    }

    // 找出真正声明该成员的类型（spec.md 第 6 节第 3 步）。
    // 成员在本程序集里：声明类型就是它所在的类型。
    // MemberRef：从它的父类型开始，沿基类链向上找，优先级如下（重载按参数区分；字段没有重载，只按名字）：
    //   1. 本程序集里同名且参数相同的成员（找到即停）；
    //   2. 链上的第一个外部基类（本程序集里没有参数相同的成员时，声明处只能在外部）；
    //   3. 本程序集里只有同名的成员（链上没有外部基类时，例如泛型实例的参数名不同）。
    private static void ResolveDeclaring(MethodDef mdef, FieldDef fdef, MemberRef mref, string name, string paramKey, bool isField, RefInfo r)
    {
        if (mdef != null) { r.Input = mdef.DeclaringType; return; }
        if (fdef != null) { r.Input = fdef.DeclaringType; return; }

        ITypeDefOrRef parent = ParentOf(mref);
        if (parent == null) return;
        TypeDef cur = parent as TypeDef;
        if (cur == null)
        {
            r.External = Str(parent.FullName);
            return;
        }
        TypeDef nameHit = null;     // 规则 3：最近的、只有名字相同的成员所在的类型
        string external = null;     // 规则 2：链上第一个外部基类的全名
        var seen = new HashSet<TypeDef>();
        while (cur != null && seen.Add(cur))
        {
            if (isField)
            {
                if (HasField(cur, name)) { r.Input = cur; return; }
            }
            else
            {
                if (HasMethod(cur, name, paramKey)) { r.Input = cur; return; }     // 规则 1
                if (nameHit == null && HasMethodName(cur, name)) nameHit = cur;
            }
            ITypeDefOrRef b = BaseRefOf(cur);
            if (b == null) break;
            TypeDef bd = b as TypeDef;
            if (bd == null)
            {
                external = Str(b.FullName);
                break;
            }
            cur = bd;
        }
        if (external != null)
        {
            r.External = external;      // 规则 2
            return;
        }
        r.Input = nameHit;              // 规则 3（没有找到时为 null）
    }

    // 对一个引用做判定（spec.md 第 5 节和第 6 节第 2、4、5 步）。不列出的情况直接返回。
    private static void AddRow(TypeDef ct, MethodDef cm, RefInfo r, HashSet<TypeDef> baseSet, HashSet<string> extBases, Dictionary<string, Row> rows)
    {
        int tier;
        string kind;
        string declKind;
        string declName;
        string declVis;
        string declKey;

        if (r.Input != null)
        {
            TypeDef d = r.Input;
            if (!baseSet.Contains(d)) return;                       // 不是基类：不列出
            bool nested = d.DeclaringType != null;
            int effD = EffMask(d);
            if (!nested && effD == MaskPublic) return;              // 公开的顶层基类：不列出
            if (ct == d || DerivesFrom(ct, d)) return;              // 调用方是基类本身或其派生类（base. 调用等）：不列出

            bool special = false;
            bool accessor = false;
            if (r.IsField)
            {
                kind = "字段";
                special = true;
            }
            else
            {
                MethodDef dm = r.Direct ?? FindMethod(d, r.Name, r.ParamKey);
                bool isStatic = dm != null && (dm.Attributes & MethodAttributes.Static) != 0;
                bool isPrivate = dm != null && IsPrivateAccess(dm.Attributes);
                bool isEvent = r.Name.StartsWith(EventAdd, StringComparison.Ordinal) || r.Name.StartsWith(EventRemove, StringComparison.Ordinal);
                bool isAcc = dm != null
                    && (r.Name.StartsWith(AccessorGet, StringComparison.Ordinal) || r.Name.StartsWith(AccessorSet, StringComparison.Ordinal))
                    && (dm.Attributes & MethodAttributes.SpecialName) != 0
                    && HasPropertyAccessor(d, r.Name);
                if (isStatic) { kind = "静态成员"; special = true; }
                else if (isPrivate) { kind = "私有成员"; special = true; }
                else if (isEvent) { kind = "事件访问器"; special = true; }
                else if (isAcc)
                {
                    kind = r.Name.StartsWith(AccessorGet, StringComparison.Ordinal) ? "get 访问器" : "set 访问器";
                    accessor = true;
                }
                else { kind = "普通方法"; }
            }

            // 等级（spec.md 第 5 节）。先看调用方位置，再看成员种类，最后看基类的有效可见性
            if (IsNestedWithin(ct, d)) tier = TierInfo;             // 调用方在基类之内（不是它的派生类）
            else if (special) tier = TierInfo;                      // 字段、静态成员、私有成员、事件访问器
            else if (!nested) tier = TierInfo;                      // 顶层的非公开基类
            else if (effD == MaskPublic) tier = TierInfo;           // 公开的嵌套基类
            else if (effD == MaskPrivate || effD == MaskPrivProtected) tier = TierInfo;
            else if (accessor) tier = TierHigh;                     // 内部、受保护或受保护的内部：访问器
            else if (effD == MaskInternal) tier = TierMid;          // 内部：普通方法
            else tier = TierLow;                                    // 受保护或受保护的内部：普通方法

            declKind = nested ? "嵌套类型" : "顶层类型";
            declName = d.FullName;
            declVis = VisLabel(effD);
            declKey = "I" + d.MDToken.Raw.ToString();
        }
        else
        {
            if (!extBases.Contains(r.External)) return;             // 不是基类，或属于 System. / Microsoft.：不列出
            // 外部基类：不查调用方，也不查可见性（无法解析），直接记为信息（spec.md 第 6 节第 3 步）
            tier = TierInfo;
            kind = ExternalKind(r);
            declKind = "外部类型";
            declName = r.External;
            declVis = "无法解析";
            declKey = "E" + r.External;
        }

        string callerType = Str(ct.FullName);
        string callerMethod = Str(cm.Name);
        string callerVis = VisLabel(MethodMask(cm) & EffMask(ct));
        string key = callerType + "|" + callerMethod + "|" + cm.MDToken.Raw.ToString() + "|" + declKey + "|" + r.Name + "|" + r.SigKey;
        Row row;
        if (rows.TryGetValue(key, out row))
        {
            row.Count++;
            return;
        }
        row = new Row();
        row.Tier = tier;
        row.CallerType = callerType;
        row.CallerMethod = callerMethod;
        row.CallerVis = callerVis;
        row.Kind = kind;
        row.Member = r.Name;
        row.DeclKind = declKind;
        row.DeclName = declName;
        row.DeclVis = declVis;
        row.Count = 1;
        rows.Add(key, row);
    }

    private static string ExternalKind(RefInfo r)
    {
        if (r.IsField) return "字段";
        if (r.Name.StartsWith(AccessorGet, StringComparison.Ordinal)) return "get 访问器";
        if (r.Name.StartsWith(AccessorSet, StringComparison.Ordinal)) return "set 访问器";
        if (r.Name.StartsWith(EventAdd, StringComparison.Ordinal) || r.Name.StartsWith(EventRemove, StringComparison.Ordinal)) return "事件访问器";
        return "普通方法";
    }

    // 派生类（直接或间接）：沿基类链向上找 d。遇到外部基类时停止（外部类型不能派生自本程序集的类型）。
    private static bool DerivesFrom(TypeDef c, TypeDef d)
    {
        var seen = new HashSet<TypeDef>();
        TypeDef cur = c;
        while (cur != null && seen.Add(cur))
        {
            TypeDef b = BaseRefOf(cur) as TypeDef;
            if (b == null) return false;
            if (b == d) return true;
            cur = b;
        }
        return false;
    }

    // c 嵌套在 d 之内（c 是 d 的嵌套类型，任意层）
    private static bool IsNestedWithin(TypeDef c, TypeDef d)
    {
        for (TypeDef x = c.DeclaringType; x != null; x = x.DeclaringType)
        {
            if (x == d) return true;
        }
        return false;
    }

    private static MethodDef FindMethod(TypeDef d, string name, string paramKey)
    {
        MethodDef first = null;
        foreach (MethodDef m in d.Methods)
        {
            if (Str(m.Name) != name) continue;
            if (ParamKey(m.MethodSig) == paramKey) return m;
            if (first == null) first = m;
        }
        return first;
    }

    private static bool HasField(TypeDef t, string name)
    {
        foreach (FieldDef f in t.Fields)
        {
            if (Str(f.Name) == name) return true;
        }
        return false;
    }

    // 同名且参数相同的方法（重载按参数区分）
    private static bool HasMethod(TypeDef t, string name, string paramKey)
    {
        foreach (MethodDef m in t.Methods)
        {
            if (Str(m.Name) == name && ParamKey(m.MethodSig) == paramKey) return true;
        }
        return false;
    }

    private static bool HasMethodName(TypeDef t, string name)
    {
        foreach (MethodDef m in t.Methods)
        {
            if (Str(m.Name) == name) return true;
        }
        return false;
    }

    // 名字为 name 的方法是不是某个属性的 get 或 set 访问器
    private static bool HasPropertyAccessor(TypeDef t, string name)
    {
        foreach (PropertyDef p in t.Properties)
        {
            if (p.GetMethod != null && Str(p.GetMethod.Name) == name) return true;
            if (p.SetMethod != null && Str(p.SetMethod.Name) == name) return true;
        }
        return false;
    }

    // 参数类型的文字形式（不含 this 和返回值），用于在基类里找对应的方法
    private static string ParamKey(MethodBaseSig sig)
    {
        if (sig == null || sig.Params == null) return "?";
        var parts = new List<string>();
        foreach (TypeSig p in sig.Params) parts.Add(RenderType(p));
        return string.Join(",", parts.ToArray());
    }

    private static bool IsPrivateAccess(MethodAttributes attrs)
    {
        MethodAttributes acc = attrs & MethodAttributes.MemberAccessMask;
        return acc == MethodAttributes.Private || acc == MethodAttributes.PrivateScope;
    }

    // 直接基类（泛型实例取它的泛型定义）。不解析其它程序集。
    private static ITypeDefOrRef BaseRefOf(TypeDef t)
    {
        return UnwrapSpec(t.BaseType);
    }

    private static ITypeDefOrRef ParentOf(MemberRef mr)
    {
        if (mr == null) return null;
        return UnwrapSpec(mr.Class as ITypeDefOrRef);
    }

    private static ITypeDefOrRef UnwrapSpec(ITypeDefOrRef b)
    {
        TypeSpec spec = b as TypeSpec;
        if (spec == null) return b;
        GenericInstSig gi = spec.TypeSig as GenericInstSig;
        if (gi == null || gi.GenericType == null) return null;
        return gi.GenericType.TypeDefOrRef;
    }

    // 类型自身的访问范围（不看外层类型）
    private static int TypeMask(TypeAttributes attrs)
    {
        switch (attrs & TypeAttributes.VisibilityMask)
        {
            case TypeAttributes.Public:
            case TypeAttributes.NestedPublic:
                return MaskPublic;
            case TypeAttributes.NestedFamily:
                return MaskProtected;
            case TypeAttributes.NestedFamORAssem:
                return MaskProtInternal;
            case TypeAttributes.NestedFamANDAssem:
                return MaskPrivProtected;
            case TypeAttributes.NestedPrivate:
                return MaskPrivate;
            default:
                // NotPublic（顶层的 internal）和 NestedAssembly（嵌套的 internal）
                return MaskInternal;
        }
    }

    // 类型的有效可见性：自身与所有外层类型的交集
    private static int EffMask(TypeDef t)
    {
        int m = MaskPublic;
        for (TypeDef x = t; x != null; x = x.DeclaringType) m &= TypeMask(x.Attributes);
        return m;
    }

    // 方法自身的访问范围（不看所在类型）
    private static int MethodMask(MethodDef m)
    {
        switch (m.Attributes & MethodAttributes.MemberAccessMask)
        {
            case MethodAttributes.Public:
                return MaskPublic;
            case MethodAttributes.Assembly:
                return MaskInternal;
            case MethodAttributes.Family:
                return MaskProtected;
            case MethodAttributes.FamORAssem:
                return MaskProtInternal;
            case MethodAttributes.FamANDAssem:
                return MaskPrivProtected;
            default:
                // Private 和 PrivateScope
                return MaskPrivate;
        }
    }

    private static string VisLabel(int mask)
    {
        switch (mask)
        {
            case MaskPublic: return "公开";
            case MaskInternal: return "内部";
            case MaskProtected: return "受保护";
            case MaskProtInternal: return "受保护的内部";
            case MaskPrivProtected: return "私有受保护";
            case MaskPrivate: return "私有";
            default: return "其它";
        }
    }

    // 一个文件的报告块：标题、SHA256、明细行（按等级、调用方、方法、成员排序）
    private static string FileBlock(string name, string sha, List<Row> rows, int[] counts)
    {
        rows.Sort(CompareRows);
        var sb = new StringBuilder();
        sb.Append("== " + name + " ==" + NL);
        sb.Append("SHA256: " + sha + NL);
        if (rows.Count == 0) sb.Append(NoRows + NL);
        foreach (Row r in rows)
        {
            sb.Append(FormatRow(r) + NL);
            counts[r.Tier]++;
        }
        sb.Append(NL);
        return sb.ToString();
    }

    private static int CompareRows(Row a, Row b)
    {
        int c = a.Tier.CompareTo(b.Tier);
        if (c != 0) return c;
        c = string.CompareOrdinal(a.CallerType, b.CallerType);
        if (c != 0) return c;
        c = string.CompareOrdinal(a.CallerMethod, b.CallerMethod);
        if (c != 0) return c;
        c = string.CompareOrdinal(a.Member, b.Member);
        if (c != 0) return c;
        c = string.CompareOrdinal(a.DeclName, b.DeclName);
        if (c != 0) return c;
        return string.CompareOrdinal(a.Kind, b.Kind);
    }

    // 明细行格式（spec.md 第 5 节）：[等级] 调用方 类型::方法（调用方可见性：X）→ 种类 成员，声明于 类别 全名（可见性）× 次数
    private static string FormatRow(Row r)
    {
        return "[" + TierLabels[r.Tier] + "] 调用方 " + r.CallerType + "::" + r.CallerMethod
            + "（调用方可见性：" + r.CallerVis + "）→ " + r.Kind + " " + r.Member
            + "，声明于" + r.DeclKind + " " + r.DeclName + "（" + r.DeclVis + "）× " + r.Count;
    }

    // 以下与 ctor_param_check 相同：SHA256、类型名的文字形式、错误输出、标准输出
    private static string Sha256Hex(byte[] data)
    {
        using (SHA256 sha = SHA256.Create())
        {
            return BitConverter.ToString(sha.ComputeHash(data)).Replace("-", "");
        }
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
                return RenderType(gi.GenericType) + "<" + string.Join(", ", args.ToArray()) + ">";
            }
            default:
            {
                var cv = s as ClassOrValueTypeSig;
                if (cv != null && cv.TypeDefOrRef != null) return Str(cv.TypeDefOrRef.Name);
                return s.ElementType.ToString();
            }
        }
    }

    private static string Str(object value)
    {
        return value == null ? "" : value.ToString();
    }

    // 错误输出写不出去（如已被关闭）时什么也不做；退出码仍由调用方决定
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

    // 标准输出：直接调用 WriteFile，写失败时抛出异常（调用方返回 73）。
    // Console.OpenStandardOutput() 会忽略管道已关闭时的写入错误（platform_scan 的测试中已确认），所以这里不用它。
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

    // 一个报告行的数据（已判定，只剩文字）
    private sealed class Row
    {
        public int Tier;
        public string CallerType;
        public string CallerMethod;
        public string CallerVis;
        public string Kind;
        public string Member;
        public string DeclKind;
        public string DeclName;
        public string DeclVis;
        public int Count;
    }

    // 一个被引用的成员（方法或字段）
    private sealed class RefInfo
    {
        public string Name;
        public bool IsField;
        public string ParamKey;
        public string SigKey;
        public MethodDef Direct;     // 本程序集里的方法定义（MethodDef），否则 null
        public TypeDef Input;        // 声明类型在本程序集里
        public string External;      // 声明类型在其它程序集里（全名）
    }
}
