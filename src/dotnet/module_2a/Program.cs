// BinaryShield — Module 2A: Obfuscar 3.0 配置生成器
//
// 作用：读入 Module 1A 的 JSON 清单（目标必须是 .NET 8），生成 Obfuscar 3.0 的 XML 配置 obf.xml。
//       也可以读入一个目录（规格第 14 节）：对目录顶层的每个 DLL 运行 Module 1A，
//       把其中的 .NET 8 托管 DLL 合并进同一份 obf.xml；每个 <Module> 都使用同一条 SkipNamespace 规则。
//       对 Avalonia 与 CompiledAvaloniaXaml 命名空间用 SkipNamespace rx 正则排除；
//       输出目录为配置文件所在目录下的 protected 子目录。
//       只生成配置文件：不运行 Obfuscar，不修改清单或目标程序，不实现任何混淆算法。
//
// 用法: module_2a <清单.json | 目录> <obf.xml> [--exclude <glob>]...
//       --exclude 只用于目录输入；按文件名匹配（不区分大小写；* 任意长度，? 一个字符），可重复。
//       目录模式运行的 module_1a.exe 必须与 module_2a.exe 位于同一目录。
//
// 退出码: 0 成功 | 64 用法错误，或配置输出路径与清单 / 目录 / 目标程序相同，或目标程序位于输出目录内 |
//         65 清单无效（含非法 UTF-8）/ 非 .NET 8 / 命名空间不合规 / skip 与正则规则不一致 /
//            目录顶层没有 *.dll / 没有 DLL 被纳入 |
//         66 清单、目录或目标程序不存在 / module_1a.exe 找不到 | 70 内部错误，或 1A 退出码 0 却没有生成清单 | 73 写入失败
//         75 有 DLL 因 module_1a 非零退出而未被纳入（仍写出 obf.xml；没有任何 DLL 被纳入时不写文件）
//
// 兼容性：用 .NET Framework 自带 csc(C# 5) 编译，不用字符串插值、?. 等新语法。

using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Xml;
using System.Xml.Linq;

namespace BinaryShield.Module2A
{
    // 带退出码的错误：Main 捕获后打印消息并以该退出码结束。
    internal sealed class Fail : Exception
    {
        public readonly int Code;
        public Fail(int code, string message) : base(message) { Code = code; }
    }

    // 配置中的一个 <Module>：绝对路径、已排序的 skip 命名空间，以及可选的注释（null 表示无注释）。
    internal sealed class ModuleSpec
    {
        public readonly string File;
        public readonly SortedSet<string> SkipNs;
        public readonly string Comment;
        public ModuleSpec(string file, SortedSet<string> skipNs, string comment)
        {
            File = file;
            SkipNs = skipNs;
            Comment = comment;
        }
    }

    // 目录模式中一个 DLL 的分类结果；Reason 为 null 表示纳入。
    // ToolFailed：1A 以非零退出码结束（该 DLL 被跳过，最后输出 WARNING）。
    internal sealed class Verdict
    {
        public readonly string FileName;
        public readonly string Reason;
        public readonly bool ToolFailed;
        public Verdict(string fileName, string reason) : this(fileName, reason, false) { }
        public Verdict(string fileName, string reason, bool toolFailed)
        {
            FileName = fileName;
            Reason = reason;
            ToolFailed = toolFailed;
        }
    }

    internal static class Program
    {
        // Avalonia 规则的正则形式（CLAUDE.md）。Obfuscar 的 rx 属性使用同一个模式。
        // 只匹配精确的 Avalonia / CompiledAvaloniaXaml，或以 "名字." 开头的子命名空间；
        // 不匹配 AvaloniaApp 之类只是以同样字样开头的应用命名空间。
        // 结尾用 \z 而不是 $：.NET 的 $ 也会匹配末尾换行之前的位置，"Avalonia\n" 会被误匹配。
        internal const string SkipRegex = "^(Avalonia|CompiledAvaloniaXaml)(\\..*)?\\z";

