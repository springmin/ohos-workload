// Compiled into every OpenHarmony device test HAP. The HAP host launches the test assembly's
// Main with no arguments; this entry point starts the device-side TCP test host instead of the
// xunit console runner. The device test port is fixed to 27183 (the manifest/proxy default).
namespace OpenHarmony.Testing.Generated
{
    internal static class OpenHarmonyTestDeviceEntryPoint
    {
        public static int Main(string[] args)
        {
            return global::Microsoft.OpenHarmony.TestHost.OpenHarmonyTestHostEntry.Run(
                "xunit-v3",
                typeof(OpenHarmonyTestDeviceEntryPoint).Assembly,
                27183);
        }
    }
}
