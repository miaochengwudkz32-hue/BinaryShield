using System;
using System.IO;

// NEGATIVE CONTROL ONLY. This is not module_4a. It copies the input DLL to the output folder and
// writes nothing else (no report, no runtime, no runtime config, no rewriting).
// Running the benchmark with -Tool <this exe> must produce FAIL for every check that needs a real
// rewrite or report. That proves the checks cannot pass on a do-nothing tool (same idea as the
// pass-through control in Module 3A).
internal static class PassThrough
{
    private static int Main(string[] args)
    {
        if (args.Length < 3)
        {
            return 64;
        }
        string dest = Path.Combine(args[2], Path.GetFileName(args[0]));
        if (File.Exists(dest))
        {
            return 73;
        }
        File.Copy(args[0], dest);
        return 0;
    }
}
