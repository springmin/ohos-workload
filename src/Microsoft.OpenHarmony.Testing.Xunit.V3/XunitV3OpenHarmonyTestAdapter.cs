using System.Collections.Concurrent;
using System.Diagnostics.CodeAnalysis;
using System.Reflection;
using Microsoft.OpenHarmony.TestHost;
using Microsoft.OpenHarmony.Testing.Protocol;
using Xunit;
using Xunit.Runner.Common;
using Xunit.Sdk;
using Xunit.v3;

namespace Microsoft.OpenHarmony.Testing.Xunit.V3;

public sealed class XunitV3OpenHarmonyTestAdapter : IOpenHarmonyTestAdapter
{
    private readonly Assembly _assembly;
    private readonly string _assemblyName;
    private CancellationTokenSource? _executionCancellation;
    private bool _disposed;

    public XunitV3OpenHarmonyTestAdapter(Assembly assembly)
    {
        ArgumentNullException.ThrowIfNull(assembly);
        _assembly = assembly;
        _assemblyName = Path.GetFileName(assembly.Location);
        if (string.IsNullOrWhiteSpace(_assemblyName))
        {
            _assemblyName = assembly.GetName().Name + ".dll";
        }
    }

    public XunitV3OpenHarmonyTestAdapter(string assemblyPath)
        : this(LoadAssembly(assemblyPath))
    {
    }

    public async Task<IReadOnlyList<OpenHarmonyTestCase>> DiscoverAsync(
        OpenHarmonyTestRequest request,
        CancellationToken cancellationToken)
    {
        IReadOnlyList<DiscoveredTest> discovered = await DiscoverCoreAsync(CreateTestAssembly(), cancellationToken).ConfigureAwait(false);
        return discovered
            .Select(test => test.TestCase)
            .Where(test => Matches(test, request))
            .ToArray();
    }

    public async Task<OpenHarmonyTestRunSummary> RunAsync(
        OpenHarmonyTestRequest request,
        Func<string, object, CancellationToken, ValueTask> publish,
        CancellationToken cancellationToken)
    {
        _executionCancellation?.Dispose();
        _executionCancellation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        CancellationToken executionToken = _executionCancellation.Token;

        XunitTestAssembly testAssembly = CreateTestAssembly();
        IReadOnlyList<DiscoveredTest> discovered = await DiscoverCoreAsync(testAssembly, executionToken).ConfigureAwait(false);
        DiscoveredTest[] selected = discovered.Where(test => Matches(test.TestCase, request)).ToArray();
        if (selected.Length == 0)
        {
            return new OpenHarmonyTestRunSummary(0, 0, 0, 0);
        }

        var testsByCaseId = selected.ToDictionary(test => test.XunitCaseId, test => test.TestCase, StringComparer.Ordinal);
        var runSink = new ExecutionSink(testsByCaseId, publish, executionToken);
        TestContext.SetForInitialization(NullMessageSink.Instance, diagnosticMessages: false, internalDiagnosticMessages: false);
        var executor = new XunitTestFrameworkExecutor(testAssembly);
        await executor.RunTestCases(
            selected.Select(test => test.XunitTestCase).ToArray(),
            runSink,
            TestFrameworkOptions.ForExecution(new TestAssemblyConfiguration()),
            executionToken).ConfigureAwait(false);
        return runSink.CreateSummary();
    }

