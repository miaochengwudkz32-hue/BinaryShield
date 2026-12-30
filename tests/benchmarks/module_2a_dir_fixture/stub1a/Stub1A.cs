using System;
using System.Diagnostics;
using System.IO;
using System.Text;

// Test stub standing in for module_1a.exe (directory benchmark, 2026-12-20).
//   Crash.dll       -> exit -532462766 (0xE0434352), like the real 1A crash on SAMPLE.SqlWorkbench.dll; no manifest
//   Broken.dll      -> exit 70
//   NoManifest.dll  -> exit 0 without writing a manifest
//   Mismatch.dll    -> writes a manifest with one skip:true namespace that the Avalonia rule does not cover
//   any other file  -> runs module_1a_real.exe from this stub's folder (the real Module 1A), if it exists
// If the environment variable BS_STUB_LOG is set, every call appends the file name to that file.
public static class Stub1A
{
    public static int Main(string[] args)
    {
        if (args.Length != 2) return 64;
        string name = Path.GetFileName(args[0]);

        string log = Environment.GetEnvironmentVariable("BS_STUB_LOG");
        if (!string.IsNullOrEmpty(log)) File.AppendAllText(log, name + "\n", new UTF8Encoding(false));

        if (Same(name, "Crash.dll")) return -532462766;
        if (Same(name, "Broken.dll")) return 70;
        if (Same(name, "NoManifest.dll")) return 0;
        if (Same(name, "Mismatch.dll")) return WriteMismatch(name, args);

        string real = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "module_1a_real.exe");
        if (!File.Exists(real)) return 70;
        ProcessStartInfo psi = new ProcessStartInfo(real, Quote(args[0]) + " " + Quote(args[1]));
        psi.UseShellExecute = false;
        using (Process p = Process.Start(psi))
        {
            p.WaitForExit();
            return p.ExitCode;
        }
    }

    private static int WriteMismatch(string name, string[] args)
    {
        string path = Path.GetFullPath(args[0]).Replace("\\", "/");
        string json =
            "{\"tool\":\"BinaryShield\",\"module\":\"1a\",\"schemaVersion\":\"0.1\"," +
            "\"input\":{\"path\":\"" + path + "\",\"fileName\":\"" + name + "\"," +
            "\"sha256\":\"0000000000000000000000000000000000000000000000000000000000000000\"," +
            "\"isManaged\":true,\"targetFramework\":\".NETCoreApp,Version=v8.0\"}," +
            "\"assemblies\":[{\"fullName\":\"Mismatch, Version=1.0.0.0\",\"modules\":[{\"name\":\"" + name + "\"," +
            "\"types\":[{\"namespace\":\"AvaloniaApp\",\"name\":\"Oops\",\"fullName\":\"AvaloniaApp.Oops\",\"isNested\":false,\"skip\":true,\"methods\":[]}]}]}]," +
            "\"summary\":{\"typeCount\":1,\"methodCount\":0,\"stringLiteralCount\":0,\"skippedTypeCount\":1}}";
        File.WriteAllText(args[1], json, new UTF8Encoding(false));
        return 0;
    }

    private static bool Same(string a, string b)
    {
        return string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
    }

    private static string Quote(string s)
    {
        return "\"" + s + "\"";
    }
}
