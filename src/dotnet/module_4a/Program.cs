using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using AsmResolver.DotNet;
using BsVm.Format;

namespace BsVm.Rewriter
{
    /// One method of the input, in a fixed enumeration order (top-level types, then nested types, each in metadata order).
    internal sealed class MethodEntry
    {
        public int Index;
        public TypeDefinition Type;
        public MethodDefinition Method;
        public string TypeName;     // TypeDefinition.FullName, as vm.json uses it
        public string MethodName;   // MethodDefinition.Name
    }

    internal static class Analysis
    {
        public static List<MethodEntry> Enumerate(ModuleDefinition mod)
        {
            List<MethodEntry> list = new List<MethodEntry>();
            foreach (TypeDefinition t in mod.TopLevelTypes) Visit(t, list);
            return list;
        }

        private static void Visit(TypeDefinition t, List<MethodEntry> list)
        {
            foreach (MethodDefinition m in t.Methods)
            {
                list.Add(new MethodEntry
                {
                    Index = list.Count,
                    Type = t,
                    Method = m,
                    TypeName = t.FullName,
                    MethodName = m.Name.ToString(),
                });
            }
            foreach (TypeDefinition nt in t.NestedTypes) Visit(nt, list);
        }
    }

    internal sealed class ReportRow
    {
        public string Type;
        public string Method;
        public string Status;   // rewritten | eligible | excluded
        public string Reason;   // null unless excluded
    }

    internal static class Program
    {
        public const int ExitOk = 0;
        public const int ExitUsage = 64;
        public const int ExitRefused = 65;
        public const int ExitMissing = 66;
        public const int ExitInternal = 70;
        public const int ExitExists = 73;

        public static int Main(string[] args)
        {
            try
            {
                return Run(args);
            }
            catch (Exception e)
            {
                Console.Error.WriteLine("module_4a: internal error: " + e.Message);
                return ExitInternal;
            }
        }

