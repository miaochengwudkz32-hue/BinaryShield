using System;
using System.IO;
using System.Linq;
using System.Text;
using AsmResolver.DotNet;
using AsmResolver.DotNet.Code.Cil;
using AsmResolver.PE.DotNet.Cil;

public static class UsExp
{
    static int CountBytes(byte[] hay, byte[] needle)
    {
        int n = 0;
        for (int i = 0; i + needle.Length <= hay.Length; i++)
        {
            bool m = true;
            for (int j = 0; j < needle.Length; j++) { if (hay[i + j] != needle[j]) { m = false; break; } }
            if (m) n++;
        }
        return n;
    }

    static void Report(string label, string path)
    {
        var bytes = File.ReadAllBytes(path);
        // Literals are built at run time so this probe's own #US does not pick them up as constants.
        string uniq = string.Concat("UNIQUE_", "ALPHA_1001");
        string shared = string.Concat("SHARED_", "BETA_1002");
        Console.WriteLine(label + " " + Path.GetFileName(path) + " bytes=" + bytes.Length
            + " UNIQUE utf16=" + CountBytes(bytes, Encoding.Unicode.GetBytes(uniq))
            + " UNIQUE ascii=" + CountBytes(bytes, Encoding.ASCII.GetBytes(uniq))
            + " SHARED utf16=" + CountBytes(bytes, Encoding.Unicode.GetBytes(shared))
            + " SHARED ascii=" + CountBytes(bytes, Encoding.ASCII.GetBytes(shared)));
    }

    public static int Run(string inPath, string outDir)
    {
        Directory.CreateDirectory(outDir);
        Report("in ", inPath);

        var module = ModuleDefinition.FromFile(inPath);
        var type = module.TopLevelTypes.First(t => t.Name == "UsSample");
        var method = type.Methods.First(m => m.Name == "OnlyHere");
        var instrs = method.CilMethodBody.Instructions;
        int idx = -1;
        for (int i = 0; i < instrs.Count; i++)
        {
            if (instrs[i].OpCode == CilOpCodes.Ldstr) { idx = i; break; }
        }
        if (idx < 0) { Console.WriteLine("no ldstr found"); return 70; }
        Console.WriteLine("replacing ldstr at index " + idx + " (operand=" + instrs[idx].Operand + ") with ldnull");
        instrs[idx] = new CilInstruction(CilOpCodes.Ldnull);

        string outPath = Path.Combine(outDir, "us_out.dll");
        module.Write(outPath);
        Report("out", outPath);

        // Control: write the module again with no change, to see whether the writer keeps or drops the entry.
        var control = ModuleDefinition.FromFile(inPath);
        string controlPath = Path.Combine(outDir, "us_control.dll");
        control.Write(controlPath);
        Report("ctl", controlPath);
        return 0;
    }
}
