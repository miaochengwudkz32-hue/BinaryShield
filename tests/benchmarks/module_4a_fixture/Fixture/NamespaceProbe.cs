// Types in the reserved namespaces. The Avalonia rule (spec section 3) must refuse a selection of these
// (A9, A10). They are never called. The names only matter as type names; no Avalonia package is referenced.

namespace Avalonia.Probe
{
    public static class AvaloniaProbe
    {
        public static int Run()
        {
            return 1;
        }
    }
}

namespace CompiledAvaloniaXaml.Sub
{
    public static class XamlProbe
    {
        public static int Run()
        {
            return 2;
        }
    }
}
