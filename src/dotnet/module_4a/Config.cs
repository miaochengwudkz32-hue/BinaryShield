using System;
using System.Collections.Generic;
using System.IO;
using System.Text.RegularExpressions;
using System.Text.Json;
using AsmResolver.DotNet;

namespace BsVm.Rewriter
{
    /// Thrown for a rule violation that makes the run exit 65 (spec section 3, 4).
    internal sealed class RuleRefusal : Exception
    {
        public RuleRefusal(string message) : base(message) { }
    }

    /// The explicit whitelist from vm.json (spec D6). Each rule is a type pattern and a method pattern.
    internal sealed class VmConfig
    {
        public readonly List<KeyValuePair<Regex, Regex>> Rules = new List<KeyValuePair<Regex, Regex>>();
        public readonly List<string> RuleTexts = new List<string>();   // "<type> :: <method>" as written in vm.json, same order as Rules

        /// Reads vm.json. Any format problem is a RuleRefusal (exit 65).
        public static VmConfig Load(string path)
        {
            JsonDocument doc;
            try
            {
                doc = JsonDocument.Parse(File.ReadAllText(path));
            }
            catch (Exception e)
            {
                throw new RuleRefusal("vm.json is not valid JSON: " + e.Message);
            }
            using (doc)
            {
                JsonElement root = doc.RootElement;
                if (root.ValueKind != JsonValueKind.Object) throw new RuleRefusal("vm.json root must be an object");
                JsonElement ver;
                if (!root.TryGetProperty("schemaVersion", out ver) || ver.ValueKind != JsonValueKind.String || ver.GetString() != "0.1")
                {
                    throw new RuleRefusal("vm.json schemaVersion must be \"0.1\"");
                }
                JsonElement methods;
                if (!root.TryGetProperty("methods", out methods) || methods.ValueKind != JsonValueKind.Array)
                {
                    throw new RuleRefusal("vm.json needs a \"methods\" array");
                }
                VmConfig cfg = new VmConfig();
                foreach (JsonElement item in methods.EnumerateArray())
                {
                    JsonElement t, m;
                    if (item.ValueKind != JsonValueKind.Object
                        || !item.TryGetProperty("type", out t) || t.ValueKind != JsonValueKind.String
                        || !item.TryGetProperty("method", out m) || m.ValueKind != JsonValueKind.String)
                    {
                        throw new RuleRefusal("vm.json entries need string \"type\" and \"method\"");
                    }
                    string tp = t.GetString();
                    string mp = m.GetString();
                    if (string.IsNullOrEmpty(tp) || string.IsNullOrEmpty(mp)) throw new RuleRefusal("vm.json entry is empty");
                    // 1A 写嵌套类型为 Outer/Inner，AsmResolver 的 FullName 为 Outer+Inner。两种写法等价（spec 3）。
                    cfg.Rules.Add(new KeyValuePair<Regex, Regex>(Wildcard(tp.Replace('/', '+')), Wildcard(mp)));
                    cfg.RuleTexts.Add(tp + " :: " + mp);
                }
                return cfg;
            }
        }

        /// `*` matches any run of characters, `?` one character; everything else is literal.
        public static Regex Wildcard(string pattern)
        {
            string body = Regex.Escape(pattern).Replace("\\*", ".*").Replace("\\?", ".");
            return new Regex("^" + body + "$", RegexOptions.CultureInvariant);
        }

        public bool Matches(string typeName, string methodName)
        {
            foreach (KeyValuePair<Regex, Regex> r in Rules)
            {
                if (r.Key.IsMatch(typeName) && r.Value.IsMatch(methodName)) return true;
            }
            return false;
        }

        /// Rules (as written in vm.json) that match none of the given methods. Every rule must match at least one method.
        public List<string> UnmatchedRules(List<MethodEntry> entries)
        {
            List<string> unmatched = new List<string>();
            for (int i = 0; i < Rules.Count; i++)
            {
                bool matched = false;
                foreach (MethodEntry e in entries)
                {
                    if (Rules[i].Key.IsMatch(e.TypeName) && Rules[i].Value.IsMatch(e.MethodName)) { matched = true; break; }
                }
                if (!matched) unmatched.Add(RuleTexts[i]);
            }
            return unmatched;
        }
    }

    internal static class Rules
    {
        // Spec section 3 and CLAUDE.md "Avalonia rule". The same expression as Module 2A, with \z.
        public static readonly Regex AvaloniaNamespace = new Regex(@"^(Avalonia|CompiledAvaloniaXaml)(\..*)?\z", RegexOptions.CultureInvariant);
        public static readonly Regex AvaloniaAssembly = new Regex(@"^Avalonia(\..*)?$", RegexOptions.CultureInvariant);

        /// Namespace of a type; for nested types, the namespace of the outermost declaring type.
        public static string TopNamespace(TypeDefinition t)
        {
            TypeDefinition cur = t;
            while (cur.DeclaringType != null) cur = cur.DeclaringType;
            return cur.Namespace is null ? string.Empty : cur.Namespace.Value;
        }

        public static bool IsAvaloniaType(TypeDefinition t)
        {
            return AvaloniaNamespace.IsMatch(TopNamespace(t));
        }

        /// Target framework from the assembly's TargetFrameworkAttribute ("" if absent).
        public static string TargetFramework(ModuleDefinition mod)
        {
            if (mod.Assembly == null) return string.Empty;
            foreach (AsmResolver.DotNet.CustomAttribute a in mod.Assembly.CustomAttributes)
            {
                TypeDefinition dt = a.Constructor == null ? null : a.Constructor.DeclaringType as TypeDefinition;
                string full = a.Constructor == null || a.Constructor.DeclaringType == null ? string.Empty : a.Constructor.DeclaringType.FullName;
                if (full != "System.Runtime.Versioning.TargetFrameworkAttribute") continue;
                if (a.Signature == null || a.Signature.FixedArguments.Count == 0) return string.Empty;
                object v = a.Signature.FixedArguments[0].Element;
                return v == null ? string.Empty : v.ToString();
            }
            return string.Empty;
        }
    }
}