    public void Cancel() => _executionCancellation?.Cancel();

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        _executionCancellation?.Dispose();
        _executionCancellation = null;
    }

    private async Task<IReadOnlyList<DiscoveredTest>> DiscoverCoreAsync(
        XunitTestAssembly testAssembly,
        CancellationToken cancellationToken)
    {
        TestContext.SetForInitialization(NullMessageSink.Instance, diagnosticMessages: false, internalDiagnosticMessages: false);
        IXunitTestCollectionFactory collectionFactory = new CollectionPerClassTestCollectionFactory(testAssembly);
        var discoverer = new XunitTestFrameworkDiscoverer(testAssembly, collectionFactory);
        var discovered = new List<DiscoveredTest>();
        ITestFrameworkDiscoveryOptions options = TestFrameworkOptions.ForDiscovery(new TestAssemblyConfiguration());
        try
        {
            options.SetValue("preEnumerateTheories", true);
        }
        catch
        {
            // Older xunit v3 runner option tables may not expose the key; default discovery still works.
        }

        await discoverer.Find(
            testCase =>
            {
                var xunitTestCase = testCase as IXunitTestCase
                    ?? throw new InvalidOperationException($"xUnit v3 returned unsupported test case type '{testCase.GetType().FullName}'.");
                discovered.Add(new DiscoveredTest(
                    xunitTestCase.UniqueID,
                    xunitTestCase,
                    ToProtocolTestCase(xunitTestCase, _assemblyName)));
                return new ValueTask<bool>(!cancellationToken.IsCancellationRequested);
            },
            options,
            types: null,
            cancellationToken).ConfigureAwait(false);
        return discovered;
    }

    private XunitTestAssembly CreateTestAssembly()
        => new(
            _assembly,
            configFilePath: null,
            assemblyName: null,
            assemblyPath: null,
            targetFramework: null,
            uniqueID: null,
            version: null);

    private static Assembly LoadAssembly(string assemblyPath)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(assemblyPath);
        string fullPath = Path.GetFullPath(assemblyPath);
        return Assembly.LoadFrom(fullPath);
    }

    private static OpenHarmonyTestCase ToProtocolTestCase(IXunitTestCase test, string assemblyName)
    {
        string? typeName = test.TestClassName;
        string? methodName = test.TestMethodName;
        string fullyQualifiedName = string.Join('.', new[] { typeName, methodName }.Where(value => !string.IsNullOrWhiteSpace(value)));
        string id = string.Join('/', new[]
        {
            string.Empty,
            EscapeIdSegment(assemblyName),
            EscapeIdSegment(test.TestClassNamespace ?? string.Empty),
            EscapeIdSegment(typeName ?? string.Empty),
            EscapeIdSegment(methodName ?? string.Empty),
            EscapeIdSegment(test.UniqueID),
        });

        return new OpenHarmonyTestCase(
            id,
            test.TestCaseDisplayName,
            assemblyName,
            test.TestClassNamespace,
            typeName,
            methodName,
            fullyQualifiedName,
            test.Traits.ToDictionary(
                trait => trait.Key,
                trait => trait.Value.ToArray(),
                StringComparer.OrdinalIgnoreCase),
            test.SourceFilePath,
            test.SourceLineNumber);
    }

    private static bool Matches(OpenHarmonyTestCase test, OpenHarmonyTestRequest request)
        => request.TestIds is not null
            ? request.TestIds.Contains(test.Id, StringComparer.Ordinal)
            : string.IsNullOrWhiteSpace(request.Filter)
                || test.DisplayName.Contains(request.Filter, StringComparison.OrdinalIgnoreCase)
                || (test.FullyQualifiedName?.Contains(request.Filter, StringComparison.OrdinalIgnoreCase) ?? false);

    private static string EscapeIdSegment(string value) => Uri.EscapeDataString(value);

    private sealed record DiscoveredTest(string XunitCaseId, IXunitTestCase XunitTestCase, OpenHarmonyTestCase TestCase);

    private sealed class ExecutionSink(
        IReadOnlyDictionary<string, OpenHarmonyTestCase> testsByCaseId,
        Func<string, object, CancellationToken, ValueTask> publish,
        CancellationToken cancellationToken) : IMessageSink
    {
        private readonly ConcurrentDictionary<string, string> _displayNames = new(StringComparer.Ordinal);
        private int _passed;
        private int _failed;
        private int _skipped;

        public bool OnMessage(IMessageSinkMessage message)
        {
            switch (message)
            {
                case ITestStarting starting when TryGetTest(starting.TestCaseUniqueID, out OpenHarmonyTestCase? test):
                    _displayNames[starting.TestUniqueID] = starting.TestDisplayName;
                    PublishBlocking(OpenHarmonyTestMessageTypes.TestStarted, test);
                    break;

                case ITestOutput output when TryGetTest(output.TestCaseUniqueID, out OpenHarmonyTestCase? test):
                    PublishBlocking(OpenHarmonyTestMessageTypes.TestOutput, new OpenHarmonyTestOutput(test.Id, output.Output));
                    break;

                case ITestPassed passed when TryGetTest(passed.TestCaseUniqueID, out OpenHarmonyTestCase? test):
                    Interlocked.Increment(ref _passed);
                    PublishBlocking(OpenHarmonyTestMessageTypes.TestResult, Result(test, passed, "Passed"));
                    break;

                case ITestSkipped skipped when TryGetTest(skipped.TestCaseUniqueID, out OpenHarmonyTestCase? test):
                    Interlocked.Increment(ref _skipped);
                    PublishBlocking(OpenHarmonyTestMessageTypes.TestResult, Result(test, skipped, "Skipped", skipped.Reason));
                    break;

                case ITestNotRun notRun when TryGetTest(notRun.TestCaseUniqueID, out OpenHarmonyTestCase? test):
                    Interlocked.Increment(ref _skipped);
                    PublishBlocking(OpenHarmonyTestMessageTypes.TestResult, Result(test, notRun, "Skipped", "Test was not run."));
                    break;

                case ITestFailed failed when TryGetTest(failed.TestCaseUniqueID, out OpenHarmonyTestCase? test):
                    Interlocked.Increment(ref _failed);
                    PublishBlocking(OpenHarmonyTestMessageTypes.TestResult, Result(
                        test,
                        failed,
                        "Failed",
                        ExceptionUtility.CombineMessages(failed),
                        ExceptionUtility.CombineStackTraces(failed)));
                    break;
            }

            return !cancellationToken.IsCancellationRequested;
        }

        private bool TryGetTest(string caseId, [NotNullWhen(true)] out OpenHarmonyTestCase? test)
            => testsByCaseId.TryGetValue(caseId, out test);

        public OpenHarmonyTestRunSummary CreateSummary()
            => new(
                testsByCaseId.Count,
                Volatile.Read(ref _passed),
                Volatile.Read(ref _failed),
                Volatile.Read(ref _skipped));

        private OpenHarmonyTestResult Result(
            OpenHarmonyTestCase test,
            ITestResultMessage result,
            string outcome,
            string? errorMessage = null,
            string? errorStackTrace = null)
            => new(
                test.Id,
                _displayNames.TryGetValue(test.Id, out string? displayName) ? displayName : test.DisplayName,
                outcome,
                (double)result.ExecutionTime * 1000.0,
                errorMessage,
                errorStackTrace,
                result.Output,
                test);

        private void PublishBlocking(string type, object payload)
            => publish(type, payload, cancellationToken).AsTask().GetAwaiter().GetResult();
    }
}
