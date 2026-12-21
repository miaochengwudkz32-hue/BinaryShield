using System;

public static class Program
{
    public static int Main()
    {
        Console.WriteLine(Fixture.A.Greeter.Greet());
        Console.WriteLine(Fixture.C.Counter.Next().ToString());
        Console.WriteLine(new Avalonia.Fake.FakeMarker().Name);
        Console.WriteLine("done");
        return 0;
    }
}
