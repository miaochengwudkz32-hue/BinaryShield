namespace Avalonia.Fake
{
    public class FakeMarker
    {
        public string Name
        {
            get { return AvaloniaFakeSecret.Value; }
        }
    }

    internal static class AvaloniaFakeSecret
    {
        internal const string Value = "fake-marker";
    }
}
