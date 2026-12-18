using System.Reflection;
using System.Runtime.Loader;

namespace Microsoft.OpenHarmony.TestHost;

public static class OpenHarmonyTestAdapterFactory
{
    public static IOpenHarmonyTestAdapter Create(string framework, Assembly testAssembly)
    {
        ArgumentNullException.ThrowIfNull(testAssembly);
        string assemblyName = framework.Trim().ToLowerInvariant() switch
        {
            "xunit-v3" => "Microsoft.OpenHarmony.Testing.Xunit.V3",
            "xunit" => "Microsoft.OpenHarmony.Testing.Xunit",
            _ => throw new ArgumentException($"Unsupported OpenHarmony test framework '{framework}'.", nameof(framework)),
        };

        AssemblyLoadContext context = AssemblyLoadContext.GetLoadContext(typeof(OpenHarmonyTestAdapterFactory).Assembly)
            ?? AssemblyLoadContext.Default;
        Assembly adapterAssembly;
        try
        {
            adapterAssembly = context.LoadFromAssemblyName(new AssemblyName(assemblyName));
        }
        catch (Exception ex)
        {
            throw new InvalidOperationException(
                $"OpenHarmony test adapter '{assemblyName}' could not be loaded. Use a matching Microsoft.OpenHarmony.Sdk pack and reference the framework packages from the 'ohostest' template.",
                ex);
        }

        Type adapterType = adapterAssembly.GetTypes().SingleOrDefault(type =>
                typeof(IOpenHarmonyTestAdapter).IsAssignableFrom(type) &&
                !type.IsAbstract &&
                (type.GetConstructor([typeof(Assembly)]) is not null || type.GetConstructor([typeof(string)]) is not null))
            ?? throw new InvalidOperationException(
                $"OpenHarmony test adapter '{assemblyName}' does not expose a supported IOpenHarmonyTestAdapter constructor.");

        try
        {
            if (adapterType.GetConstructor([typeof(Assembly)]) is not null)
            {
                return (IOpenHarmonyTestAdapter)Activator.CreateInstance(adapterType, testAssembly)!;
            }

            string location = testAssembly.Location;
            if (string.IsNullOrWhiteSpace(location))
            {
                throw new InvalidOperationException($"OpenHarmony test assembly '{testAssembly.FullName}' has no location.");
            }

            return (IOpenHarmonyTestAdapter)Activator.CreateInstance(adapterType, location)!;
        }
        catch (TargetInvocationException ex) when (ex.InnerException is not null)
        {
            throw new InvalidOperationException($"OpenHarmony test adapter '{assemblyName}' failed to initialize: {ex.InnerException.Message}", ex.InnerException);
        }
    }
}
