using Xunit;

namespace OpenHarmonyTest1;

public class UnitTest1
{
    [Fact]
    public void RunsOnOpenHarmony()
    {
        Assert.True(System.Runtime.InteropServices.RuntimeInformation.IsOSPlatform(
            System.Runtime.InteropServices.OSPlatform.Create("OPENHARMONY")));
    }
}
