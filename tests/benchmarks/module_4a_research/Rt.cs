using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

using System.Reflection.PortableExecutable;
using System.Reflection.Metadata;
using AsmResolver.DotNet;
using System.Reflection;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Linq;

public static class Rt
{
    public sealed class Shape
    {
        public int Types, Methods, WithBody;
        public long IlBytes;
    }

    public static Shape Read(string path)
    {
        using (var fs = File.OpenRead(path))
        using (var pe = new PEReader(fs))
        {
            var md = pe.GetMetadataReader();
            var s = new Shape { Types = md.TypeDefinitions.Count, Methods = md.MethodDefinitions.Count };
            foreach (var h in md.MethodDefinitions)
            {
                var m = md.GetMethodDefinition(h);
                if (m.RelativeVirtualAddress != 0)
                {
                    s.WithBody++;
                    s.IlBytes += pe.GetMethodBody(m.RelativeVirtualAddress).GetILBytes().Length;
                }
            }
            return s;
        }
    }

    public static bool IsManaged(string path)
    {
        try
        {
            using (var fs = File.OpenRead(path))
            using (var pe = new PEReader(fs))
            {
                return pe.PEHeaders.CorHeader != null;
            }
        }
        catch (Exception) { return false; }
    }

    static string TargetFramework(AsmResolver.DotNet.ModuleDefinition module)
    {
        var attr = module.Assembly.CustomAttributes
            .FirstOrDefault(a => a.Constructor != null && a.Constructor.DeclaringType != null
                && a.Constructor.DeclaringType.FullName == "System.Runtime.Versioning.TargetFrameworkAttribute");
        if (attr == null) return "(no TargetFrameworkAttribute)";
        return attr.Signature.FixedArguments[0].Element.ToString();
    }

    public static int RoundTripOne(string inPath, string outPath)
    {
        var module = AsmResolver.DotNet.ModuleDefinition.FromFile(inPath);
        Console.WriteLine("TargetFramework: " + TargetFramework(module));
        module.Write(outPath);
        var a = Read(inPath);
        var b = Read(outPath);
        Console.WriteLine("in : types=" + a.Types + " methods=" + a.Methods + " withBody=" + a.WithBody + " ilBytes=" + a.IlBytes);
        Console.WriteLine("out: types=" + b.Types + " methods=" + b.Methods + " withBody=" + b.WithBody + " ilBytes=" + b.IlBytes);
        bool same = a.Types == b.Types && a.Methods == b.Methods && a.WithBody == b.WithBody;
        Console.WriteLine("structure " + (same ? "SAME" : "DIFF"));
        return same ? 0 : 1;
    }

    static void Note(Dictionary<string, int> d, string key)
    {
        int n; d.TryGetValue(key, out n); d[key] = n + 1;
    }

    static string FirstLine(string s)
    {
        if (s == null) return "";
        var i = s.IndexOfAny(new[] { '\r', '\n' });
        return i < 0 ? s : s.Substring(0, i);
    }

    public static int Scan(string root, string outDir)
    {
        Directory.CreateDirectory(outDir);
        var files = Directory.GetFiles(root, "*.dll", SearchOption.AllDirectories).OrderBy(f => f).ToList();
        int ok = 0, fail = 0, diff = 0, native = 0, tfmSeen = 0;
        var tfms = new Dictionary<string, int>();
        var errors = new Dictionary<string, int>();
        int i = 0;
        foreach (var f in files)
        {
            i++;
            if (!IsManaged(f)) { native++; continue; }
            string rel = f.Substring(root.Length).TrimStart('\\', '/').Replace('\\', '_').Replace('/', '_');
            string outPath = Path.Combine(outDir, rel);
            try
            {
                var module = AsmResolver.DotNet.ModuleDefinition.FromFile(f);
                string tfm = TargetFramework(module);
                Note(tfms, tfm);
                if (tfm.IndexOf("v8.0", StringComparison.Ordinal) < 0) Console.WriteLine("  not net8 attr: " + tfm + "  " + f);
                tfmSeen++;
                module.Write(outPath);
                var a = Read(f);
                var b = Read(outPath);
                if (a.Types == b.Types && a.Methods == b.Methods && a.WithBody == b.WithBody) ok++;
                else { diff++; Note(errors, "structure differs"); }
            }
            catch (Exception ex)
            {
                fail++;
                Note(errors, ex.GetType().Name + ": " + FirstLine(ex.Message));
            }
        }
        Console.WriteLine("files=" + files.Count + " native/unmanaged=" + native + " managed=" + tfmSeen
            + " roundtripOK=" + ok + " structDiff=" + diff + " failed=" + fail);
        Console.WriteLine("TargetFramework counts:");
        foreach (var kv in tfms.OrderByDescending(k => k.Value)) Console.WriteLine("  " + kv.Value + "x " + kv.Key);
        Console.WriteLine("errors:");
        foreach (var kv in errors.OrderByDescending(k => k.Value)) Console.WriteLine("  " + kv.Value + "x " + kv.Key);
        return 0;
    }
}

