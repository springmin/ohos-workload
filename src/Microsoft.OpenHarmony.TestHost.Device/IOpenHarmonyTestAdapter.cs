using Microsoft.OpenHarmony.Testing.Protocol;

namespace Microsoft.OpenHarmony.TestHost;

/// <summary>
/// Device-side test framework adapter. The test project compiles the adapter matching its
/// framework (xunit-v3) and the generic device server invokes it over the host protocol.
/// </summary>
public interface IOpenHarmonyTestAdapter : IDisposable
{
    Task<IReadOnlyList<OpenHarmonyTestCase>> DiscoverAsync(OpenHarmonyTestRequest request, CancellationToken cancellationToken);

    Task<OpenHarmonyTestRunSummary> RunAsync(
        OpenHarmonyTestRequest request,
        Func<string, object, CancellationToken, ValueTask> publish,
        CancellationToken cancellationToken);

    void Cancel();
}