        private const string RequiredFramework = ".NETCoreApp,Version=v8.";
        private const long MaxManifestBytes = 256L * 1024 * 1024;
        private const string Usage = "用法: module_2a <清单.json | 目录> <obf.xml> [--exclude <glob>]...";
        private const string Module1AName = "module_1a.exe";
        private const int MaxToolOutputChars = 2000;
        private const int MaxReasonChars = 300;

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
            List<string> positional = new List<string>();
            List<string> excludes = new List<string>();
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i];
                if (a == "--exclude")
                {
                    if (i + 1 >= args.Length || args[i + 1].Length == 0)
                        throw new Fail(64, "--exclude 需要一个文件名模式。" + Usage);
                    excludes.Add(args[i + 1]);
                    i++;
                }
                else if (a.StartsWith("--", StringComparison.Ordinal))
                {
                    throw new Fail(64, "未知参数: " + a + "。" + Usage);
                }
                else
                {
                    positional.Add(a);
                }
            }
            if (positional.Count != 2) throw new Fail(64, Usage);

            // 配置里的路径一律使用绝对路径（Obfuscar 3 对相对路径直接报错）。
            string inputFull = Path.GetFullPath(positional[0]);
            string configFull = Path.GetFullPath(positional[1]);
            if (Path.GetDirectoryName(configFull) == null)
                throw new Fail(73, "配置路径没有目录部分，无法写入: " + configFull);

            if (Directory.Exists(inputFull)) return RunDirectory(inputFull, configFull, excludes);
            if (excludes.Count > 0) throw new Fail(64, "--exclude 只能用于目录输入。" + Usage);
            return RunManifest(inputFull, configFull);
        }

        // 清单模式（原有行为不变）。
        private static int RunManifest(string manifestFull, string configFull)
        {
            if (string.Equals(manifestFull, configFull, StringComparison.OrdinalIgnoreCase))
                throw new Fail(64, "配置输出路径与清单相同，拒绝覆盖清单: " + manifestFull);

            if (!File.Exists(manifestFull))
                throw new Fail(66, "找不到输入（清单文件或目录）: " + manifestFull);

            IDictionary root = LoadManifestRoot(manifestFull);

            IDictionary input = AsDict(Get(root, "input"));
            if (input == null) throw new Fail(65, "缺少 input 对象");

            object isManaged = Get(input, "isManaged");
            if (!(isManaged is bool) || !(bool)isManaged)
                throw new Fail(65, "input.isManaged 不是 true：目标不是 .NET 程序");

            string tfm = GetString(input, "targetFramework");
            if (tfm == null) throw new Fail(65, "清单缺少 input.targetFramework");
            if (!tfm.StartsWith(RequiredFramework, StringComparison.Ordinal))
                throw new Fail(65, "目标框架不是 .NET 8：" + tfm);

            string inputPathRaw = GetString(input, "path");
            if (inputPathRaw == null) throw new Fail(65, "缺少 input.path");
            if (!IsAbsolutePath(inputPathRaw))
                throw new Fail(65, "input.path 不是绝对路径：" + inputPathRaw);
            string inputFull = Path.GetFullPath(inputPathRaw);
            string inputDir = Path.GetDirectoryName(inputFull);
            string configDir = Path.GetDirectoryName(configFull);
            string protectedDir = Path.Combine(configDir, "protected");

            // 配置输出路径不能是目标程序本身，否则会覆盖输入文件（与清单相同的检查同理）。
            if (string.Equals(inputFull, configFull, StringComparison.OrdinalIgnoreCase))
                throw new Fail(64, "配置输出路径与目标程序相同，拒绝覆盖输入文件: " + inputFull);
            // 目标程序位于输出目录（protected）内时，Obfuscar 的输出会覆盖输入，拒绝。
            if (IsInsideDir(inputFull, protectedDir))
                throw new Fail(64, "目标程序位于输出目录内（" + protectedDir + "），拒绝执行，避免覆盖输入。");
            if (!File.Exists(inputFull))
                throw new Fail(66, "找不到目标程序: " + inputFull);

            // 只使用与输入文件同名的模块（1A 每次只读取一个文件）。
            List<string> reverse;
            SortedSet<string> skipNs = CollectSkipNamespaces(root, Path.GetFileName(inputFull), out reverse);
            CheckCoverage("", skipNs, reverse);

            string topComment = null;
            if (skipNs.Count > 0)
                topComment = "排除的命名空间（来自 1A 清单中 skip:true 的类型）: " + SafeComment(string.Join(", ", skipNs));
            List<ModuleSpec> mods = new List<ModuleSpec>();
            mods.Add(new ModuleSpec(inputFull, skipNs, null));
            XDocument doc = BuildConfig(inputDir, protectedDir, mods, topComment);
            WriteAtomically(doc, configFull);

            Console.WriteLine("已写入: " + configFull);
            Console.WriteLine("  InPath : " + inputDir);
            Console.WriteLine("  OutPath: " + protectedDir);
            if (skipNs.Count == 0)
                Console.Error.WriteLine("WARNING: 清单中没有 skip:true 的类型，已按固定规则照常生成配置。");
            return 0;
        }

        // 目录模式（规格第 14 节）：对目录顶层的每个 DLL 运行 1A，合并进同一份 obf.xml。
        private static int RunDirectory(string dirFull, string configFull, List<string> excludes)
        {
            string configDir = Path.GetDirectoryName(configFull);
            string protectedDir = Path.Combine(configDir, "protected");

            if (string.Equals(dirFull, configFull, StringComparison.OrdinalIgnoreCase))
                throw new Fail(64, "配置输出路径与输入目录相同: " + dirFull);
            // 输入目录就是或位于输出目录 protected 之内时，输出会覆盖输入，拒绝（与清单模式的规则一致）。
            if (string.Equals(dirFull, protectedDir, StringComparison.OrdinalIgnoreCase) || IsInsideDir(dirFull, protectedDir))
                throw new Fail(64, "输入目录位于输出目录内（" + protectedDir + "），拒绝执行，避免覆盖输入。");

            List<string> names = ListTopLevelDlls(dirFull);
            if (names.Count == 0) throw new Fail(65, "目录顶层没有 *.dll: " + dirFull);

            // 配置输出路径不能与目录中的任何 DLL 相同（包括会被跳过的 DLL，避免误删）。
            foreach (string n in names)
            {
                if (string.Equals(Path.Combine(dirFull, n), configFull, StringComparison.OrdinalIgnoreCase))
                    throw new Fail(64, "配置输出路径与目录中的 DLL 相同，拒绝覆盖: " + configFull);
            }

            string module1a = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, Module1AName);
            if (!File.Exists(module1a))
                throw new Fail(66, "找不到 " + Module1AName + "（应与 module_2a.exe 位于同一目录）: " + module1a);

            foreach (string pat in excludes)
            {
                bool any = false;
                foreach (string n in names)
                {
                    if (GlobMatch(pat, n)) { any = true; break; }
                }
                if (!any) Console.Error.WriteLine("WARNING: --exclude \"" + pat + "\" 没有匹配到任何 DLL。");
            }

            List<Verdict> verdicts = new List<Verdict>();
            List<ModuleSpec> mods = new List<ModuleSpec>();
            string tmpDir = Path.Combine(Path.GetTempPath(), "bs2a_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tmpDir);
            try
            {
                foreach (string n in names)
                {
                    // --exclude 先于 1A 生效：被排除的 DLL 不运行 1A。
                    if (MatchesAny(excludes, n))
                    {
                        verdicts.Add(new Verdict(n, "excluded by --exclude"));
                        continue;
                    }

                    string dll = Path.Combine(dirFull, n);
                    string manifest = Path.Combine(tmpDir, n + ".json");
                    string output;
                    int code = RunTool(module1a, Quote(dll) + " " + Quote(manifest), out output);
                    // 1A 非零退出（例如 dnlib 抛出未处理的异常）：跳过该 DLL，并列出原因，不阻断整批。
                    if (code != 0)
                    {
                        string detail = OneLine(output);
                        string reason = "module_1a 失败（退出码 " + code + "）" + (detail.Length > 0 ? ": " + detail : "");
                        verdicts.Add(new Verdict(n, reason, true));
                        continue;
                    }
                    // 退出码 0 却没有清单：1A 的约定被破坏，不当作跳过处理，整批失败（退出码 70）。
                    if (!File.Exists(manifest))
                        throw new Fail(70, "module_1a 退出码为 0 但没有生成清单: " + n + "。" + ShortOutput(output));

                    IDictionary root = LoadManifestRoot(manifest);
                    IDictionary input = AsDict(Get(root, "input"));
                    if (input == null) throw new Fail(65, "1A 清单缺少 input 对象: " + n);

                    object isManaged = Get(input, "isManaged");
                    if (!(isManaged is bool)) throw new Fail(65, "1A 清单的 input.isManaged 不是布尔值: " + n);
                    if (!(bool)isManaged)
                    {
                        verdicts.Add(new Verdict(n, "native/unmanaged"));
                        continue;
                    }

                    string tfm = GetString(input, "targetFramework");
                    if (tfm == null || !tfm.StartsWith(RequiredFramework, StringComparison.Ordinal))
                    {
                        verdicts.Add(new Verdict(n, "not .NET 8 (" + (tfm ?? "targetFramework missing") + ")"));
                        continue;
                    }
                    // 逐模块检查（决定点 D）：任一模块不一致，整体拒绝，不写文件。
                    List<string> reverse;
                    SortedSet<string> skipNs = CollectSkipNamespaces(root, n, out reverse);
                    CheckCoverage("模块 " + n + ": ", skipNs, reverse);

                    string comment = null;
                    if (skipNs.Count > 0)
                        comment = SafeComment(n + ": 排除的命名空间: " + string.Join(", ", skipNs));
                    mods.Add(new ModuleSpec(dll, skipNs, comment));
                    verdicts.Add(new Verdict(n, null));
                }
            }
            finally
            {
                try { Directory.Delete(tmpDir, true); } catch { }
            }

            List<string> failedNames = new List<string>();
            foreach (Verdict v in verdicts)
            {
                if (v.ToolFailed) failedNames.Add(v.FileName);
            }

            if (mods.Count == 0)
            {
                StringBuilder why = new StringBuilder("没有任何 DLL 被纳入（全部跳过或被 --exclude 排除）:");
                foreach (Verdict v in verdicts) why.Append("\n  " + v.FileName + ": " + v.Reason);
                // 有 1A 失败时用 75（外部工具失败），不伪装成“没有可用 DLL”（65）。此时没有可写的配置。
                throw new Fail(failedNames.Count > 0 ? 75 : 65, why.ToString());
            }

            XDocument doc = BuildConfig(dirFull, protectedDir, mods, null);
            WriteAtomically(doc, configFull);

            int skipped = verdicts.Count - mods.Count;
            Console.WriteLine("已写入: " + configFull);
            Console.WriteLine("  InPath : " + dirFull);
            Console.WriteLine("  OutPath: " + protectedDir);
            Console.WriteLine("纳入 (" + mods.Count + "):");
            foreach (Verdict v in verdicts)
            {
                if (v.Reason == null) Console.WriteLine("  " + v.FileName);
            }
            Console.WriteLine("跳过 (" + skipped + "):");
            foreach (Verdict v in verdicts)
            {
                if (v.Reason != null) Console.WriteLine("  " + v.FileName + ": " + v.Reason);
            }
            Console.WriteLine("included " + mods.Count + ", skipped " + skipped);

            if (failedNames.Count > 0)
            {
                // 配置已写出，但这些 DLL 不在其中，不会被保护。退出码 75 让调用方能看出这一点（2026-12-20 决定）。
                Console.Error.WriteLine("WARNING: " + failedNames.Count + " 个 DLL 因 module_1a 失败未被纳入，保持未保护: " + string.Join(", ", failedNames));
                return 75;
            }
            return 0;
        }

        // 读取 1A 清单：严格 UTF-8（非法字节拒绝，不替换），去掉开头的 BOM，解析 JSON，检查 schemaVersion。
        private static IDictionary LoadManifestRoot(string manifestFull)
        {
            if (new FileInfo(manifestFull).Length > MaxManifestBytes)
                throw new Fail(65, "清单超过 256 MB，拒绝处理");

            byte[] raw = File.ReadAllBytes(manifestFull);
            int skipBytes = (raw.Length >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF) ? 3 : 0;
            string text;
            try
            {
                text = new UTF8Encoding(false, true).GetString(raw, skipBytes, raw.Length - skipBytes);
            }
            catch (DecoderFallbackException)
            {
                throw new Fail(65, "清单不是合法的 UTF-8 文本");
            }
            object parsed;
            try
            {
                JavaScriptSerializer js = new JavaScriptSerializer();
                js.MaxJsonLength = int.MaxValue;
                parsed = js.DeserializeObject(text);
            }
            catch (ArgumentException ex)
            {
                throw new Fail(65, "清单不是合法 JSON: " + ex.Message);
            }
            catch (InvalidOperationException ex)
            {
                throw new Fail(65, "清单超出 JSON 解析限制: " + ex.Message);
            }

            IDictionary root = AsDict(parsed);
            if (root == null) throw new Fail(65, "清单顶层不是 JSON 对象");
            if (GetString(root, "schemaVersion") != "0.1")
                throw new Fail(65, "schemaVersion 必须为 \"0.1\"");
            return root;
        }

        // 只处理模块名与输入文件同名的模块。收集 skip:true 的命名空间（去重、排序）；
        // 同时收集"被 SkipNamespace 正则覆盖、却是 skip:false"的命名空间（放入 reverse）。
        // 字段类型不对时拒绝，不静默跳过。
        private static SortedSet<string> CollectSkipNamespaces(IDictionary root, string inputName, out List<string> reverse)
        {
            SortedSet<string> set = new SortedSet<string>(StringComparer.Ordinal);
            reverse = new List<string>();
            int matched = 0;
            List<object> asms = AsList(Get(root, "assemblies"));
            if (asms == null) throw new Fail(65, "assemblies 不是数组");

            foreach (object a in asms)
            {
                IDictionary asm = AsDict(a);
                if (asm == null) throw new Fail(65, "assemblies 中的条目不是对象");
                List<object> mods = AsList(Get(asm, "modules"));
                if (mods == null) throw new Fail(65, "modules 不是数组");

                foreach (object m in mods)
                {
                    IDictionary mod = AsDict(m);
                    if (mod == null) throw new Fail(65, "modules 中的条目不是对象");
                    string modName = GetString(mod, "name");
                    if (modName == null) throw new Fail(65, "modules 中的条目缺少 name");
                    if (!string.Equals(modName, inputName, StringComparison.OrdinalIgnoreCase)) continue;
                    matched++;

                    List<object> types = AsList(Get(mod, "types"));
                    if (types == null) throw new Fail(65, "types 不是数组");

                    foreach (object t in types)
                    {
                        IDictionary type = AsDict(t);
                        if (type == null) throw new Fail(65, "types 中的条目不是对象");

                        object skipObj = Get(type, "skip");
                        if (!(skipObj is bool)) throw new Fail(65, "types 中的 skip 不是布尔值");
                        bool skip = (bool)skipObj;

                        string ns = GetString(type, "namespace") ?? "";
                        if (ns.Length > 0 && !IsValidNamespace(ns))
                            throw new Fail(65, "命名空间格式不合法: " + Show(ns));

                        if (skip)
                        {
                            if (ns.Length == 0) throw new Fail(65, "skip:true 的类型缺少命名空间");
                            set.Add(ns);
                        }
                        else if (ns.Length > 0 && Regex.IsMatch(ns, SkipRegex))
                        {
                            reverse.Add(ns);
                        }
                    }
                }
            }

            if (matched == 0)
                throw new Fail(65, "清单中没有与输入文件同名的模块（" + inputName + "）。请用当前文件重新运行 1A。");
            return set;
        }

        // 决定点 D：reverse 为"被 SkipNamespace 覆盖、却标为 skip:false"的命名空间；
        // skipNs 为"标为 skip:true、却未被 SkipNamespace 覆盖"的命名空间。两者都拒绝。prefix 用于目录模式标明模块。
        private static void CheckCoverage(string prefix, SortedSet<string> skipNs, List<string> reverse)
        {
            if (reverse.Count > 0)
                throw new Fail(65, prefix + "以下命名空间被 SkipNamespace 规则覆盖，但 1A 标记为 skip:false（1A 与 2A 的定义不一致）: "
                    + string.Join(", ", reverse));

            List<string> uncovered = new List<string>();
            foreach (string ns in skipNs)
            {
                if (!Regex.IsMatch(ns, SkipRegex)) uncovered.Add(ns);
            }
            if (uncovered.Count > 0)
                throw new Fail(65, prefix + "以下 skip:true 命名空间未被 SkipNamespace 规则覆盖（1A 与 2A 的定义不一致）: "
                    + string.Join(", ", uncovered));
        }

        // topComment：文件级注释的文字（已做 SafeComment；null 表示不写）。mods 中每个 Module 可带自己的注释。
        private static XDocument BuildConfig(string inputDir, string protectedDir, List<ModuleSpec> mods, string topComment)
        {
            XElement obf = new XElement("Obfuscator");

            if (topComment != null) obf.Add(new XComment(" " + topComment + " "));

            obf.Add(new XElement("Var", new XAttribute("name", "InPath"), new XAttribute("value", inputDir)));
            obf.Add(new XElement("Var", new XAttribute("name", "OutPath"), new XAttribute("value", protectedDir)));
            obf.Add(new XElement("Var", new XAttribute("name", "KeepPublicApi"), new XAttribute("value", "true")));
            obf.Add(new XElement("Var", new XAttribute("name", "HidePrivateApi"), new XAttribute("value", "true")));

            foreach (ModuleSpec m in mods)
            {
                if (m.Comment != null) obf.Add(new XComment(" " + m.Comment + " "));
                XElement module = new XElement("Module", new XAttribute("file", m.File));
                module.Add(new XElement("SkipNamespace", new XAttribute("rx", SkipRegex)));
                obf.Add(module);
            }

            return new XDocument(new XDeclaration("1.0", "utf-8", null), obf);
        }

        // 先写临时文件，再替换目标文件。配置目录不存在时直接报写入失败（不替用户创建目录）。
        private static void WriteAtomically(XDocument doc, string configFull)
        {
            string dir = Path.GetDirectoryName(configFull);
            if (!Directory.Exists(dir)) throw new Fail(73, "配置输出目录不存在: " + dir);

            string tmp = configFull + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                XmlWriterSettings settings = new XmlWriterSettings();
                settings.Encoding = new UTF8Encoding(false);
                settings.Indent = true;
                settings.IndentChars = "  ";
                using (XmlWriter w = XmlWriter.Create(tmp, settings))
                {
                    doc.Save(w);
                }
                if (File.Exists(configFull)) File.Replace(tmp, configFull, null);
                else File.Move(tmp, configFull);
            }
            catch (IOException ex)
            {
                CleanTmp(tmp);
                throw new Fail(73, "写入失败: " + ex.Message);
            }
            catch (UnauthorizedAccessException ex)
            {
                CleanTmp(tmp);
                throw new Fail(73, "没有写入权限: " + ex.Message);
            }
        }

        private static void CleanTmp(string tmp)
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
        }

        // 目录模式：列出目录顶层的 *.dll 文件名，按序数排序。
        // Windows 的 "*.dll" 也会匹配扩展名以 dll 开头的文件（如 x.dllx），所以再按扩展名精确过滤。
        private static List<string> ListTopLevelDlls(string dirFull)
        {
            List<string> names = new List<string>();
            foreach (string p in Directory.GetFiles(dirFull, "*.dll", SearchOption.TopDirectoryOnly))
            {
                string n = Path.GetFileName(p);
                if (string.Equals(Path.GetExtension(n), ".dll", StringComparison.OrdinalIgnoreCase)) names.Add(n);
            }
            names.Sort(StringComparer.Ordinal);
            return names;
        }

        // --exclude 的文件名模式：* 匹配任意长度，? 匹配一个字符，整个文件名必须匹配，不区分大小写。
        private static bool GlobMatch(string pattern, string name)
        {
            StringBuilder re = new StringBuilder("^");
            foreach (char c in pattern)
            {
                if (c == '*') re.Append(".*");
                else if (c == '?') re.Append(".");
                else re.Append(Regex.Escape(c.ToString()));
            }
            re.Append("\\z");
            return Regex.IsMatch(name, re.ToString(), RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        }

        private static bool MatchesAny(List<string> patterns, string name)
        {
            foreach (string p in patterns)
            {
                if (GlobMatch(p, name)) return true;
            }
            return false;
        }

        // 运行外部工具并返回退出码。标准输出与标准错误合并到 output（仅在失败时显示）。
        private static int RunTool(string exe, string arguments, out string output)
        {
            StringBuilder sb = new StringBuilder();
            ProcessStartInfo psi = new ProcessStartInfo(exe, arguments);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = Encoding.UTF8;
            psi.StandardErrorEncoding = Encoding.UTF8;
            using (Process p = new Process())
            {
                p.StartInfo = psi;
                DataReceivedEventHandler collect = delegate(object sender, DataReceivedEventArgs e)
                {
                    if (e.Data == null) return;
                    lock (sb) { sb.AppendLine(e.Data); }
                };
                p.OutputDataReceived += collect;
                p.ErrorDataReceived += collect;
                p.Start();
                p.BeginOutputReadLine();
                p.BeginErrorReadLine();
                p.WaitForExit();
                output = sb.ToString();
                return p.ExitCode;
            }
        }

        // 参数含空格、中文或 & 时加引号；路径里不可能出现双引号（Windows 文件名的限制）。
        private static string Quote(string s)
        {
            return "\"" + s + "\"";
        }

        private static string ShortOutput(string s)
        {
            string t = s.Trim();
            return t.Length > MaxToolOutputChars ? t.Substring(0, MaxToolOutputChars) + "..." : t;
        }

        // 跳过原因用的单行文本：所有空白（含换行）压成一个空格，最多 MaxReasonChars 个字符。
        private static string OneLine(string s)
        {
            string t = Regex.Replace(s, @"\s+", " ").Trim();
            return t.Length > MaxReasonChars ? t.Substring(0, MaxReasonChars) + "..." : t;
        }

        // 绝对路径：带盘符（C:\ 或 C:/），或 UNC（\\server\share）。
        // 只以单个 \ 或 / 开头的路径没有盘符，会被解析到当前盘，不是绝对路径，拒绝。
        private static bool IsAbsolutePath(string p)
        {
            if (p.Length >= 3 && char.IsLetter(p[0]) && p[1] == ':' && (p[2] == '\\' || p[2] == '/')) return true;
            if (p.Length >= 2 && (p[0] == '\\' || p[0] == '/') && (p[1] == '\\' || p[1] == '/')) return true;
            return false;
        }

        // 目录内判断（不区分大小写）：path 位于 dir 之内，不包括 dir 本身。
        private static bool IsInsideDir(string path, string dir)
        {
            string d = dir.EndsWith("\\", StringComparison.Ordinal) ? dir : dir + "\\";
            return path.StartsWith(d, StringComparison.OrdinalIgnoreCase);
        }

        // 命名空间格式：不得含控制字符（含换行）、不得以点开头或结尾、不得含连续的点，并且是合法的 XML 文本。
        private static bool IsValidNamespace(string s)
        {
            if (s.StartsWith(".", StringComparison.Ordinal) || s.EndsWith(".", StringComparison.Ordinal)) return false;
            if (s.IndexOf("..", StringComparison.Ordinal) >= 0) return false;
            foreach (char c in s)
            {
                if (c < 0x20 || c == 0x7F) return false;
            }
            return IsValidXmlText(s);
        }

        // 错误消息里把换行、制表符等显示成可见的转义形式。
        private static string Show(string s)
        {
            return s.Replace("\r", "\\r").Replace("\n", "\\n").Replace("\t", "\\t");
        }

        // XML 注释里不能出现 "--"，也不能以 "-" 结尾。
        private static string SafeComment(string s)
        {
            while (s.IndexOf("--", StringComparison.Ordinal) >= 0) s = s.Replace("--", "- -");
            if (s.EndsWith("-", StringComparison.Ordinal)) s += " ";
            return s;
        }

        // XML 1.0 允许的字符（代理项成对出现时有效）。
        private static bool IsValidXmlText(string s)
        {
            foreach (char c in s)
            {
                bool ok = c == 0x9 || c == 0xA || c == 0xD
                    || (c >= 0x20 && c <= 0xD7FF)
                    || (c >= 0xD800 && c <= 0xDFFF)
                    || (c >= 0xE000 && c <= 0xFFFD);
                if (!ok) return false;
            }
            return true;
        }

        // JavaScriptSerializer 返回的数组类型不是固定的 object[]，所以按"可枚举、非字符串、非字典"判断。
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
            return d.Contains(key) ? d[key] : null;
        }

        private static string GetString(IDictionary d, string key)
        {
            return Get(d, key) as string;
        }
    }
}
