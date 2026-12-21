using System;

public static class Program
{
    public static int Main(string[] args)
    {
        if (args.Length == 0) { Console.Error.WriteLine("usage: rt <in> <out> | scan <dir> <outDir> | us <in> <outDir> | dyn"); return 64; }
        switch (args[0])
        {
            case "rt": return Rt.RoundTripOne(args[1], args[2]);
            case "scan": return Rt.Scan(args[1], args[2]);
            case "us": return UsExp.Run(args[1], args[2]);
            case "dyn": return DynExp.Run();
            case "box": return BoxCheck.Run() == 0 ? 0 : 1;
            case "ilcmp": return IlCmp.Run(args[1], args[2]);
            case "ildiff": return IlDiff.Run(args[1], args[2]);
            case "tokdiff": return TokDiff.Run(args[1], args[2]);
            case "ilshow": return IlShow.Run(args[1], args[2], int.Parse(args[3]));
            case "ilname": return IlByName.Run(args[1], args[2]);
        }
        return 64;
    }
}

// Literals used only by the #US experiment (see UsExp). Not referenced elsewhere.
public static class UsSample
{
    public static string OnlyHere() { return "UNIQUE_ALPHA_1001"; }
    public static string Shared() { return "SHARED_BETA_1002"; }
    public static string Other() { return "SHARED_BETA_1002"; }
}
