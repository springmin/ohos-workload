using Microsoft.OpenHarmony.Testing.Protocol;
using Microsoft.Testing.Platform.Capabilities.TestFramework;
using Microsoft.Testing.Platform.Extensions;
using Microsoft.Testing.Platform.Extensions.Messages;
using Microsoft.Testing.Platform.Extensions.TestFramework;
using Microsoft.Testing.Platform.Requests;

namespace Microsoft.OpenHarmony.TestHost;

internal sealed class OpenHarmonyTestFramework(TestModule module, ProxyArguments options) : ITestFramework, IDataProducer
{
    public string Uid => nameof(OpenHarmonyTestFramework);
    public string Version => OpenHarmonyTestProtocol.Version;
    public string DisplayName => "OpenHarmony device tests";
    public string Description => "Runs .NET tests in an OpenHarmony HAP through hdc.";
    public Type[] DataTypesProduced => [typeof(TestNodeUpdateMessage)];

    public Task<bool> IsEnabledAsync() => Task.FromResult(true);

    public Task<CreateTestSessionResult> CreateTestSessionAsync(CreateTestSessionContext context)
        => Task.FromResult(new CreateTestSessionResult { IsSuccess = true });

    public Task<CloseTestSessionResult> CloseTestSessionAsync(CloseTestSessionContext context)
        => Task.FromResult(new CloseTestSessionResult { IsSuccess = true });

