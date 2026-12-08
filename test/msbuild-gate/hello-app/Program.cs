using System.Runtime.InteropServices;

Console.WriteLine($"osplatform openharmony: {OperatingSystem.IsOSPlatform("openharmony")}");
Console.WriteLine($"osplatform linux: {OperatingSystem.IsOSPlatform("Linux")}");
Console.WriteLine($"framework: {RuntimeInformation.FrameworkDescription}");
Console.WriteLine($"os: {RuntimeInformation.OSDescription}");
