namespace Fixture.A
{
    public static class Greeter
    {
        public static string Greet()
        {
            return SecretKeeperA.Tag + "|" + Fixture.B.Calc.Twice(21).ToString();
        }
    }

    internal static class SecretKeeperA
    {
        // static readonly, not const: Obfuscar hides string literals used in IL (ldstr),
        // but it does not hide the value of a const field (stored in the metadata Constant table).
        internal static readonly string Tag = "A-TAG-9001";
    }
}