    public async Task ExecuteRequestAsync(ExecuteRequestContext context)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(context.CancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(module.TimeoutSeconds));
        OpenHarmonyDeviceSession? session = null;
        try
        {
            session = new OpenHarmonyDeviceSession(module, options);
            await session.StartAsync(timeout.Token).ConfigureAwait(false);
            bool discovery = context.Request is DiscoverTestExecutionRequest;
            ITestExecutionFilter filter = context.Request is TestExecutionRequest executionRequest
                ? executionRequest.Filter
                : new NopFilter();
            OpenHarmonyTestRequest testRequest = discovery
                ? new OpenHarmonyTestRequest()
                : await CreateRunRequestAsync(session, filter, timeout.Token).ConfigureAwait(false);
            await session.SendAsync(
                discovery ? OpenHarmonyTestMessageTypes.DiscoverRequest : OpenHarmonyTestMessageTypes.RunRequest,
                testRequest,
                timeout.Token).ConfigureAwait(false);

            while (true)
            {
                OpenHarmonyTestMessage message = await session.ReceiveAsync(timeout.Token).ConfigureAwait(false);
                switch (message.Type)
                {
                    case OpenHarmonyTestMessageTypes.DiscoveredTest:
                        OpenHarmonyTestCase discoveredTest = OpenHarmonyTestProtocol.ReadPayload<OpenHarmonyTestCase>(message);
                        if (MatchesFilter(filter, discoveredTest))
                        {
                            await PublishTestAsync(context, discoveredTest, DiscoveredTestNodeStateProperty.CachedInstance).ConfigureAwait(false);
                        }

                        break;
                    case OpenHarmonyTestMessageTypes.TestStarted:
                        await PublishTestAsync(
                            context,
                            OpenHarmonyTestProtocol.ReadPayload<OpenHarmonyTestCase>(message),
                            InProgressTestNodeStateProperty.CachedInstance).ConfigureAwait(false);
                        break;
                    case OpenHarmonyTestMessageTypes.TestResult:
                        OpenHarmonyTestResult result = OpenHarmonyTestProtocol.ReadPayload<OpenHarmonyTestResult>(message);
                        await PublishTestAsync(
                            context,
                            result.TestCase ?? new OpenHarmonyTestCase(result.TestId, result.DisplayName, module.TestAssembly),
                            ResultState(result),
                            result).ConfigureAwait(false);
                        break;
                    case OpenHarmonyTestMessageTypes.DiscoverComplete:
                        context.Complete();
                        return;
                    case OpenHarmonyTestMessageTypes.RunComplete:
                        context.Complete();
                        return;
                    case OpenHarmonyTestMessageTypes.TestOutput:
                        break;
                    case OpenHarmonyTestMessageTypes.SessionError:
                        throw new InvalidOperationException(OpenHarmonyTestProtocol.ReadPayload<OpenHarmonySessionError>(message).Message);
                }
            }
        }
        catch (OperationCanceledException) when (context.CancellationToken.IsCancellationRequested)
        {
            if (session is not null)
            {
                try
                {
                    await session.CancelAsync().ConfigureAwait(false);
                }
                catch
                {
                }
            }

            context.Complete();
        }
        catch (OperationCanceledException)
        {
            if (session is not null)
            {
                try
                {
                    await session.CancelAsync().ConfigureAwait(false);
                }
                catch
                {
                }
            }

            await PublishInfrastructureErrorAsync(context, $"OpenHarmony test session timed out after {module.TimeoutSeconds} seconds.").ConfigureAwait(false);
            context.Complete();
        }
        catch (Exception ex)
        {
            await PublishInfrastructureErrorAsync(context, ex.Message).ConfigureAwait(false);
            context.Complete();
        }
        finally
        {
            if (session is not null)
            {
                await session.DisposeAsync().ConfigureAwait(false);
            }
        }
    }

    private async Task PublishTestAsync(ExecuteRequestContext context, OpenHarmonyTestCase test, IProperty state, OpenHarmonyTestResult? result = null)
        => await context.MessageBus.PublishAsync(
            this,
            new TestNodeUpdateMessage(
                context.Request.Session.SessionUid,
                new TestNode
                {
                    Uid = test.Id,
                    DisplayName = test.DisplayName,
                    Properties = CreateProperties(test, state, result),
                })).ConfigureAwait(false);

    private async Task PublishInfrastructureErrorAsync(ExecuteRequestContext context, string message)
        => await context.MessageBus.PublishAsync(
            this,
            new TestNodeUpdateMessage(
                context.Request.Session.SessionUid,
                new TestNode
                {
                    Uid = "openharmony-device-session",
                    DisplayName = "OpenHarmony device session",
                    Properties = new PropertyBag(new ErrorTestNodeStateProperty(message)),
                })).ConfigureAwait(false);

    private static IProperty ResultState(OpenHarmonyTestResult result)
        => result.Outcome.ToLowerInvariant() switch
        {
            "passed" => new PassedTestNodeStateProperty(result.Output ?? string.Empty),
            "skipped" => new SkippedTestNodeStateProperty(result.ErrorMessage ?? string.Empty),
            "failed" => new FailedTestNodeStateProperty(string.Join(Environment.NewLine,
                new[] { result.ErrorMessage, result.ErrorStackTrace, result.Output }.Where(value => !string.IsNullOrWhiteSpace(value)))),
            _ => new ErrorTestNodeStateProperty($"Unknown OpenHarmony test outcome: {result.Outcome}"),
        };

    private static async Task<OpenHarmonyTestRequest> CreateRunRequestAsync(
        OpenHarmonyDeviceSession session,
        ITestExecutionFilter filter,
        CancellationToken cancellationToken)
    {
        if (filter is TestNodeUidListFilter uidList)
        {
            return new OpenHarmonyTestRequest(TestIds: uidList.TestNodeUids.Select(uid => uid.Value).ToArray());
        }

        if (filter is NopFilter)
        {
            return new OpenHarmonyTestRequest();
        }

        if (filter is not TreeNodeFilter)
        {
            throw new NotSupportedException($"OpenHarmony device tests do not support MTP filter type '{filter.GetType().FullName}'.");
        }

        await session.SendAsync(OpenHarmonyTestMessageTypes.DiscoverRequest, new OpenHarmonyTestRequest(), cancellationToken).ConfigureAwait(false);
        var selectedIds = new List<string>();
        while (true)
        {
            OpenHarmonyTestMessage message = await session.ReceiveAsync(cancellationToken).ConfigureAwait(false);
            if (message.Type == OpenHarmonyTestMessageTypes.DiscoveredTest)
            {
                OpenHarmonyTestCase test = OpenHarmonyTestProtocol.ReadPayload<OpenHarmonyTestCase>(message);
                if (MatchesFilter(filter, test))
                {
                    selectedIds.Add(test.Id);
                }
            }
            else if (message.Type == OpenHarmonyTestMessageTypes.DiscoverComplete)
            {
                return new OpenHarmonyTestRequest(TestIds: selectedIds.ToArray());
            }
            else if (message.Type == OpenHarmonyTestMessageTypes.SessionError)
            {
                throw new InvalidOperationException(OpenHarmonyTestProtocol.ReadPayload<OpenHarmonySessionError>(message).Message);
            }
        }
    }

    internal static bool MatchesFilter(ITestExecutionFilter filter, OpenHarmonyTestCase test)
        => filter switch
        {
            TestNodeUidListFilter uidList => uidList.TestNodeUids.Any(uid => string.Equals(uid.Value, test.Id, StringComparison.Ordinal)),
            TreeNodeFilter tree => tree.MatchesFilter(test.Id, CreateFilterProperties(test)),
            NopFilter => true,
            _ => throw new NotSupportedException($"OpenHarmony device tests do not support MTP filter type '{filter.GetType().FullName}'."),
        };

    private static PropertyBag CreateFilterProperties(OpenHarmonyTestCase test)
    {
        var properties = new List<IProperty>();
        if (!string.IsNullOrWhiteSpace(test.FullyQualifiedName))
        {
            properties.Add(new TestMetadataProperty("FullyQualifiedName", Uri.EscapeDataString(test.FullyQualifiedName)));
        }

        if (test.Traits is not null)
        {
            foreach ((string name, string[] values) in test.Traits)
            {
                foreach (string value in values)
                {
                    properties.Add(new TestMetadataProperty(Uri.EscapeDataString(name), Uri.EscapeDataString(value)));
                }
            }
        }

        return new PropertyBag(properties.ToArray());
    }

    internal static PropertyBag CreateProperties(OpenHarmonyTestCase test, IProperty state, OpenHarmonyTestResult? result = null)
    {
        var properties = new List<IProperty> { state };
        if (!string.IsNullOrWhiteSpace(test.Type) && !string.IsNullOrWhiteSpace(test.Method))
        {
            properties.Add(new TestMethodIdentifierProperty(
                test.Assembly,
                test.Namespace ?? string.Empty,
                test.Type,
                test.Method,
                0,
                Array.Empty<string>(),
                string.Empty));
        }

        if (!string.IsNullOrWhiteSpace(test.FullyQualifiedName))
        {
            properties.Add(new TestMetadataProperty("FullyQualifiedName", test.FullyQualifiedName));
        }

        if (test.Traits is not null)
        {
            foreach ((string name, string[] values) in test.Traits)
            {
                foreach (string value in values)
                {
                    properties.Add(new TestMetadataProperty(name, value));
                }
            }
        }

        if (!string.IsNullOrWhiteSpace(test.SourceFilePath) && test.SourceLine is int sourceLine)
        {
            int zeroBasedLine = Math.Max(0, sourceLine - 1);
            var position = new LinePosition(zeroBasedLine, 0);
            properties.Add(new TestFileLocationProperty(test.SourceFilePath, new LinePositionSpan(position, position)));
        }

        if (result is not null)
        {
            if (result.DurationMilliseconds >= 0)
            {
                TimeSpan duration = TimeSpan.FromMilliseconds(result.DurationMilliseconds);
                DateTimeOffset end = DateTimeOffset.UtcNow;
                properties.Add(new TimingProperty(new TimingInfo(end - duration, end, duration)));
            }

            if (!string.IsNullOrEmpty(result.Output))
            {
                properties.Add(new StandardOutputProperty(result.Output));
            }

            string standardError = string.Join(Environment.NewLine,
                new[] { result.ErrorMessage, result.ErrorStackTrace }.Where(value => !string.IsNullOrWhiteSpace(value)));
            if (!string.IsNullOrEmpty(standardError))
            {
                properties.Add(new StandardErrorProperty(standardError));
            }
        }

        return new PropertyBag(properties.ToArray());
    }
}