public static class IlCmp
{
    public static int Run(string aPath, string bPath)
    {
        using (var fa = File.OpenRead(aPath))
        using (var fb = File.OpenRead(bPath))
        using (var pa = new PEReader(fa))
        using (var pb = new PEReader(fb))
        {
            var ma = pa.GetMetadataReader();
            var mb = pb.GetMetadataReader();
            var ha = ma.MethodDefinitions.ToList();
            var hb = mb.MethodDefinitions.ToList();
            int same = 0, diffIl = 0, diffEh = 0, withBody = 0, nameMismatch = 0;
            int showed = 0;
            if (ha.Count != hb.Count) { Console.WriteLine("method count differs"); return 1; }
            for (int i = 0; i < ha.Count; i++)
            {
                var da = ma.GetMethodDefinition(ha[i]);
                var db = mb.GetMethodDefinition(hb[i]);
                if (ma.GetString(da.Name) != mb.GetString(db.Name)) { nameMismatch++; continue; }
                if (da.RelativeVirtualAddress == 0 && db.RelativeVirtualAddress == 0) continue;
                withBody++;
                var bodyA = pa.GetMethodBody(da.RelativeVirtualAddress);
                var bodyB = pb.GetMethodBody(db.RelativeVirtualAddress);
                var ilA = bodyA.GetILBytes();
                var ilB = bodyB.GetILBytes();
                bool ilEq = ilA.SequenceEqual(ilB);
                if (ilEq) same++; else
                {
                    diffIl++;
                    if (showed < 5) { Console.WriteLine("  IL differs: " + ma.GetString(da.Name) + " in=" + ilA.Length + " out=" + ilB.Length); showed++; }
                }
                if (bodyA.MaxStack != bodyB.MaxStack) diffEh++;
            }
            Console.WriteLine("methods=" + ha.Count + " withBody=" + withBody + " ilIdentical=" + same + " ilDiffers=" + diffIl
                + " ehCountDiffers=" + diffEh + " nameMismatch=" + nameMismatch);
            return 0;
        }
    }
}

public static class IlDiff
{
    static readonly System.Collections.Generic.Dictionary<ushort, System.Reflection.Emit.OpCode> Ops = Build();

    static System.Collections.Generic.Dictionary<ushort, System.Reflection.Emit.OpCode> Build()
    {
        var d = new System.Collections.Generic.Dictionary<ushort, System.Reflection.Emit.OpCode>();
        foreach (var f in typeof(System.Reflection.Emit.OpCodes).GetFields(BindingFlags.Public | BindingFlags.Static))
        {
            var oc = (System.Reflection.Emit.OpCode)f.GetValue(null);
            d[(ushort)oc.Value] = oc;
        }
        return d;
    }

    // Returns (opcode, operand offset, operand length, isToken) for each instruction.
    public static System.Collections.Generic.List<(ushort op, int start, int len, bool token)> Decode(byte[] il)
    {
        var list = new System.Collections.Generic.List<(ushort, int, int, bool)>();
        int i = 0;
        while (i < il.Length)
        {
            ushort key = il[i] == 0xFE ? (ushort)(0xFE00 | il[i + 1]) : il[i];
            int start = i;
            i += key > 0xFF ? 2 : 1;
            var oc = Ops[key];
            int len; bool tok = false;
            switch (oc.OperandType)
            {
                case System.Reflection.Emit.OperandType.InlineNone: len = 0; break;
                case System.Reflection.Emit.OperandType.ShortInlineBrTarget:
                case System.Reflection.Emit.OperandType.ShortInlineI:
                case System.Reflection.Emit.OperandType.ShortInlineVar: len = 1; break;
                case System.Reflection.Emit.OperandType.InlineVar: len = 2; break;
                case System.Reflection.Emit.OperandType.InlineI8:
                case System.Reflection.Emit.OperandType.InlineR: len = 8; break;
                case System.Reflection.Emit.OperandType.InlineSwitch:
                    int n = BitConverter.ToInt32(il, i); len = 4 + 4 * n; break;
                case System.Reflection.Emit.OperandType.InlineMethod:
                case System.Reflection.Emit.OperandType.InlineField:
                case System.Reflection.Emit.OperandType.InlineType:
                case System.Reflection.Emit.OperandType.InlineTok:
                case System.Reflection.Emit.OperandType.InlineSig:
                case System.Reflection.Emit.OperandType.InlineString:
                    len = 4; tok = true; break;
                default: len = 4; break; // InlineI, InlineBrTarget, ShortInlineR is 4 too (handled below)
            }
            if (oc.OperandType == System.Reflection.Emit.OperandType.ShortInlineR) len = 4;
            list.Add((key, start, len, tok));
            i += len;
        }
        return list;
    }

