using Xunit;

namespace MsbuildGate;

public class HostTests
{
    [Fact]
    public void OpenHarmonyPlatformIsTrue() =>
        Assert.True(OperatingSystem.IsOSPlatform("openharmony"));

    [Fact]
    public void LinuxCompatibilityIsTrue() =>
        Assert.True(OperatingSystem.IsOSPlatform("Linux"));
}
