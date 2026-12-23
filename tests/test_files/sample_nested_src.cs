// Module 1A test sample (nested types) -- compiled with csc by tests/benchmarks/test_module_1a.ps1
// into a temporary folder (group N, added 2026-12-23).
//
// A nested type has no namespace of its own in the metadata, so 1A must take the namespace of its
// outermost type (as .NET's Type.Namespace does) and apply the Avalonia rule to that namespace.
//   - nested in Avalonia.Fake.Shell (namespace "Avalonia.*")         -> skip:true,  namespace "Avalonia.Fake"
//   - nested two levels deep, Avalonia.Fake.Shell.Hidden.Deeper       -> skip:true,  namespace "Avalonia.Fake"
//   - nested in CompiledAvaloniaXaml.XamlHolder                       -> skip:true,  namespace "CompiledAvaloniaXaml"
// Trap namespaces (nested types must stay skip:false, with their own namespace):
//   - MyApp.Plain.Nested2                                             -> skip:false, namespace "MyApp"
//   - AvaloniaApp.Trap.Nested3                                        -> skip:false, namespace "AvaloniaApp"

namespace Avalonia.Fake
{
    public static class Shell
    {
        public class Hidden
        {
            public class Deeper
            {
                public string Marker() { return "deeper-marker"; }
            }
        }
    }
}

namespace CompiledAvaloniaXaml
{
    public class XamlHolder
    {
        public class Inner
        {
            public string Marker() { return "inner-marker"; }
        }
    }
}

namespace MyApp
{
    public class Plain
    {
        public class Nested2
        {
            public string Marker() { return "nested2-marker"; }
        }
    }
}

namespace AvaloniaApp
{
    public class Trap
    {
        public class Nested3
        {
            public string Marker() { return "nested3-marker"; }
        }
    }
}