        private static int Run(string[] args)
        {
            bool reportOnly = false;
            List<string> pos = new List<string>();
            foreach (string a in args)
            {
                if (a == "--report-only") reportOnly = true;
                else pos.Add(a);
            }
            if (pos.Count != 3)
            {
                Console.Error.WriteLine("usage: module_4a.exe <input.dll> <vm.json> <output folder> [--report-only]");
                return ExitUsage;
            }

            string input = Path.GetFullPath(pos[0]);
            string vmPath = Path.GetFullPath(pos[1]);
            string outDir = Path.GetFullPath(pos[2]);
            string inputDir = Path.GetDirectoryName(input);
            if (string.Equals(Path.TrimEndingDirectorySeparator(inputDir), Path.TrimEndingDirectorySeparator(outDir), StringComparison.OrdinalIgnoreCase))
            {
                Console.Error.WriteLine("input and output must be in different folders");
                return ExitUsage;
            }
            if (!File.Exists(input)) { Console.Error.WriteLine("input not found: " + input); return ExitMissing; }
            if (!File.Exists(vmPath)) { Console.Error.WriteLine("vm.json not found: " + vmPath); return ExitMissing; }
            if (!Directory.Exists(outDir)) { Console.Error.WriteLine("output folder does not exist: " + outDir); return ExitExists; }

            string hashIn = Sha256Hex(input);

            ModuleDefinition mod;
            try
            {
                mod = ModuleDefinition.FromFile(input);
            }
            catch (Exception e)
            {
                Console.Error.WriteLine("input is not a readable .NET assembly: " + e.Message);
                return ExitRefused;
            }

            string asmName = mod.Assembly == null ? Path.GetFileNameWithoutExtension(input) : mod.Assembly.Name.ToString();
            // The output keeps the input's file name: the host finds <stem>.runtimeconfig.json and <stem>.deps.json by it.
            string stem = Path.GetFileNameWithoutExtension(input);
            string target = Path.Combine(outDir, stem + ".dll");
            string reportPath = Path.Combine(outDir, "vm-report.json");
            if (reportOnly)
            {
                if (File.Exists(reportPath)) { Console.Error.WriteLine("output exists: " + reportPath); return ExitExists; }
            }
            else
            {
                foreach (string f in new[] { target, Path.Combine(outDir, VmFormat.RuntimeAssemblyName + ".dll"), reportPath })
                {
                    if (File.Exists(f)) { Console.Error.WriteLine("output exists (not overwritten): " + f); return ExitExists; }
                }
            }

            VmConfig cfg;
            try
            {
                cfg = VmConfig.Load(vmPath);
            }
            catch (RuleRefusal e)
            {
                Console.Error.WriteLine("refused: " + e.Message);
                return ExitRefused;
            }

            if (Rules.AvaloniaAssembly.IsMatch(asmName))
            {
                Console.Error.WriteLine("refused: framework assembly " + asmName + " (Avalonia rule, spec 3)");
                return ExitRefused;
            }
            string tfm = Rules.TargetFramework(mod);
            if (!tfm.StartsWith(".NETCoreApp,Version=v8.", StringComparison.Ordinal))
            {
                Console.Error.WriteLine("refused: target framework is '" + tfm + "', .NET 8 is required (spec D3)");
                return ExitRefused;
            }
            // The output adds a holder type and a resource with these names; an input that already has them would clash.
            foreach (TypeDefinition td in mod.GetAllTypes())
            {
                if (td.Name.ToString() == Verify.HolderTypeName)
                {
                    Console.Error.WriteLine("refused: input already has a type named " + Verify.HolderTypeName + " (reserved by module_4a)");
                    return ExitRefused;
                }
            }
            foreach (ManifestResource res in mod.Resources)
            {
                string resName = res.Name is null ? string.Empty : res.Name.ToString();
                if (resName == VmFormat.BlobResourceName)
                {
                    Console.Error.WriteLine("refused: input already has a resource named " + VmFormat.BlobResourceName + " (reserved by module_4a)");
                    return ExitRefused;
                }
            }
            string runtimeConfig = Path.Combine(inputDir, stem + ".runtimeconfig.json");
            if (!File.Exists(runtimeConfig))
            {
                Console.Error.WriteLine("refused: no " + stem + ".runtimeconfig.json next to the input");
                return ExitRefused;
            }

            List<MethodEntry> entries = Analysis.Enumerate(mod);
            List<MethodEntry> selected = new List<MethodEntry>();
            foreach (MethodEntry e in entries)
            {
                if (cfg.Matches(e.TypeName, e.MethodName)) selected.Add(e);
            }
            // A typo in one entry must not be ignored just because another entry matches: every rule must match a method.
            List<string> unmatched = cfg.UnmatchedRules(entries);
            if (unmatched.Count > 0)
            {
                foreach (string u in unmatched) Console.Error.WriteLine("refused: whitelist entry matches no method: " + u);
                return ExitRefused;
            }
            if (selected.Count == 0)
            {
                Console.Error.WriteLine("refused: the whitelist selects no methods (spec D6)");
                return ExitRefused;
            }
            foreach (MethodEntry e in selected)
            {
                if (Rules.IsAvaloniaType(e.Type))
                {
                    Console.Error.WriteLine("refused: whitelist selects an Avalonia type: " + e.TypeName + "::" + e.MethodName + " (hard rule, spec 3)");
                    return ExitRefused;
                }
            }

            HashSet<string> xamlClasses = Compiler.XamlClassNames(mod);

            List<ReportRow> rows = new List<ReportRow>();
            List<int> ok = new List<int>();
            int excluded = 0;
            foreach (MethodEntry e in selected)
            {
                string reason = Compiler.StaticReason(e.Method, xamlClasses);
                if (reason == null)
                {
                    try
                    {
                        Compiler.Compile(e.Method, 0, mod);
                    }
                    catch (MethodRefusal r)
                    {
                        reason = r.Code;
                    }
                }
                ReportRow row = new ReportRow { Type = e.TypeName, Method = e.MethodName };
                if (reason == null)
                {
                    row.Status = reportOnly ? "eligible" : "rewritten";
                    ok.Add(e.Index);
                }
                else
                {
                    row.Status = "excluded";
                    row.Reason = reason;
                    excluded++;
                    Console.Error.WriteLine("excluded: " + e.TypeName + "::" + e.MethodName + " (" + reason + ")");
                }
                rows.Add(row);
            }

            if (reportOnly)
            {
                Report.Write(reportPath, rows);
                Console.WriteLine("report-only: " + rows.Count + " selected, " + (rows.Count - excluded) + " eligible, " + excluded + " excluded");
                return ExitOk;
            }
            if (excluded > 0)
            {
                Console.Error.WriteLine("refused: " + excluded + " selected method(s) are not eligible; nothing written (spec D8)");
                return ExitRefused;
            }

            Builder.Build(input, outDir, stem, target, entries, selected.ConvertAll(e => e.Index).ToArray(), rows, hashIn);
            Console.WriteLine("rewritten " + rows.Count + " method(s) into " + target);
            return ExitOk;
        }

        public static string Sha256Hex(string path)
        {
            using (FileStream fs = File.OpenRead(path))
            {
                byte[] h = SHA256.HashData(fs);
                StringBuilder sb = new StringBuilder();
                foreach (byte b in h) sb.Append(b.ToString("X2"));
                return sb.ToString();
            }
        }
    }
}