    public static int Run(string aPath, string bPath)
    {
        var a = Methods(aPath); var b = Methods(bPath);
        int bodies = 0, identical = 0, tokenOnly = 0, otherDiff = 0, layout = 0;
        for (int m = 0; m < a.Count && m < b.Count; m++)
        {
            if (a[m] == null || b[m] == null) continue;
            bodies++;
            var ia = a[m]; var ib = b[m];
            if (ia.SequenceEqual(ib)) { identical++; continue; }
            var da = Decode(ia); var db = Decode(ib);
            if (da.Count != db.Count) { layout++; continue; }
            bool other = false;
            for (int k = 0; k < da.Count; k++)
            {
                if (da[k].op != db[k].op || da[k].len != db[k].len) { other = true; break; }
                for (int j = 0; j < da[k].len; j++)
                {
                    if (ia[da[k].start + 1 + j - (da[k].op > 0xFF ? 0 : 0) ] != ib[db[k].start + 1 + j]) { if (!da[k].token) { other = true; } }
                }
                if (other) break;
            }
            if (other) otherDiff++; else tokenOnly++;
        }
        Console.WriteLine("bodies=" + bodies + " identical=" + identical + " tokenOperandOnlyDiff=" + tokenOnly
            + " otherDiff=" + otherDiff + " layoutDiff=" + layout);
        return 0;
    }

    public static System.Collections.Generic.List<byte[]> Methods(string path)
    {
        var res = new System.Collections.Generic.List<byte[]>();
        using (var fs = File.OpenRead(path))
        using (var pe = new PEReader(fs))
        {
            var md = pe.GetMetadataReader();
            foreach (var h in md.MethodDefinitions)
            {
                var m = md.GetMethodDefinition(h);
                res.Add(m.RelativeVirtualAddress == 0 ? null : pe.GetMethodBody(m.RelativeVirtualAddress).GetILBytes());
            }
        }
        return res;
    }
}

public static class TokDiff
{
    public static int Run(string aPath, string bPath)
    {
        var a = IlDiff.Methods(aPath); var b = IlDiff.Methods(bPath);
        var kinds = new System.Collections.Generic.Dictionary<string, int>();
        var same = new System.Collections.Generic.Dictionary<string, int>();
        int shown = 0;
        for (int m = 0; m < a.Count; m++)
        {
            if (a[m] == null || b[m] == null) continue;
            var da = IlDiff.Decode(a[m]); var db = IlDiff.Decode(b[m]);
            for (int k = 0; k < da.Count && k < db.Count; k++)
            {
                if (!da[k].token) continue;
                int ta = BitConverter.ToInt32(a[m], da[k].start + 1);
                int tb = BitConverter.ToInt32(b[m], db[k].start + 1);
                string kind = "0x" + ((ta >> 24) & 0xFF).ToString("X2");
                if (ta == tb) { same[kind] = same.ContainsKey(kind) ? same[kind] + 1 : 1; continue; }
                kinds[kind] = kinds.ContainsKey(kind) ? kinds[kind] + 1 : 1;
                if (shown < 8) { Console.WriteLine("  method#" + m + " token in=0x" + ta.ToString("X8") + " out=0x" + tb.ToString("X8")); shown++; }
            }
        }
        Console.WriteLine("changed token operands by table: " + string.Join(", ", kinds.Select(kv => kv.Key + "=" + kv.Value)));
        Console.WriteLine("unchanged token operands by table: " + string.Join(", ", same.Select(kv => kv.Key + "=" + kv.Value)));
        return 0;
    }
}

