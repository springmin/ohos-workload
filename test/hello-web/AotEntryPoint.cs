// NativeAOT launch surface (OPENHARMONY_AOT): the host dlopens libhello-web.so and calls this
// export directly. The payload contract matches the JIT entry point: first line = app
// assembly (diagnostic here), remaining lines = app args.
#if OPENHARMONY_AOT
using System;
using System.Runtime.InteropServices;

namespace HelloWeb;

public static class AotEntryPoint
{
    [UnmanagedCallersOnly(EntryPoint = "openharmony_app_main")]
    public static int Main(IntPtr payload)
    {
        string text = Marshal.PtrToStringUTF8(payload) ?? string.Empty;
        string[] lines = text.Split('\n');
        string[] args = lines.Length > 1 ? lines[1..] : Array.Empty<string>();
        return Program.Main(args);
    }
}
#endif
