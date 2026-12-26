#nullable enable
#pragma warning disable CA2255 // platform-injected module initializer
// Injected into every OpenHarmony application by OpenHarmony.Hap.targets. The native host
// publishes the shell context before the runtime starts; NativeAOT shared libraries report the
// process executable directory as AppContext.BaseDirectory, so install the payload directory
// from the context before any module initializer or application entry point runs.
using System;
using System.Runtime.CompilerServices;

internal static class OpenHarmonyAppContextInitializer
{
    [ModuleInitializer]
    internal static void Initialize()
    {
        try
        {
            string? context = Environment.GetEnvironmentVariable("OHOS_HOST_APP_CONTEXT");
            string? appDir = ReadString(context, "appDir");
            if (!string.IsNullOrEmpty(appDir))
            {
                AppContext.SetData("APP_CONTEXT_BASE_DIRECTORY", appDir);
                // NativeAOT has no hostfxr to populate the search-root properties; keep them
                // aligned with the payload directory used by the hostfxr route.
                if (AppContext.GetData("NATIVE_DLL_SEARCH_DIRECTORIES") is not string)
                {
                    AppContext.SetData("NATIVE_DLL_SEARCH_DIRECTORIES", appDir);
                }
                if (AppContext.GetData("PLATFORM_RESOURCE_ROOTS") is not string)
                {
                    AppContext.SetData("PLATFORM_RESOURCE_ROOTS", appDir);
                }
            }
        }
        catch
        {
            // Running outside the host: keep the runtime's default base directory.
        }
    }

    private static string? ReadString(string? json, string key)
    {
        if (string.IsNullOrEmpty(json))
        {
            return null;
        }

        string needle = "\"" + key + "\"";
        int cursor = json.IndexOf(needle, StringComparison.Ordinal);
        if (cursor < 0)
        {
            return null;
        }

        cursor = json.IndexOf(':', cursor + needle.Length);
        if (cursor < 0)
        {
            return null;
        }

        cursor++;
        while (cursor < json.Length && char.IsWhiteSpace(json[cursor]))
        {
            cursor++;
        }

        if (cursor >= json.Length || json[cursor] != '"')
        {
            return null;
        }

        cursor++;
        var value = new System.Text.StringBuilder();
        while (cursor < json.Length && json[cursor] != '"')
        {
            if (json[cursor] == '\\' && cursor + 1 < json.Length)
            {
                cursor++;
            }

            value.Append(json[cursor]);
            cursor++;
        }

        return cursor < json.Length && json[cursor] == '"' && value.Length > 0 ? value.ToString() : null;
    }
}