public static class IlShow
{
    public static int Run(string aPath, string bPath, int maxBodies)
    {
        var a = IlDiff.Methods(aPath); var b = IlDiff.Methods(bPath);
        int shown = 0;
        var names = new System.Collections.Generic.Dictionary<ushort, string>();
        foreach (var f in typeof(System.Reflection.Emit.OpCodes).GetFields(BindingFlags.Public | BindingFlags.Static))
        {
            var oc = (System.Reflection.Emit.OpCode)f.GetValue(null);
            names[(ushort)oc.Value] = oc.Name;
        }
        for (int m = 0; m < a.Count && shown < maxBodies; m++)
        {
            if (a[m] == null || b[m] == null) continue;
            if (a[m].SequenceEqual(b[m])) continue;
            var da = IlDiff.Decode(a[m]); var db = IlDiff.Decode(b[m]);
            if (da.Count == db.Count) continue;
            shown++;
            Console.WriteLine("method#" + m + " in: " + a[m].Length + " bytes, " + da.Count + " instr; out: " + b[m].Length + " bytes, " + db.Count + " instr");
            var sa = new System.Text.StringBuilder(); var sb = new System.Text.StringBuilder();
            for (int k = 0; k < da.Count && k < 16; k++) sa.Append(names[da[k].op] + "/" + da[k].len + " ");
            for (int k = 0; k < db.Count && k < 16; k++) sb.Append(names[db[k].op] + "/" + db[k].len + " ");
            Console.WriteLine("  in : " + sa);
            Console.WriteLine("  out: " + sb);
        }
        return 0;
    }
}

public static class IlByName
{
    static string TypeName(MetadataReader md, TypeDefinitionHandle h)
    {
        var td = md.GetTypeDefinition(h);
        string name = md.GetString(td.Name);
        string ns = md.GetString(td.Namespace);
        var outer = td.GetDeclaringType();
        if (!outer.IsNil) return TypeName(md, outer) + "/" + name;
        return ns.Length == 0 ? name : ns + "." + name;
    }

    // Key = declaring type + method name; values in row order (overloads keep relative order).
    public static System.Collections.Generic.Dictionary<string, System.Collections.Generic.List<byte[]>> Load(string path)
    {
        var d = new System.Collections.Generic.Dictionary<string, System.Collections.Generic.List<byte[]>>();
        using (var fs = File.OpenRead(path))
        using (var pe = new PEReader(fs))
        {
            var md = pe.GetMetadataReader();
            foreach (var th in md.TypeDefinitions)
            {
                string tn = TypeName(md, th);
                foreach (var mh in md.GetTypeDefinition(th).GetMethods())
                {
                    var m = md.GetMethodDefinition(mh);
                    string key = tn + "::" + md.GetString(m.Name);
                    byte[] il = m.RelativeVirtualAddress == 0 ? null : pe.GetMethodBody(m.RelativeVirtualAddress).GetILBytes();
                    if (!d.ContainsKey(key)) d[key] = new System.Collections.Generic.List<byte[]>();
                    d[key].Add(il);
                }
            }
        }
        return d;
    }

    public static int Run(string aPath, string bPath)
    {
        var a = Load(aPath); var b = Load(bPath);
        int bodies = 0, identical = 0, tokenOnly = 0, other = 0, layout = 0, missing = 0;
        foreach (var kv in a)
        {
            if (!b.ContainsKey(kv.Key)) { missing++; continue; }
            var lb = b[kv.Key];
            for (int i = 0; i < kv.Value.Count && i < lb.Count; i++)
            {
                var ia = kv.Value[i]; var ib = lb[i];
                if (ia == null || ib == null) { if (ia != ib) other++; continue; }
                bodies++;
                if (ia.SequenceEqual(ib)) { identical++; continue; }
                var da = IlDiff.Decode(ia); var db = IlDiff.Decode(ib);
                if (da.Count != db.Count) { layout++; continue; }
                bool isOther = false;
                for (int k = 0; k < da.Count && !isOther; k++)
                {
                    if (da[k].op != db[k].op || da[k].len != db[k].len) { isOther = true; break; }
                    if (da[k].token) continue;
                    for (int j = 0; j < da[k].len; j++)
                        if (ia[da[k].start + 1 + j] != ib[db[k].start + 1 + j]) { isOther = true; break; }
                }
                if (isOther) other++; else tokenOnly++;
            }
        }
        Console.WriteLine("bodies=" + bodies + " identical=" + identical + " tokenOperandOnlyDiff=" + tokenOnly
            + " otherDiff=" + other + " layoutDiff=" + layout + " missingKeys=" + missing);
        return 0;
    }
}
