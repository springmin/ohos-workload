// Managed surface for the OpenHarmony host bridge. The host (libopenharmonyhost.so)
// starts the application; this assembly registers callbacks back into the host and
// exposes host paths + lifecycle events to the application.
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading;
using System.Runtime.CompilerServices;

namespace Microsoft.OpenHarmony.Hosting;

public enum OpenHarmonyTouchAction
{
    Down = 0,
    Up = 1,
    Move = 2,
    Cancel = 3,
}

/// <summary>One pointer of a forwarded touch stream: a stable id and its window coordinates.</summary>
public readonly struct OpenHarmonyTouchPoint
{
    public OpenHarmonyTouchPoint(int id, float x, float y)
    {
        Id = id;
        X = x;
        Y = y;
    }

    /// <summary>The finger's id, stable for the whole down..up stream.</summary>
    public int Id { get; }

    /// <summary>X in window coordinates (the same space as the render/surface frame).</summary>
    public float X { get; }

    /// <summary>Y in window coordinates.</summary>
    public float Y { get; }
}

/// <summary>An XComponent touch/mouse event forwarded from the native host.</summary>
public sealed class OpenHarmonyTouchEventArgs
{
    private static readonly OpenHarmonyTouchPoint[] s_noPoints = Array.Empty<OpenHarmonyTouchPoint>();

    public OpenHarmonyTouchEventArgs(OpenHarmonyTouchAction action, float x, float y, int pointerCount, int pointerId)
        : this(action, x, y, pointerCount, pointerId, s_noPoints)
    {
    }

    public OpenHarmonyTouchEventArgs(
        OpenHarmonyTouchAction action, float x, float y, int pointerCount, int pointerId,
        OpenHarmonyTouchPoint[] points)
    {
        Action = action;
        X = x;
        Y = y;
        PointerCount = pointerCount;
        PointerId = pointerId;
        Points = points ?? s_noPoints;
    }

    public OpenHarmonyTouchAction Action { get; }

    /// <summary>X of the changed pointer (<see cref="PointerId"/>) in window coordinates.</summary>
    public float X { get; }

    /// <summary>Y of the changed pointer (<see cref="PointerId"/>) in window coordinates.</summary>
    public float Y { get; }

    /// <summary>Number of active points the host reported.</summary>
    public int PointerCount { get; }

    /// <summary>Id of the pointer that changed (the event's own id).</summary>
    public int PointerId { get; }

    /// <summary>
    /// Every point the host reported for this event, in the native event's order (empty when
    /// the event carries none, e.g. a final up whose lifted point is already gone). Multi-finger
    /// consumers associate entries by <see cref="OpenHarmonyTouchPoint.Id"/>.
    /// </summary>
    public OpenHarmonyTouchPoint[] Points { get; }
}

/// <summary>A frame tick from the platform (vsync-aligned).</summary>
public sealed class OpenHarmonyFrameEventArgs
{
    public OpenHarmonyFrameEventArgs(long timestamp, long targetTimestamp)
    {
        Timestamp = timestamp;
        TargetTimestamp = targetTimestamp;
    }

    public long Timestamp { get; }
    public long TargetTimestamp { get; }
}

public enum OpenHarmonySurfaceState
{
    Created = 0,
    Changed = 1,
    Destroyed = 2,
}

/// <summary>ArkUI XComponent surface handed to managed code.</summary>
public sealed class OpenHarmonySurfaceInfo
{
    public OpenHarmonySurfaceInfo(IntPtr window, int width, int height, OpenHarmonySurfaceState state)
    {
        Window = window;
        Width = width;
        Height = height;
        State = state;
    }

    /// <summary>OHNativeWindow* (native pointer) to render into.</summary>
    public IntPtr Window { get; }
    public int Width { get; }
    public int Height { get; }
    public OpenHarmonySurfaceState State { get; }
}

public enum OpenHarmonyLifecycleEvent
{
    Create = 0,
    Destroy = 1,
    Foreground = 2,
    Background = 3,
}

public sealed class OpenHarmonyAppContext
{
    public string AppDir { get; init; } = string.Empty;
    public string FilesDir { get; init; } = string.Empty;
    public string CacheDir { get; init; } = string.Empty;
    public string TempDir { get; init; } = string.Empty;
    public string Locale { get; init; } = string.Empty;
    public string BundleName { get; init; } = string.Empty;
    public string AbilityName { get; init; } = string.Empty;
    public long NodeContent { get; init; }
}

/// <summary>
/// A deep-link/activation request forwarded by the ArkTS shell: the ability's want uri and
/// action (onCreate for the cold-start want, onNewWant for a warm activation), the want
/// parameters serialized as a JSON object inside <see cref="Parameters"/>, the https app-link
/// hosts the packaged app descriptor allows (empty = none), and a monotonically increasing
/// sequence the shell assigns per want so consumers can drop duplicates and stale deliveries.
/// </summary>
public sealed class OpenHarmonyActivationEventArgs
{
    public OpenHarmonyActivationEventArgs(string uri, string action, string parameters, string[] linkHosts, long sequence)
    {
        Uri = uri ?? string.Empty;
        Action = action ?? string.Empty;
        Parameters = parameters ?? string.Empty;
        LinkHosts = linkHosts ?? Array.Empty<string>();
        Sequence = sequence;
    }

    /// <summary>The want uri (app://host/path?query or an https app link); empty for a plains action.</summary>
    public string Uri { get; }

    /// <summary>The want action (for example ohos.want.action.viewData); may be empty.</summary>
    public string Action { get; }

    /// <summary>The want parameters as a JSON object string ({} when absent or unserializable).</summary>
    public string Parameters { get; }

    /// <summary>https app-link hosts the host declared as allowed; empty means no https links.</summary>
    public string[] LinkHosts { get; }

    /// <summary>Shell-assigned want sequence (0 when the shell did not report one).</summary>
    public long Sequence { get; }
}

/// <summary>
/// Native layout of one entry of the host's touch point array (OhosTouchPoint in
/// openharmony_host.h): blittable int/float/float, read through a pointer in the registered
/// touch thunk. Keep the field order aligned with the C struct.
/// </summary>
[StructLayout(LayoutKind.Sequential)]
internal struct OpenHarmonyNativeTouchPoint
{
    public int Id;
    public float X;
    public float Y;
}

/// <summary>Bridge between the native OpenHarmony shell and the managed application.</summary>
public static partial class OpenHarmonyBridge
{
    private const string HostLibrary = "libopenharmonyhost.so";

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_get_app_context")]
    private static partial IntPtr GetAppContextNative();

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_fill_surface")]
    private static partial int FillSurfaceNative(uint argb);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_bridge")]
    private static partial void RegisterBridgeNative(IntPtr lifecycle, IntPtr node, IntPtr surface);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_window_bridge")]
    private static partial void RegisterWindowBridgeNative(IntPtr surface, IntPtr touch, IntPtr frame);

    // MULTIWINDOW-L M4-04: the per-window pinch channel registers separately, so the M2
    // register's arity stays frozen for an older managed assembly.
    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_window_pinch")]
    private static partial void RegisterWindowPinchNative(IntPtr pinch);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_input")]
    private static partial void RegisterInputNative(IntPtr touch, IntPtr frame);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_text_input")]
    private static partial void RegisterTextInputNative(IntPtr callback);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_text_composition")]
    private static partial void RegisterTextCompositionNative(IntPtr callback);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    public delegate void PinchCallback(int phase, double scale, float x, float y);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_pinch")]
    private static partial void RegisterPinch(IntPtr callback);


    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_text_submitted")]
    private static partial void RegisterTextSubmittedNative(IntPtr callback);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_back_pressed")]
    private static partial void RegisterBackPressedNative(IntPtr callback);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_register_activation")]
    private static partial void RegisterActivationNative(IntPtr callback);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_keystore_register_result")]
    private static partial void RegisterKeystoreResultNative(IntPtr callback);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_picker_register_result")]
    private static partial void RegisterPickerResultNative(IntPtr callback);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_picker_request")]
    private static partial void RequestPickerNative(int requestId, int kind);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_web_command", StringMarshalling = StringMarshalling.Utf8)]
    private static partial void WebCommandNative(string op, string arg);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_web_register_event")]
    private static partial void RegisterWebEventNative(IntPtr callback);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_get_avoid_area")]
    private static partial int GetAvoidAreaNative(out int top, out int bottom, out int left, out int right);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_request_text_input")]
    private static partial void RequestTextInputNative(int show);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_keyboard_show")]
    private static partial int KeyboardShowNative();

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_keyboard_hide")]
    private static partial int KeyboardHideNative();

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_keyboard_set_text", StringMarshalling = StringMarshalling.Utf8)]
    private static partial void KeyboardSetTextNative(string text);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_keyboard_set_caret")]
    private static partial void KeyboardSetCaretNative(int caret);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_request_vibration")]
    private static partial void RequestVibrationNative(int durationMs);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_vibrate")]
    private static partial int VibrateNative(int durationMs);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_network_access")]
    private static partial int NetworkAccessNative();

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_check_permission", StringMarshalling = StringMarshalling.Utf8)]
    private static partial int CheckPermissionNative(string permission);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_set_font_file", StringMarshalling = StringMarshalling.Utf8)]
    private static partial void SetFontFileNative(string path);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_location_start")]
    private static partial int LocationStartNative();

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_location_stop")]
    private static partial int LocationStopNative();

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_location_get")]
    private static partial int LocationGetNative(out double latitude, out double longitude, out double altitude);

    // FIX-P2-INTEROP / FIX-R1-MARSHAL-OFF: the host invokes every reverse entry with the platform
    // C ABI. The entries themselves are [UnmanagedCallersOnly(CallConvCdecl)] thunks and the
    // static pointer fields below are created with delegate* unmanaged[Cdecl]<...>&Thunk, so the
    // assembly needs no runtime marshalling (DisableRuntimeMarshalling is on). These delegate
    // declarations stay as the frozen reverse-entry ABI record; the interaction harness pins the
    // same signatures when it drives the entries through the pointers (never through reflection).
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeLifecycleDelegate(int evt);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeNodeDelegate(IntPtr node);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeSurfaceDelegate(IntPtr window, int width, int height, int state);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeTouchDelegate(int type, IntPtr points, int count, int pointerId, float x, float y);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeFrameDelegate(long timestamp, long targetTimestamp);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeTextInputDelegate(IntPtr utf8);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeTextCompositionDelegate(IntPtr utf8, int offset);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeTextSubmittedDelegate();
    // Back press: int (*)(void) - returns 1 when a managed handler consumed the press (a
    // drawer closed) and 0 when the system may background the app.
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int NativeBackPressedDelegate();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeKeystoreResultDelegate(int requestId, int rc, IntPtr dataUtf8);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativePickerResultDelegate(int requestId, int rc, IntPtr nameUtf8, IntPtr dataUtf8);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeWebEventDelegate(IntPtr stateUtf8, IntPtr urlUtf8);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeActivationDelegate(IntPtr payloadUtf8);
    // MULTIWINDOW-L M2 (M2-ow): per-window dispatch callbacks. The first argument is the M1
    // host window id ("main" for the primary XComponent); the remaining payloads mirror the
    // untagged delegates above. A window id is never empty.
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeWindowSurfaceDelegate(IntPtr windowIdUtf8, IntPtr window, int width, int height, int state);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeWindowTouchDelegate(IntPtr windowIdUtf8, int type, IntPtr points, int count, int pointerId, float x, float y);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeWindowFrameDelegate(IntPtr windowIdUtf8, long timestamp, long targetTimestamp);
    // M4-04: the per-window pinch payload (id first, then phase/scale/centre like Pinch).
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void NativeWindowPinchDelegate(IntPtr windowIdUtf8, int phase, double scale, float x, float y);

    private static readonly object s_sync = new();
    private static OpenHarmonyAppContext? s_context;
    private static int s_contextVersion;
    private static int s_refreshing;
    private static IntPtr s_nodeContent;
    private static bool s_attached;
    private static unsafe IntPtr s_lifecycleThunk = (IntPtr)(delegate* unmanaged[Cdecl]<int, void>)&OnLifecycleNative;
    private static unsafe IntPtr s_nodeThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, void>)&OnNodeNative;
    private static unsafe IntPtr s_surfaceThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, int, int, int, void>)&OnSurfaceNative;
    private static unsafe IntPtr s_touchThunk = (IntPtr)(delegate* unmanaged[Cdecl]<int, OpenHarmonyNativeTouchPoint*, int, int, float, float, void>)&OnTouchNative;
    private static unsafe IntPtr s_frameThunk = (IntPtr)(delegate* unmanaged[Cdecl]<long, long, void>)&OnFrameNative;
    private static unsafe IntPtr s_textInputThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, void>)&OnTextInputNative;
    private static unsafe IntPtr s_textCompositionThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, int, void>)&OnTextCompositionNative;
    private static unsafe IntPtr s_textSubmittedThunk = (IntPtr)(delegate* unmanaged[Cdecl]<void>)&OnTextSubmittedNative;
    private static unsafe IntPtr s_backPressedThunk = (IntPtr)(delegate* unmanaged[Cdecl]<int>)&OnBackPressedNative;
    private static unsafe IntPtr s_keystoreResultThunk = (IntPtr)(delegate* unmanaged[Cdecl]<int, int, IntPtr, void>)&OnKeystoreResultNative;
    private static unsafe IntPtr s_pickerResultThunk = (IntPtr)(delegate* unmanaged[Cdecl]<int, int, IntPtr, IntPtr, void>)&OnPickerResultNative;
    private static unsafe IntPtr s_webEventThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, IntPtr, void>)&OnWebEventNative;
    private static unsafe IntPtr s_activationThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, void>)&OnActivationNative;
    private static unsafe IntPtr s_windowSurfaceThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, IntPtr, int, int, int, void>)&OnWindowSurfaceNative;
    private static unsafe IntPtr s_windowTouchThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, int, OpenHarmonyNativeTouchPoint*, int, int, float, float, void>)&OnWindowTouchNative;
    private static unsafe IntPtr s_windowFrameThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, long, long, void>)&OnWindowFrameNative;
    private static unsafe IntPtr s_windowPinchThunk = (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, int, double, float, float, void>)&OnWindowPinchNative;
    private static readonly List<OpenHarmonyLifecycleEvent> s_pending = new();
    // Activations that arrived before any subscriber: replayed in order by the Activation
    // add accessor. The host can deliver the cold-start want while the application assembly
    // is still loading, so dropping them is not an option; the cap drops the oldest (the
    // newest want supersedes) instead of growing without bound.
    private static readonly List<OpenHarmonyActivationEventArgs> s_pendingActivations = new();
    private const int PendingActivationLimit = 8;
    private static Action<OpenHarmonySurfaceInfo>? s_surfaceHandlers;
    private static Action<OpenHarmonyTouchEventArgs>? s_touchHandlers;
    private static Action<OpenHarmonyFrameEventArgs>? s_frameHandlers;
    private static Action<string>? s_textInputHandlers;
    private static Action<string, int>? s_textCompositionHandlers;
    private static Action? s_redrawHandlers;
    private static Action? s_textSubmittedHandlers;
    // Back-press handlers in registration order; CompleteBackPressed walks them newest first.
    private static BackPressedHandler? s_backPressedHandlers;
    private static OpenHarmonySurfaceInfo? s_surface;
    // MULTIWINDOW-L M2: the last surface report per window id (the M1 host registry id; the
    // primary window is "main"). The untagged s_surface above stays the primary window's
    // historical slot; this map is what a late WindowSurfaceChanged subscriber replays.
    private static readonly Dictionary<string, OpenHarmonySurfaceInfo> s_windowSurfaces = new(StringComparer.Ordinal);
    private static Action<string, OpenHarmonySurfaceInfo>? s_windowSurfaceHandlers;
    private static Action<string, OpenHarmonyTouchEventArgs>? s_windowTouchHandlers;
    private static Action<string, OpenHarmonyFrameEventArgs>? s_windowFrameHandlers;
    private static Action<string, int, double, float, float>? s_windowPinchHandlers;
    private static Action<OpenHarmonyAppContext>? s_initializedHandlers;
    private static Action<OpenHarmonyLifecycleEvent>? s_lifecycleHandlers;
    private static Action<OpenHarmonyActivationEventArgs>? s_activationHandlers;

    /// <summary>Raised when the shell reports a pinch (phase, scale, centre x, centre y).</summary>
    public static event Action<int, double, float, float>? Pinch;

    private static bool _pinchRegistered;
    private static unsafe IntPtr _pinchCallback = (IntPtr)(delegate* unmanaged[Cdecl]<int, double, float, float, void>)&OnPinch;

    /// <summary>Registers the managed pinch listener with the host (idempotent, device only).</summary>
    public static void RegisterPinchListener()
    {
        if (_pinchRegistered)
        {
            return;
        }
        _pinchRegistered = true;
        try
        {
            RegisterPinch(_pinchCallback);
        }
        catch (Exception)
        {
            // Not running on a device: pinch reports never arrive.
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnPinch(int phase, double scale, float x, float y)
    {
        // A reverse P/Invoke entry: the pinch callback runs application handlers directly.
        try
        {
            Pinch?.Invoke(phase, scale, x, y);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("pinch", ex);
        }
    }

    /// <summary>Raised (also for late subscribers) whenever the host context is available,
    /// and again when a re-read shows it changed (the value is the current context).</summary>
    public static event Action<OpenHarmonyAppContext>? Initialized

    {
        add
        {
            int version;
            lock (s_sync)
            {
                s_initializedHandlers += value;
                version = s_contextVersion;
            }
            // The context can become available after Attach() ran (host/shell startup order,
            // or a repeated Attach): re-read before replaying so a late subscriber does not
            // wait for the next surface/lifecycle event. When the refresh publishes, it
            // already invoked this handler, so the replay below is skipped.
            RefreshContext();
            OpenHarmonyAppContext? context;
            lock (s_sync)
            {
                if (s_contextVersion != version)
                {
                    return;
                }
                context = s_context;
            }
            if (context is not null)
            {
                value(context);
            }
        }
        remove
        {
            lock (s_sync)
            {
                s_initializedHandlers -= value;
            }
        }
    }

    /// <summary>
    /// Fills the current surface with a solid colour (0xAARRGGBB). Returns true when the
    /// surface accepted the frame. This is the managed entry point that a renderer
    /// (Skia/MAUI) replaces with real drawing once it is attached.
    /// </summary>
    public static bool FillSurface(uint argb)
    {
        try
        {
            return FillSurfaceNative(argb) == 0;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Raised for every XComponent touch/mouse event (input for handlers/gestures).</summary>
    public static event Action<OpenHarmonyTouchEventArgs>? Touch
    {
        add { lock (s_sync) { s_touchHandlers += value; } }
        remove { lock (s_sync) { s_touchHandlers -= value; } }
    }

    /// <summary>Raised with the text typed in the ArkTS shell's input control.</summary>
    public static event Action<string>? TextInput
    {
        add { lock (s_sync) { s_textInputHandlers += value; } }
        remove { lock (s_sync) { s_textInputHandlers -= value; } }
    }

    /// <summary>
    /// Raised with the input method's composing (preedit) text and its insertion offset while a
    /// composition is in flight; an empty value means the composition was committed or cancelled.
    /// </summary>
    public static event Action<string, int>? TextComposition
    {
        add { lock (s_sync) { s_textCompositionHandlers += value; } }
        remove { lock (s_sync) { s_textCompositionHandlers -= value; } }
    }

    /// <summary>Completes a composition update (called by the native callback; also a test seam).</summary>
    public static void CompleteTextComposition(string value, int offset)
    {
        Action<string, int>? handlers;
        lock (s_sync)
        {
            handlers = s_textCompositionHandlers;
        }
        handlers?.Invoke(value ?? string.Empty, offset);
    }

    /// <summary>Window avoid area (safe insets) as reported by the shell, in pixels.</summary>
    public static bool TryGetAvoidArea(out int top, out int bottom, out int left, out int right)
    {
        top = 0;
        bottom = 0;
        left = 0;
        right = 0;
        try
        {
            return GetAvoidAreaNative(out top, out bottom, out left, out right) == 1;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>
    /// Raised for every web command before it reaches the native host (diagnostics/tests); the
    /// command still goes to the native host when one is present. A test observer sees exactly
    /// the op/arg pairs the shell receives (e.g. the FIX-WVP overlay hide/show suspension).
    /// </summary>
    public static event Action<string, string?>? WebCommandSent;

    /// <summary>Sends a WebView command to the shell's ArkWeb component (show/hide/load/eval/back).</summary>
    public static void WebCommand(string op, string? arg = null)
    {
        WebCommandSent?.Invoke(op, arg);
        try
        {
            WebCommandNative(op, arg ?? string.Empty);
        }
        catch
        {
            // No native host (tests): the command is a no-op.
        }
    }

    /// <summary>Raised for ArkWeb page events (state, url).</summary>
    public static event Action<string, string>? WebEvent;

    public static void CompleteWebEvent(string state, string url) => WebEvent?.Invoke(state, url);

    /// <summary>Asks the shell to open the system picker (kind: 0 files, 1 photos, 2 videos).</summary>
    public static void RequestPicker(int requestId, int kind)
        => RequestPickerNative(requestId, kind);

    /// <summary>Raised when the ArkTS picker sink answers a request.</summary>
    public static event Action<int, int, string, string>? PickerResult;

    /// <summary>Completes a pending picker request (called by the ArkTS sink).</summary>
    public static void CompletePickerRequest(int requestId, int rc, string name, string data)
        => PickerResult?.Invoke(requestId, rc, name, data);

    /// <summary>Completes a pending keystore request (called by the ArkTS sink).</summary>
    public static void CompleteKeystoreRequest(int requestId, int rc, string data)
        => KeystoreResult?.Invoke(requestId, rc, data);

    /// <summary>Raised when the ArkTS keystore sink answers a request.</summary>
    public static event Action<int, int, string>? KeystoreResult;

    /// <summary>Raised when the user pressed the return key in the ArkTS shell's input.</summary>
    public static event Action? TextSubmitted
    {
        add { lock (s_sync) { s_textSubmittedHandlers += value; } }
        remove { lock (s_sync) { s_textSubmittedHandlers -= value; } }
    }

    /// <summary>
    /// Asks a handler to consume a system Back press (the ArkTS page's onBackPress hook,
    /// forwarded through host.backPressed -> ohos_host_register_back_pressed). Returns true when
    /// the press was consumed - the shell then keeps the app in the foreground; false lets the
    /// system run its default (background the ability).
    /// </summary>
    public delegate bool BackPressedHandler();

    /// <summary>
    /// Raised for every system Back press. Handlers are asked newest first and the first true
    /// consumes the press, so the drawer that was opened last wins; an app without a drawer
    /// keeps the platform default. MAUI rc.1 exposes no back hook, so this bridge event is the
    /// documented internal surface (the same shape as the key-event callback).
    /// </summary>
    public static event BackPressedHandler? BackPressed
    {
        add { lock (s_sync) { s_backPressedHandlers += value; } }
        remove { lock (s_sync) { s_backPressedHandlers -= value; } }
    }

    /// <summary>
    /// Walks the registered <see cref="BackPressed"/> handlers newest first and returns true when
    /// one consumed the press. Both the native back thunk and the off-device suite enter here.
    /// </summary>
    public static bool CompleteBackPressed()
    {
        BackPressedHandler? handlers;
        lock (s_sync)
        {
            handlers = s_backPressedHandlers;
        }
        if (handlers is null)
        {
            return false;
        }
        Delegate[] chain = handlers.GetInvocationList();
        for (int i = chain.Length - 1; i >= 0; i--)
        {
            try
            {
                if (((BackPressedHandler)chain[i])())
                {
                    return true;
                }
            }
            catch (Exception ex)
            {
                ReportCallbackFailure("back pressed", ex);
            }
        }
        return false;
    }

    /// <summary>Raised when the UI asks for a redraw (navigation pushes/pops, app state changes).</summary>
    public static event Action? RedrawRequested
    {
        add { lock (s_sync) { s_redrawHandlers += value; } }
        remove { lock (s_sync) { s_redrawHandlers -= value; } }
    }

    /// <summary>Requests a redraw from the platform host (no-op without one).</summary>
    public static void RequestRedraw()
    {
        Action? handlers;
        lock (s_sync)
        {
            handlers = s_redrawHandlers;
        }
        handlers?.Invoke();
    }

    /// <summary>Vibrates through the platform NDK (falls back to the ArkTS sink when absent).</summary>
    public static bool Vibrate(int durationMs)
    {
        try
        {
            if (VibrateNative(durationMs) == 0)
            {
                return true;
            }
        }
        catch
        {
            // No native host (tests): fall through to the sink request.
        }
        RequestVibration(durationMs);
        return false;
    }

    /// <summary>Network access from the platform NDK: 0 unknown, 1 none, 2 local, 3 internet.</summary>
    public static int NetworkAccessLevel()
    {
        try
        {
            return NetworkAccessNative();
        }
        catch
        {
            return 0;
        }
    }

    /// <summary>Seeds the IME buffer with the focused editor's text so backspace works.</summary>
    public static void SetKeyboardText(string? text)
    {
        try
        {
            KeyboardSetTextNative(text ?? string.Empty);
        }
        catch
        {
            // Optional: only meaningful with the native input method.
        }
    }

    /// <summary>
    /// Pushes the managed caret to the shell's input control so the input method composes at the
    /// same offset the self-drawn caret shows (and typing after a tap lands where the user tapped).
    /// </summary>
    public static void SetKeyboardCaret(int caret)
    {
        try
        {
            KeyboardSetCaretNative(Math.Max(0, caret));
        }
        catch
        {
            // Optional: without the native host (tests) or on an older library the shell keeps
            // its own caret; composition still renders from the preview offset.
        }
    }

    /// <summary>Loads a custom font file for all subsequent text drawing (empty paths reset it).</summary>
    public static bool SetFontFile(string? path)
    {
        try
        {
            SetFontFileNative(path ?? string.Empty);
            return true;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Starts a locating session (OH_Location_StartLocating).</summary>
    public static bool StartLocation()
    {
        try
        {
            return LocationStartNative() == 0;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Stops the locating session.</summary>
    public static void StopLocation()
    {
        try
        {
            LocationStopNative();
        }
        catch
        {
            // Optional service.
        }
    }

    /// <summary>Latest fix from the locating callback, if any.</summary>
    public static bool TryGetLocation(out double latitude, out double longitude, out double altitude)
    {
        latitude = 0;
        longitude = 0;
        altitude = 0;
        try
        {
            return LocationGetNative(out latitude, out longitude, out altitude) == 1;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Self permission check through the platform NDK (false when unavailable).</summary>
    public static bool CheckSelfPermission(string permission)
    {
        try
        {
            return CheckPermissionNative(permission) == 1;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Asks the ArkTS shell to vibrate for the given duration (no-op without a sink).</summary>
    public static void RequestVibration(int durationMs)
    {
        try
        {
            RequestVibrationNative(durationMs);
        }
        catch
        {
            // No native host (tests) or no sink: vibration is optional.
        }
    }

    /// <summary>Asks the ArkTS shell to show (true) or hide (false) the soft keyboard.</summary>
    public static void RequestTextInput(bool show)
    {
        // Preferred: drive the soft keyboard straight from the platform input-method NDK.
        try
        {
            if (show ? KeyboardShowNative() == 0 : KeyboardHideNative() == 0)
            {
                return;
            }
        }
        catch
        {
            // No native host (tests): fall through to the ArkTS request.
        }
        try
        {
            RequestTextInputNative(show ? 1 : 0);
        }
        catch
        {
            // No native host (tests): the request is a no-op.
        }
    }

    /// <summary>Raised on every platform frame callback (vsync-aligned rendering tick).</summary>
    /// <remarks>The handlers stay in the <c>s_frameHandlers</c> delegate field: dispatch
    /// snapshots it under the lock and then invokes it outside (a list-based dispatch that
    /// held the bridge lock across application handlers could deadlock against the animation
    /// loop, which subscribes while holding its own lock, and the hosting audit pins this
    /// field as the callback seam). Subscribing/unsubscribing next to resident subscribers
    /// therefore allocates the combined delegate (measured: 96 B with one resident, 208 B with
    /// two, 0 B when alone, per register/unregister cycle) - a per-gesture cost, not a
    /// per-frame one.</remarks>
    public static event Action<OpenHarmonyFrameEventArgs>? Frame
    {
        add { lock (s_sync) { s_frameHandlers += value; } }
        remove { lock (s_sync) { s_frameHandlers -= value; } }
    }

    /// <summary>Raised when the ArkUI XComponent surface is created/changed/destroyed.
    /// <c>Window</c> is the OHNativeWindow* the renderer (e.g. Skia) should target.</summary>
    public static event Action<OpenHarmonySurfaceInfo>? SurfaceChanged

    {
        add
        {
            // A ready surface is also the signal that the host is fully up; pick up a context
            // that landed after Attach() before replaying the last surface to the subscriber.
            RefreshContext();
            List<OpenHarmonySurfaceInfo> replay;
            lock (s_sync)
            {
                s_surfaceHandlers += value;
                replay = s_surface is null ? new List<OpenHarmonySurfaceInfo>() : new List<OpenHarmonySurfaceInfo> { s_surface };
            }
            foreach (OpenHarmonySurfaceInfo info in replay)
            {
                value(info);
            }
        }
        remove
        {
            lock (s_sync)
            {
                s_surfaceHandlers -= value;
            }
        }
    }

    /// <summary>Last reported surface (null until the XComponent reports one).</summary>
    public static OpenHarmonySurfaceInfo? Surface
    {
        get { lock (s_sync) { return s_surface; } }
    }

    /// <summary>
    /// Raised with the window id whenever a per-window surface report arrives (MULTIWINDOW-L
    /// M2-ow). The id is the M1 host registry id ("main" for the primary window). A late
    /// subscriber replays the last report of every window, so a window whose surface came up
    /// before the subscriber registered is still seen.
    /// </summary>
    public static event Action<string, OpenHarmonySurfaceInfo>? WindowSurfaceChanged
    {
        add
        {
            // A ready surface is also the signal that the host is fully up; pick up a context
            // that landed after Attach() before replaying, like the untagged event above.
            RefreshContext();
            List<KeyValuePair<string, OpenHarmonySurfaceInfo>> replay;
            lock (s_sync)
            {
                s_windowSurfaceHandlers += value;
                replay = new List<KeyValuePair<string, OpenHarmonySurfaceInfo>>(s_windowSurfaces);
            }
            foreach (KeyValuePair<string, OpenHarmonySurfaceInfo> pair in replay)
            {
                value(pair.Key, pair.Value);
            }
        }
        remove
        {
            lock (s_sync)
            {
                s_windowSurfaceHandlers -= value;
            }
        }
    }

    /// <summary>The last surface reported for a window id (null until one arrives).</summary>
    public static OpenHarmonySurfaceInfo? GetWindowSurface(string windowId)
    {
        lock (s_sync)
        {
            return s_windowSurfaces.TryGetValue(windowId, out OpenHarmonySurfaceInfo? info) ? info : null;
        }
    }

    /// <summary>
    /// Raised for every per-window touch/mouse event (MULTIWINDOW-L M2-ow) with the window id
    /// first; the payload matches <see cref="Touch"/>. Transient: no replay for late
    /// subscribers.
    /// </summary>
    public static event Action<string, OpenHarmonyTouchEventArgs>? WindowTouch
    {
        add { lock (s_sync) { s_windowTouchHandlers += value; } }
        remove { lock (s_sync) { s_windowTouchHandlers -= value; } }
    }

    /// <summary>
    /// Raised for every per-window frame tick (MULTIWINDOW-L M2-ow) with the window id first;
    /// the payload matches <see cref="Frame"/>. Transient: no replay for late subscribers.
    /// </summary>
    public static event Action<string, OpenHarmonyFrameEventArgs>? WindowFrame
    {
        add { lock (s_sync) { s_windowFrameHandlers += value; } }
        remove { lock (s_sync) { s_windowFrameHandlers -= value; } }
    }

    /// <summary>
    /// Raised for every per-window pinch (MULTIWINDOW-L M4-04) with the window id first; the
    /// payload matches <see cref="Pinch"/>. Transient: no replay for late subscribers. The
    /// first subscriber registers the native entry (idempotent; off-device the registration is
    /// a logged no-op).
    /// </summary>
    public static event Action<string, int, double, float, float>? WindowPinch
    {
        add
        {
            RegisterWindowPinchListener();
            lock (s_sync)
            {
                s_windowPinchHandlers += value;
            }
        }
        remove
        {
            lock (s_sync)
            {
                s_windowPinchHandlers -= value;
            }
        }
    }

    private static bool _windowPinchRegistered;
    private static unsafe IntPtr _windowPinchCallback =
        (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, int, double, float, float, void>)&OnWindowPinchNative;

    /// <summary>Registers the per-window pinch listener with the host (idempotent, device only).</summary>
    public static void RegisterWindowPinchListener()
    {
        if (_windowPinchRegistered)
        {
            return;
        }
        _windowPinchRegistered = true;
        try
        {
            RegisterWindowPinchNative(_windowPinchCallback);
        }
        catch (Exception)
        {
            // Not running on a device: per-window pinch reports never arrive.
        }
    }

    public static event Action<OpenHarmonyLifecycleEvent>? LifecycleChanged
    {
        add
        {
            List<OpenHarmonyLifecycleEvent> replay;
            lock (s_sync)
            {
                s_lifecycleHandlers += value;
                replay = new List<OpenHarmonyLifecycleEvent>(s_pending);
                s_pending.Clear();
            }
            foreach (OpenHarmonyLifecycleEvent e in replay)
            {
                value(e);
            }
        }
        remove
        {
            lock (s_sync)
            {
                s_lifecycleHandlers -= value;
            }
        }
    }

    /// <summary>
    /// Raised for every want the shell forwards: the cold-start want captured by the ability's
    /// onCreate before startApp, and every later onNewWant of the running instance. Late
    /// subscribers receive the activations that arrived before them, in order; the payload is
    /// the shell's activation JSON (see <see cref="CompleteActivation"/>). A handler sees each
    /// want once, but the shell, not this bridge, is responsible for want sequence numbers.
    /// </summary>
    public static event Action<OpenHarmonyActivationEventArgs>? Activation
    {
        add
        {
            List<OpenHarmonyActivationEventArgs> replay;
            lock (s_sync)
            {
                s_activationHandlers += value;
                replay = new List<OpenHarmonyActivationEventArgs>(s_pendingActivations);
                s_pendingActivations.Clear();
            }
            foreach (OpenHarmonyActivationEventArgs activation in replay)
            {
                value(activation);
            }
        }
        remove
        {
            lock (s_sync)
            {
                s_activationHandlers -= value;
            }
        }
    }

    /// <summary>
    /// Parses one activation payload and raises <see cref="Activation"/> (buffering it for a
    /// late subscriber when none is attached yet). The payload is the JSON the shell sends
    /// through host.notifyActivation: uri, action, parameters (a JSON object string),
    /// linkHosts and sequence. A malformed payload is dropped with a status line, never an
    /// exception on the native callback path. Also the managed test seam for the transport.
    /// </summary>
    public static void CompleteActivation(string payloadJson)
    {
        OpenHarmonyActivationEventArgs? activation = ParseActivation(payloadJson);
        if (activation is null)
        {
            WriteStatus("activation ignored: malformed payload");
            return;
        }
        DispatchActivation(activation);
    }

    private static void DispatchActivation(OpenHarmonyActivationEventArgs activation)
    {
        Action<OpenHarmonyActivationEventArgs>? handlers;
        lock (s_sync)
        {
            handlers = s_activationHandlers;
            if (handlers is null)
            {
                if (s_pendingActivations.Count >= PendingActivationLimit)
                {
                    s_pendingActivations.RemoveAt(0);
                }
                s_pendingActivations.Add(activation);
                return;
            }
        }
        WriteStatus($"activation: seq={activation.Sequence} uri='{FlattenCallbackMessage(activation.Uri)}' action='{FlattenCallbackMessage(activation.Action)}'");
        handlers(activation);
    }

    public static OpenHarmonyAppContext? Context
    {
        get { lock (s_sync) { return s_context; } }
    }

    /// <summary>Native ArkUI NodeContent handle handed over by the shell (0 if none).</summary>
    public static IntPtr NodeContent
    {
        get { lock (s_sync) { return s_nodeContent; } }
    }

    /// <summary>File the application can append status lines to (inside the app sandbox).</summary>
    public static string StatusFilePath
    {
        get
        {
            OpenHarmonyAppContext? context = Context;
            return context is null || string.IsNullOrEmpty(context.FilesDir)
                ? string.Empty
                : Path.Combine(context.FilesDir, "dotnet-status.txt");
        }
    }

    /// <summary>Most bytes dotnet-status.txt may reach before the oldest lines are dropped.</summary>
    private const int StatusFileMaxBytes = 256 * 1024;

    /// <summary>Most characters one status line may carry.</summary>
    private const int StatusMessageMaxChars = 4 * 1024;

    private static readonly object s_statusSync = new();

    public static void WriteStatus(string message)
    {
        string path = StatusFilePath;
        if (string.IsNullOrEmpty(path))
        {
            return;
        }
        try
        {
            if (message.Length > StatusMessageMaxChars)
            {
                message = message.Substring(0, StatusMessageMaxChars - 3) + "...";
            }
            lock (s_statusSync)
            {
                // Deliberately no timestamps: DateTime.Now pulls in TimeZoneInfo/globalization
                // initialization, which is not available in every app sandbox yet.
                File.AppendAllText(path, message + "\n");
                TrimStatusFile(path);
            }
        }
        catch
        {
            // Diagnostics must never take the application down.
        }
    }

    /// <summary>Bytes of the status file tail read back when the file must be trimmed.</summary>
    private const int StatusTrimTailBytes = 64 * 1024;

    /// <summary>
    /// Keeps dotnet-status.txt bounded: once it grew past the cap, the newest whole lines are
    /// kept and the oldest ones are dropped (recent diagnostics are the useful ones).
    /// Only the file tail is read back and rewritten. One status line is capped by
    /// <see cref="StatusMessageMaxChars"/> (a few KiB), so the newest line always sits whole
    /// inside the tail, and the rewrite starts after the first newline in it: the (possibly
    /// partial) line the tail cuts into is dropped with everything older. The rewrite also
    /// leaves the file far below the cap, so the next lines are plain appends until it
    /// crosses the cap again, instead of a full rebuild after every single line.
    /// </summary>
    private static void TrimStatusFile(string path)
    {
        var info = new FileInfo(path);
        if (!info.Exists || info.Length <= StatusFileMaxBytes)
        {
            return;
        }

        long length = info.Length;
        int tailLength = (int)Math.Min(length, StatusTrimTailBytes);
        byte[] tail = new byte[tailLength];
        int read = 0;
        using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
        {
            stream.Seek(length - tailLength, SeekOrigin.Begin);
            while (read < tailLength)
            {
                int count = stream.Read(tail, read, tailLength - read);
                if (count <= 0)
                {
                    break;
                }
                read += count;
            }
        }

        int firstNewline = Array.IndexOf(tail, (byte)'\n', 0, read);
        if (firstNewline < 0 || firstNewline + 1 >= read)
        {
            // No whole line inside the tail (only an oversized line written before the
            // per-message cap existed): fall back to the full rebuild, which trims it from
            // the front and restores the cap.
            TrimStatusFileFull(path);
            return;
        }

        int keepStart = firstNewline + 1;
        int keepLength = read - keepStart;
        using (var stream = new FileStream(path, FileMode.Open, FileAccess.Write, FileShare.Read))
        {
            stream.Seek(0, SeekOrigin.Begin);
            stream.Write(tail, keepStart, keepLength);
            stream.SetLength(keepLength);
        }
    }

    /// <summary>
    /// Full-file trim, kept for the tail case above: reads every line, keeps the newest whole
    /// lines that fit the cap and rewrites the file. Its output line format is the same as
    /// <see cref="WriteStatus"/> writes (one message per line, '\n' terminated).
    /// </summary>
    private static void TrimStatusFileFull(string path)
    {
        string[] lines = File.ReadAllLines(path);
        var keep = new List<string>();
        int keptBytes = 0;
        for (int i = lines.Length - 1; i >= 0; i--)
        {
            string line = lines[i];
            // A line written before the per-message cap existed is trimmed from the front.
            if (line.Length > StatusMessageMaxChars)
            {
                line = line.Substring(line.Length - StatusMessageMaxChars);
            }
            int lineBytes = Encoding.UTF8.GetByteCount(line) + 1;
            if (keep.Count > 0 && keptBytes + lineBytes > StatusFileMaxBytes)
            {
                break;
            }
            keep.Add(line);
            keptBytes += lineBytes;
            if (keptBytes >= StatusFileMaxBytes)
            {
                break;
            }
        }
        keep.Reverse();
        File.WriteAllLines(path, keep);
    }

    /// <summary>
    /// Reads the host context and registers the managed callbacks. Called
    /// automatically through a module initializer; calling it again only re-checks
    /// the host context (registration stays one-shot). Safe to call outside a hap
    /// (the P/Invoke simply fails and is ignored).
    /// </summary>
    public static void Attach()
    {
        bool alreadyAttached;
        lock (s_sync)
        {
            alreadyAttached = s_attached;
            s_attached = true;
        }
        if (alreadyAttached)
        {
            // The host can publish the context after the module initializer ran (or the
            // shell can re-send it); re-read and re-raise it when it changed. No-op when
            // nothing changed, so calling Attach() repeatedly stays idempotent.
            RefreshContext();
            return;
        }

        OpenHarmonyAppContext context = ReadContext(out _);
        Action<OpenHarmonyAppContext>? initializedHandlers = StoreContext(context);

        bool registered = false;
        try
        {
            RegisterBridgeNative(
                s_lifecycleThunk,
                s_nodeThunk,
                s_surfaceThunk);
            RegisterInputNative(
                s_touchThunk,
                s_frameThunk);
            try
            {
                RegisterTextInputNative(s_textInputThunk);
                RegisterTextCompositionNative(s_textCompositionThunk);
                RegisterTextSubmittedNative(s_textSubmittedThunk);
                RegisterBackPressedNative(s_backPressedThunk);
                RegisterKeystoreResultNative(s_keystoreResultThunk);
                RegisterPickerResultNative(s_pickerResultThunk);
                RegisterWebEventNative(s_webEventThunk);
                // Deep-link transport: the shell hands the cold-start want over before startApp
                // and every onNewWant while the app runs; an older host library without the
                // export keeps working (no activation delivery, one status line).
                RegisterActivationNative(s_activationThunk);
                RegisterActivationNative(s_activationThunk);
                // MULTIWINDOW-L M2 (M2-ow): the per-window channel. Optional like the rest of
                // this block: an older host library keeps the single-window path.
                RegisterWindowBridgeNative(
                    s_windowSurfaceThunk,
                    s_windowTouchThunk,
                    s_windowFrameThunk);
                // MULTIWINDOW-L M4-04: the per-window pinch channel; separate registration so
                // an older host library without the export keeps the M2 channels above.
                try
                {
                    RegisterWindowPinchNative(s_windowPinchThunk);
                }
                catch (Exception ex)
                {
                    WriteStatus($"window pinch registration skipped: {ex.GetType().Name}");
                }
            }
            catch (Exception ex)
            {
                // Soft keyboard support is optional: an older host library must not break apps.
                WriteStatus($"text input registration skipped: {ex.GetType().Name}");
            }
            registered = true;
        }
        catch (Exception ex)
        {
            // Registration needs libopenharmonyhost.so; without it the app still runs,
            // it just does not receive shell callbacks.
            WriteStatus($"bridge registration failed: {ex.GetType().Name}: {ex.Message}");
        }

        WriteStatus($"bridge attached: registered={registered} bundle={context.BundleName} ability={context.AbilityName} filesDir={context.FilesDir}");
        initializedHandlers?.Invoke(context);
    }

    /// <summary>
    /// Re-reads the host context and re-raises <see cref="Initialized"/> when it changed or
    /// became available after <see cref="Attach"/>. Called when the shell reports a surface
    /// or lifecycle event, when a late subscriber asks for the context and by a repeated
    /// <see cref="Attach"/> call. One refresh at a time; an unchanged snapshot (or an empty
    /// read after a full one) is never re-published, so repeated events stay idempotent.
    /// Returns true when a changed context was stored and dispatched.
    /// </summary>
    private static bool RefreshContext()
    {
        if (Interlocked.CompareExchange(ref s_refreshing, 1, 0) != 0)
        {
            // A refresh is already running (possibly on this thread through a handler);
            // it will publish whatever the host currently reports.
            return false;
        }
        try
        {
            OpenHarmonyAppContext candidate = ReadContext(out bool fromHost);
            if (!fromHost)
            {
                // No source at all (plain one-shot hosting): keep the defaults/current state.
                return false;
            }

            OpenHarmonyAppContext? current;
            lock (s_sync)
            {
                current = s_context;
            }
            if (current is not null && SameContext(current, candidate))
            {
                return false;
            }
            if (current is not null && IsEmptyContext(candidate) && !IsEmptyContext(current))
            {
                // A transient empty read (host not ready, library missing) must not clobber
                // a context that was already published.
                return false;
            }

            Action<OpenHarmonyAppContext>? handlers = StoreContext(candidate);
            if (handlers is not null)
            {
                DispatchInitialized(handlers, candidate);
            }
            WriteStatus($"context refreshed: appDir={candidate.AppDir} filesDir={candidate.FilesDir}");
            return true;
        }
        finally
        {
            Interlocked.Exchange(ref s_refreshing, 0);
        }
    }

    /// <summary>
    /// Stores a context snapshot and returns the current <see cref="Initialized"/> subscribers.
    /// Bumping the version inside the same lock lets a subscriber that races a concurrent
    /// publish skip its own replay (the publisher already invoked it).
    /// </summary>
    private static Action<OpenHarmonyAppContext>? StoreContext(OpenHarmonyAppContext context)
    {
        lock (s_sync)
        {
            s_context = context;
            s_contextVersion++;
            if (context.NodeContent != 0)
            {
                // Never clear a live ArkUI handle with the 0 from the context JSON.
                s_nodeContent = new IntPtr(context.NodeContent);
            }
            if (!string.IsNullOrEmpty(context.AppDir))
            {
                // The host loads the payload from libs/<abi>/ (or filesDir/dotnet); hostfxr and
                // NativeAOT otherwise report the process executable directory. Keep the runtime
                // base-directory contract on the payload directory.
                AppContext.SetData("APP_CONTEXT_BASE_DIRECTORY", context.AppDir);
            }
            return s_initializedHandlers;
        }
    }

    /// <summary>
    /// Reads the host context from the environment first and the native getter second, then
    /// keeps the snapshot that names the payload directory (the environment copy is taken at
    /// launch and can be the stale empty one, while the native getter can be refreshed by the
    /// host). Returns defaults when neither source exists; <paramref name="fromHost"/> then
    /// reports whether anything was read at all.
    /// </summary>
    private static OpenHarmonyAppContext ReadContext(out bool fromHost)
    {
        fromHost = false;
        OpenHarmonyAppContext? context = null;

        // The host publishes the context through the environment before starting the
        // runtime, so the bridge does not depend on the native call below.
        string env = Environment.GetEnvironmentVariable("OHOS_HOST_APP_CONTEXT") ?? string.Empty;
        if (env.Length > 0 && TryParseContext(env, out OpenHarmonyAppContext envContext))
        {
            context = envContext;
            fromHost = true;
        }

        try
        {
            IntPtr raw = GetAppContextNative();
            if (raw != IntPtr.Zero &&
                TryParseContext(Marshal.PtrToStringUTF8(raw) ?? string.Empty, out OpenHarmonyAppContext nativeContext))
            {
                fromHost = true;
                if (context is null || (string.IsNullOrEmpty(context.AppDir) && !string.IsNullOrEmpty(nativeContext.AppDir)))
                {
                    context = nativeContext;
                }
            }
        }
        catch
        {
            // No native host (plain one-shot hosting): the environment is the only source.
        }

        return context ?? new OpenHarmonyAppContext();
    }

    private static bool TryParseContext(string json, out OpenHarmonyAppContext context)
    {
        context = new OpenHarmonyAppContext();
        if (string.IsNullOrEmpty(json))
        {
            return false;
        }

        ContextJson? parsed;
        try
        {
            parsed = JsonSerializer.Deserialize(json, HostJsonContext.Default.ContextJson);
        }
        catch
        {
            return false;
        }
        if (parsed is null)
        {
            return false;
        }

        context = new OpenHarmonyAppContext
        {
            AppDir = parsed.AppDir ?? string.Empty,
            FilesDir = parsed.FilesDir ?? string.Empty,
            CacheDir = parsed.CacheDir ?? string.Empty,
            TempDir = parsed.TempDir ?? string.Empty,
            Locale = parsed.Locale ?? string.Empty,
            BundleName = parsed.BundleName ?? string.Empty,
            AbilityName = parsed.AbilityName ?? string.Empty,
            NodeContent = parsed.NodeContent,
        };
        return true;
    }

    private static bool SameContext(OpenHarmonyAppContext a, OpenHarmonyAppContext b) =>
        string.Equals(a.AppDir, b.AppDir, StringComparison.Ordinal) &&
        string.Equals(a.FilesDir, b.FilesDir, StringComparison.Ordinal) &&
        string.Equals(a.CacheDir, b.CacheDir, StringComparison.Ordinal) &&
        string.Equals(a.TempDir, b.TempDir, StringComparison.Ordinal) &&
        string.Equals(a.Locale, b.Locale, StringComparison.Ordinal) &&
        string.Equals(a.BundleName, b.BundleName, StringComparison.Ordinal) &&
        string.Equals(a.AbilityName, b.AbilityName, StringComparison.Ordinal) &&
        a.NodeContent == b.NodeContent;

    /// <summary>
    /// Parses the shell's activation payload through the source-generated JSON context (the
    /// reflection-based deserializer is disabled assembly-wide). Returns null for an empty or
    /// malformed payload; a missing field stays empty rather than failing the whole delivery.
    /// </summary>
    private static OpenHarmonyActivationEventArgs? ParseActivation(string? payloadJson)
    {
        if (string.IsNullOrEmpty(payloadJson))
        {
            return null;
        }
        ActivationJson? parsed;
        try
        {
            parsed = JsonSerializer.Deserialize(payloadJson, HostJsonContext.Default.ActivationJson);
        }
        catch (JsonException)
        {
            return null;
        }
        if (parsed is null)
        {
            return null;
        }
        return new OpenHarmonyActivationEventArgs(
            parsed.Uri ?? string.Empty,
            parsed.Action ?? string.Empty,
            parsed.Parameters ?? string.Empty,
            parsed.LinkHosts ?? Array.Empty<string>(),
            parsed.Sequence);
    }

    private static bool IsEmptyContext(OpenHarmonyAppContext context) =>
        string.IsNullOrEmpty(context.AppDir) &&
        string.IsNullOrEmpty(context.FilesDir) &&
        string.IsNullOrEmpty(context.CacheDir) &&
        string.IsNullOrEmpty(context.TempDir) &&
        string.IsNullOrEmpty(context.Locale) &&
        string.IsNullOrEmpty(context.BundleName) &&
        string.IsNullOrEmpty(context.AbilityName) &&
        context.NodeContent == 0;

    /// <summary>
    /// Invokes every Initialized subscriber separately: a throwing handler must not take the
    /// native callback path down or hide the re-published context from the other subscribers.
    /// </summary>
    private static void DispatchInitialized(Action<OpenHarmonyAppContext> handlers, OpenHarmonyAppContext context)
    {
        foreach (Delegate target in handlers.GetInvocationList())
        {
            try
            {
                ((Action<OpenHarmonyAppContext>)target)(context);
            }
            catch (Exception ex)
            {
                WriteStatus($"initialized handler failed: {ex.GetType().Name}: {ex.Message}");
            }
        }
    }

    /// <summary>Most characters a reported callback-failure message may carry.</summary>
    private const int CallbackFailureMaxChars = 600;

    /// <summary>Most distinct failure keys remembered for the one-time reporting below.</summary>
    private const int CallbackFailureKeyLimit = 128;

    private static readonly object s_callbackSync = new();
    private static readonly HashSet<string> s_reportedCallbackFailures = new(StringComparer.Ordinal);

    /// <summary>
    /// Reports an exception caught at a native -> managed callback boundary (MB-2). An exception
    /// escaping such a callback unwinds into the host's native frame, where CoreCLR treats it as
    /// fatal, so every callback that can run application code catches and reports instead of
    /// letting the process die. The message can carry app- or page-supplied characters, so it is
    /// flattened to one line and capped; it is reported once per boundary/exception type so a
    /// handler that keeps failing cannot flood dotnet-status.txt.
    /// </summary>
    private static void ReportCallbackFailure(string boundary, Exception error)
    {
        string key = boundary + ":" + error.GetType().Name;
        lock (s_callbackSync)
        {
            if (s_reportedCallbackFailures.Count >= CallbackFailureKeyLimit ||
                !s_reportedCallbackFailures.Add(key))
            {
                return;
            }
        }
        WriteStatus($"{boundary} callback failed: {error.GetType().Name}: {FlattenCallbackMessage(error.Message)}");
    }

    /// <summary>One log-safe line: control characters become spaces and the text is capped.</summary>
    private static string FlattenCallbackMessage(string? value)
    {
        if (string.IsNullOrEmpty(value))
        {
            return string.Empty;
        }
        int length = Math.Min(value.Length, CallbackFailureMaxChars);
        char[]? flattened = null;
        for (int i = 0; i < length; i++)
        {
            if (char.IsControl(value[i]))
            {
                flattened ??= value.ToCharArray();
                flattened[i] = ' ';
            }
        }
        string result = flattened is null ? value.Substring(0, length) : new string(flattened, 0, length);
        return value.Length > CallbackFailureMaxChars ? result + "..." : result;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnLifecycleNative(int evt)
    {
        try
        {
            var lifecycleEvent = (OpenHarmonyLifecycleEvent)evt;
            // The shell re-sending lifecycle events means the host is up; pick up a context that
            // landed after Attach() before forwarding to the subscribers.
            RefreshContext();
            Action<OpenHarmonyLifecycleEvent>? handlers;
            lock (s_sync)
            {
                handlers = s_lifecycleHandlers;
                if (handlers is null)
                {
                    if (s_pending.Count < 32)
                    {
                        s_pending.Add(lifecycleEvent);
                    }
                    return;
                }
            }
            WriteStatus($"lifecycle: {lifecycleEvent}");
            handlers(lifecycleEvent);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("lifecycle", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static unsafe void OnTouchNative(int type, OpenHarmonyNativeTouchPoint* points, int count,
        int pointerId, float x, float y)
    {
        // Input is a hot path: the guard below adds no allocation beyond the event payload.
        try
        {
            // The host reports every active pointer; copy them out before the native frame
            // (and its borrowed array) returns. count is 0 for events that carry no point.
            OpenHarmonyTouchPoint[] reported = count > 0
                ? new OpenHarmonyTouchPoint[count]
                : Array.Empty<OpenHarmonyTouchPoint>();
            float primaryX = x;
            float primaryY = y;
            for (int i = 0; i < count; i++)
            {
                OpenHarmonyNativeTouchPoint point = points[i];
                reported[i] = new OpenHarmonyTouchPoint(point.Id, point.X, point.Y);
                // The event's primary coordinates belong to the changed pointer: prefer its own
                // entry by id over the native fallback coordinates.
                if (point.Id == pointerId)
                {
                    primaryX = point.X;
                    primaryY = point.Y;
                }
            }
            var args = new OpenHarmonyTouchEventArgs((OpenHarmonyTouchAction)type, primaryX, primaryY, count, pointerId, reported);
            Action<OpenHarmonyTouchEventArgs>? handlers;
            lock (s_sync)
            {
                handlers = s_touchHandlers;
            }
            handlers?.Invoke(args);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("touch", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnTextInputNative(IntPtr utf8)
    {
        try
        {
            string text = Marshal.PtrToStringUTF8(utf8) ?? string.Empty;
            Action<string>? handlers;
            lock (s_sync)
            {
                handlers = s_textInputHandlers;
            }
            handlers?.Invoke(text);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("text input", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnTextCompositionNative(IntPtr utf8, int offset)
    {
        try
        {
            string text = utf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(utf8) ?? string.Empty;
            CompleteTextComposition(text, offset);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("text composition", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnActivationNative(IntPtr payloadUtf8)
    {
        try
        {
            string payload = payloadUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(payloadUtf8) ?? string.Empty;
            CompleteActivation(payload);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("activation", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnWebEventNative(IntPtr stateUtf8, IntPtr urlUtf8)
    {
        try
        {
            string state = stateUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(stateUtf8) ?? string.Empty;
            string url = urlUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(urlUtf8) ?? string.Empty;
            CompleteWebEvent(state, url);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("web event", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnPickerResultNative(int requestId, int rc, IntPtr nameUtf8, IntPtr dataUtf8)
    {
        try
        {
            string name = nameUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(nameUtf8) ?? string.Empty;
            string data = dataUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(dataUtf8) ?? string.Empty;
            CompletePickerRequest(requestId, rc, name, data);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("picker result", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnKeystoreResultNative(int requestId, int rc, IntPtr dataUtf8)
    {
        try
        {
            string data = dataUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(dataUtf8) ?? string.Empty;
            KeystoreResult?.Invoke(requestId, rc, data);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("keystore result", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnTextSubmittedNative()
    {
        try
        {
            Action? handlers;
            lock (s_sync)
            {
                handlers = s_textSubmittedHandlers;
            }
            handlers?.Invoke();
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("text submitted", ex);
        }
    }

    // Reverse entry for the shell's system Back press (host.backPressed -> this thunk). The
    // return value crosses back through the NAPI call, so an exception must not escape: it is
    // reported and the press falls back to the platform default (0 = not handled).
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static int OnBackPressedNative()
    {
        try
        {
            return CompleteBackPressed() ? 1 : 0;
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("back pressed", ex);
            return 0;
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnFrameNative(long timestamp, long targetTimestamp)
    {
        // Frames are the hottest path: with no subscriber (the idle app before the renderer
        // subscribes, or after it detaches) the callback returns without allocating the
        // event args; the args are still per-dispatch because OpenHarmonyFrameEventArgs is a
        // public immutable type a handler may retain (reusing one instance would hand out
        // stale timestamps; measured at 32 B / 0.09 us per frame, P19).
        try
        {
            Action<OpenHarmonyFrameEventArgs>? handlers;
            lock (s_sync)
            {
                handlers = s_frameHandlers;
            }
            if (handlers is null)
            {
                return;
            }
            var args = new OpenHarmonyFrameEventArgs(timestamp, targetTimestamp);
            handlers(args);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("frame", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnSurfaceNative(IntPtr window, int width, int height, int state)
    {
        try
        {
            var info = new OpenHarmonySurfaceInfo(window, width, height, (OpenHarmonySurfaceState)state);
            // The surface becoming ready is the point where the host (payload extraction, app
            // context) is fully up; publish a context that landed after Attach() before the
            // subscribers see the surface, so a retry that reacts to SurfaceChanged also sees
            // the current Context.
            RefreshContext();
            Action<OpenHarmonySurfaceInfo>? handlers;
            lock (s_sync)
            {
                s_surface = info;
                handlers = s_surfaceHandlers;
            }
            WriteStatus($"surface: state={info.State} window=0x{window.ToInt64():x} {width}x{height}");
            handlers?.Invoke(info);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("surface", ex);
        }
    }

    // MULTIWINDOW-L M2 (M2-ow): the per-window native entries. The host's window registry has
    // the XComponent's id at the callback and forwards it here; an empty id is dropped (the
    // untagged entry above already carries the primary path).
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnWindowSurfaceNative(IntPtr windowIdUtf8, IntPtr window, int width, int height, int state)
    {
        try
        {
            string windowId = windowIdUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(windowIdUtf8) ?? string.Empty;
            if (windowId.Length == 0)
            {
                return;
            }
            var info = new OpenHarmonySurfaceInfo(window, width, height, (OpenHarmonySurfaceState)state);
            // The surface becoming ready is the point where the host (payload extraction, app
            // context) is fully up, like the untagged entry above.
            RefreshContext();
            Action<string, OpenHarmonySurfaceInfo>? handlers;
            lock (s_sync)
            {
                s_windowSurfaces[windowId] = info;
                handlers = s_windowSurfaceHandlers;
            }
            WriteStatus($"window surface: id={windowId} state={info.State} window=0x{window.ToInt64():x} {width}x{height}");
            handlers?.Invoke(windowId, info);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("window surface", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static unsafe void OnWindowTouchNative(IntPtr windowIdUtf8, int type, OpenHarmonyNativeTouchPoint* points,
        int count, int pointerId, float x, float y)
    {
        try
        {
            string windowId = windowIdUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(windowIdUtf8) ?? string.Empty;
            if (windowId.Length == 0)
            {
                return;
            }
            // Same copy-out contract as OnTouchNative: the points array is borrowed for the call.
            OpenHarmonyTouchPoint[] reported = count > 0
                ? new OpenHarmonyTouchPoint[count]
                : Array.Empty<OpenHarmonyTouchPoint>();
            float primaryX = x;
            float primaryY = y;
            for (int i = 0; i < count; i++)
            {
                OpenHarmonyNativeTouchPoint point = points[i];
                reported[i] = new OpenHarmonyTouchPoint(point.Id, point.X, point.Y);
                if (point.Id == pointerId)
                {
                    primaryX = point.X;
                    primaryY = point.Y;
                }
            }
            var args = new OpenHarmonyTouchEventArgs((OpenHarmonyTouchAction)type, primaryX, primaryY, count, pointerId, reported);
            Action<string, OpenHarmonyTouchEventArgs>? handlers;
            lock (s_sync)
            {
                handlers = s_windowTouchHandlers;
            }
            handlers?.Invoke(windowId, args);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("window touch", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnWindowFrameNative(IntPtr windowIdUtf8, long timestamp, long targetTimestamp)
    {
        try
        {
            string windowId = windowIdUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(windowIdUtf8) ?? string.Empty;
            if (windowId.Length == 0)
            {
                return;
            }
            Action<string, OpenHarmonyFrameEventArgs>? handlers;
            lock (s_sync)
            {
                handlers = s_windowFrameHandlers;
            }
            if (handlers is null)
            {
                return;
            }
            handlers(windowId, new OpenHarmonyFrameEventArgs(timestamp, targetTimestamp));
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("window frame", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnWindowPinchNative(IntPtr windowIdUtf8, int phase, double scale, float x, float y)
    {
        try
        {
            string windowId = windowIdUtf8 == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(windowIdUtf8) ?? string.Empty;
            if (windowId.Length == 0)
            {
                return;
            }
            Action<string, int, double, float, float>? handlers;
            lock (s_sync)
            {
                handlers = s_windowPinchHandlers;
            }
            handlers?.Invoke(windowId, phase, scale, x, y);
        }
        catch (Exception ex)
        {
            ReportCallbackFailure("window pinch", ex);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnNodeNative(IntPtr node)
    {
        lock (s_sync)
        {
            s_nodeContent = node;
        }
        WriteStatus($"node content set: 0x{node.ToInt64():x}");
    }

    internal sealed class ContextJson
    {
        [JsonPropertyName("appDir")] public string? AppDir { get; set; }
        [JsonPropertyName("filesDir")] public string? FilesDir { get; set; }
        [JsonPropertyName("cacheDir")] public string? CacheDir { get; set; }
        [JsonPropertyName("tempDir")] public string? TempDir { get; set; }
        [JsonPropertyName("locale")] public string? Locale { get; set; }
        [JsonPropertyName("bundleName")] public string? BundleName { get; set; }
        [JsonPropertyName("abilityName")] public string? AbilityName { get; set; }
        [JsonPropertyName("nodeContent")] public long NodeContent { get; set; }
    }

    /// <summary>Payload schema of host.notifyActivation (see <see cref="CompleteActivation"/>).</summary>
    internal sealed class ActivationJson
    {
        [JsonPropertyName("uri")] public string? Uri { get; set; }
        [JsonPropertyName("action")] public string? Action { get; set; }
        [JsonPropertyName("parameters")] public string? Parameters { get; set; }
        [JsonPropertyName("linkHosts")] public string[]? LinkHosts { get; set; }
        [JsonPropertyName("sequence")] public long Sequence { get; set; }
    }

    /// <summary>
    /// Source-generated serialization for the native context payload (FIX-INTEROP #3). The
    /// assembly sets JsonSerializerIsReflectionEnabledByDefault=false, so a reflection-based
    /// JsonSerializer.Deserialize&lt;ContextJson&gt; would fail at runtime as well as at build
    /// time (IL2026/IL3050); every context read goes through this context instead.
    /// </summary>
    [JsonSerializable(typeof(ContextJson))]
    [JsonSerializable(typeof(ActivationJson))]
    internal sealed partial class HostJsonContext : JsonSerializerContext
    {
    }
}

/// <summary>
/// Immediate-mode drawing over the ArkUI XComponent surface, backed by the platform's
/// Skia-based 2D API (native_drawing). This is the rendering entry point managed code uses
/// today; a Microsoft.Maui.Graphics backend maps its canvas onto the same calls.
/// </summary>
public static partial class OpenHarmonyCanvas
{
    private const string HostLibrary = "libopenharmonyhost.so";

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_begin")]
    private static partial int BeginNative(int width, int height);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_clear")]
    private static partial void ClearNative(uint argb);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_rect")]
    private static partial void RectNative(int x, int y, int width, int height, uint argb, int filled);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_text", StringMarshalling = StringMarshalling.Utf8)]
    private static partial int TextNative(int x, int y, string utf8, float size, uint argb);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_polyline")]
    private static partial void PolylineNative(float[] xy, int count, int closed, uint argb, int filled, float strokeWidth);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_polyline")]
    private static unsafe partial void PolylineNativePtr(float* xy, int count, int closed, uint argb, int filled, float strokeWidth);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_measure_text", StringMarshalling = StringMarshalling.Utf8)]
    private static partial int MeasureTextNative(string utf8, float size, out int width, out int height);

    private static bool s_textMetricsUnavailable;

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_save")]
    private static partial void SaveNative();

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_restore")]
    private static partial void RestoreNative();

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_clip_rect")]
    private static partial void ClipRectNative(float x, float y, float width, float height, int subtract);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_clip_polyline")]
    private static partial void ClipPolylineNative(float[] xy, int count);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_clip_polyline")]
    private static unsafe partial void ClipPolylineNativePtr(float* xy, int count);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_image_bytes")]
    private static partial int DrawImageBytesNative(byte[] data, int length, float x, float y, float width, float height);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_image_bytes_sized")]
    private static partial int DrawImageBytesSizedNative(byte[] data, int length, float x, float y,
                                                         float width, float height, int decodeWidth,
                                                         int decodeHeight);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_set_linear_gradient")]
    private static partial void LinearGradientNative(float x0, float y0, float x1, float y1, uint[] colors, float[] stops, int count);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_set_radial_gradient")]
    private static partial void RadialGradientNative(float cx, float cy, float radius, uint[] colors, float[] stops, int count);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_set_image_pattern")]
    private static partial int ImagePatternNative(byte[] data, int length, int tileModeX, int tileModeY, float scaleX, float scaleY);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_set_shadow")]
    private static partial void ShadowNative(float dx, float dy, float blur, uint argb);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_clear_effects")]
    private static partial void ClearEffectsNative();

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_present")]
    private static partial int PresentNative();

    // MULTIWINDOW-L M3 (per-window rendering): the primary window keeps Begin/Present above; a
    // secondary window begins/presents through these, which resolve the M1 registry id to that
    // window's own canvas and surface.
    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_begin_window", StringMarshalling = StringMarshalling.Utf8)]
    private static partial int BeginWindowNative(string windowId, int width, int height);

    [LibraryImport(HostLibrary, EntryPoint = "ohos_host_draw_present_window", StringMarshalling = StringMarshalling.Utf8)]
    private static partial int PresentWindowNative(string windowId);

    /// <summary>Creates/resizes the canvas for the current surface. Safe to call repeatedly.</summary>
    public static bool Begin(int width, int height)
    {
        try
        {
            return BeginNative(width, height) == 0;
        }
        catch
        {
            return false;
        }
    }

    public static void Clear(uint argb)
    {
        try { ClearNative(argb); } catch { }
    }

    public static void FillRect(int x, int y, int width, int height, uint argb)
    {
        try { RectNative(x, y, width, height, argb, 1); } catch { }
    }

    public static void StrokeRect(int x, int y, int width, int height, uint argb)
    {
        try { RectNative(x, y, width, height, argb, 0); } catch { }
    }

    /// <summary>Draws a polyline/polygon (packed x,y pairs). Curves are flattened by the caller.</summary>
    public static void Polyline(float[] xy, bool closed, uint argb, bool filled, float strokeWidth = 1f)
    {
        try { PolylineNative(xy, xy.Length / 2, closed ? 1 : 0, argb, filled ? 1 : 0, strokeWidth); } catch { }
    }

    /// <summary>Draws a polyline/polygon from a packed x,y span. No managed array is
    /// materialized, so hot primitive paths (rectangles, rounded rectangles, arcs, ellipses)
    /// stay allocation-free; the points are pinned for the synchronous native call only and
    /// the host copies them into its path before returning.</summary>
    public static void Polyline(ReadOnlySpan<float> xy, bool closed, uint argb, bool filled, float strokeWidth = 1f)
    {
        int count = xy.Length / 2;
        unsafe
        {
            fixed (float* points = xy)
            {
                try { PolylineNativePtr(points, count, closed ? 1 : 0, argb, filled ? 1 : 0, strokeWidth); } catch { }
            }
        }
    }

    /// <summary>Draws an ellipse approximated by a closed polyline (stack buffer, no array).</summary>
    public static void Ellipse(float cx, float cy, float rx, float ry, uint argb, bool filled, float strokeWidth = 1f)
    {
        const int segments = 48;
        Span<float> pts = stackalloc float[segments * 2];
        for (int i = 0; i < segments; i++)
        {
            double a = 2 * Math.PI * i / segments;
            pts[i * 2] = cx + (float)(rx * Math.Cos(a));
            pts[i * 2 + 1] = cy + (float)(ry * Math.Sin(a));
        }
        Polyline(pts, closed: true, argb, filled, strokeWidth);
    }

    /// <summary>Measures text with the platform font. Returns false when unavailable.</summary>
    public static bool MeasureText(string text, float size, out int width, out int height)
    {
        width = 0;
        height = 0;
        if (s_textMetricsUnavailable)
        {
            return false;
        }
        try
        {
            return MeasureTextNative(text, size, out width, out height) == 0;
        }
        catch
        {
            // No native host (tests/tools): remember it so the hot layout path never throws again.
            s_textMetricsUnavailable = true;
            return false;
        }
    }

    public static void Save() { try { SaveNative(); } catch { } }
    public static void Restore() { try { RestoreNative(); } catch { } }

    public static void ClipRect(float x, float y, float width, float height, bool subtract = false)
    {
        try { ClipRectNative(x, y, width, height, subtract ? 1 : 0); } catch { }
    }

    public static void ClipPolyline(float[] xy)
    {
        try { ClipPolylineNative(xy, xy.Length / 2); } catch { }
    }

    /// <summary>Clips to a polygon from a packed x,y span (same no-array contract as
    /// <see cref="Polyline(ReadOnlySpan{float}, bool, uint, bool, float)"/>).</summary>
    public static void ClipPolyline(ReadOnlySpan<float> xy)
    {
        int count = xy.Length / 2;
        unsafe
        {
            fixed (float* points = xy)
            {
                try { ClipPolylineNativePtr(points, count); } catch { }
            }
        }
    }

    /// <summary>Decodes PNG/JPEG bytes and draws them into the destination rectangle.</summary>
    public static bool DrawImageBytes(byte[] data, int x, int y, int width, int height)
    {
        try
        {
            return DrawImageBytesNative(data, data.Length, x, y, width, height) == 0;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>
    /// Decodes PNG/JPEG bytes and draws them into the destination rectangle, asking the
    /// platform decoder to downsample to (<paramref name="decodeWidth"/>,
    /// <paramref name="decodeHeight"/>) while decoding when both are positive. The decoded
    /// bitmap is then bounded by the display size, so a source larger than the destination is
    /// never materialised in full (the host clamps the target and falls back to the full
    /// decode when the image library cannot downsample). Returns true when drawn, false when
    /// the host ran but the decode or the blit failed, and null when the native host library
    /// is unavailable (an older host without this entry point, or tests) so the caller can
    /// fall back to <see cref="DrawImageBytes"/>.
    /// </summary>
    public static bool? DrawImageBytesSized(byte[] data, int x, int y, int width, int height,
                                            int decodeWidth, int decodeHeight)
    {
        try
        {
            return DrawImageBytesSizedNative(data, data.Length, x, y, width, height, decodeWidth,
                                             decodeHeight) == 0;
        }
        catch (EntryPointNotFoundException)
        {
            return null;  // older host library: the caller keeps the DrawImageBytes path
        }
        catch (DllNotFoundException)
        {
            return null;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Linear gradient applied to subsequent fills/text.</summary>
    public static void SetLinearGradient(float x0, float y0, float x1, float y1, uint[] colors, float[] stops)
    {
        try { LinearGradientNative(x0, y0, x1, y1, colors, stops, colors.Length); } catch { }
    }

    /// <summary>Radial gradient applied to subsequent fills/text.</summary>
    public static void SetRadialGradient(float cx, float cy, float radius, uint[] colors, float[] stops)
    {
        try { RadialGradientNative(cx, cy, radius, colors, stops, colors.Length); } catch { }
    }

    /// <summary>Tile-image pattern applied to subsequent fills (0=clamp, 1=repeat, 2=mirror).</summary>
    public static bool SetImagePattern(byte[] data, int tileModeX = 1, int tileModeY = 1, float scaleX = 1f, float scaleY = 1f)
    {
        try
        {
            return ImagePatternNative(data, data.Length, tileModeX, tileModeY, scaleX, scaleY) == 0;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Drop shadow applied to subsequent fills/text.</summary>
    public static void SetShadow(float dx, float dy, float blur, uint argb)
    {
        try { ShadowNative(dx, dy, blur, argb); } catch { }
    }

    public static void ClearEffects() { try { ClearEffectsNative(); } catch { } }

    public static bool DrawText(int x, int y, string text, float size, uint argb)
    {
        try
        {
            return TextNative(x, y, text, size, argb) == 0;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Blits the canvas into the surface and flushes it.</summary>
    public static bool Present()
    {
        try
        {
            return PresentNative() == 0;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Begins a frame on the registered window's own canvas (MULTIWINDOW-L M3). The
    /// id is the M1 registry id ("main" for the primary). The drawing primitives after this
    /// call target that window until another Begin/BeginWindow.</summary>
    public static bool BeginWindow(string windowId, int width, int height)
    {
        try
        {
            return BeginWindowNative(windowId, width, height) == 0;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Presents the frame last begun for the window id into that window's surface.</summary>
    public static bool PresentWindow(string windowId)
    {
        try
        {
            return PresentWindowNative(windowId) == 0;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Draws a demo frame (background, bars, box and a label) and presents it.</summary>
    public static bool DrawDemoFrame(int width, int height)
    {
        if (!Begin(width, height))
        {
            return false;
        }
        Clear(0xff102030);                                     // ARGB background
        FillRect(0, 0, width, height / 6, 0xff2080ff);          // blue header
        FillRect(0, height - height / 6, width, height / 6, 0xff20c070);
        StrokeRect(width / 8, height / 3, width / 4, height / 4, 0xffffd040);
        FillRect(width / 8 + 4, height / 3 + 4, width / 4 - 8, height / 4 - 8, 0x40ffd040);
        DrawText(width / 2, height / 2, "OpenHarmony .NET", 48f, 0xffe0e0ff);
        DrawText(width / 2, height / 2 + 64, "native_drawing frame", 28f, 0xffa0c0ff);
        return Present();
    }
}

internal static class BridgeModuleInitializer
{
    [System.Runtime.CompilerServices.ModuleInitializer]
    internal static void Initialize()
    {
        try
        {
            OpenHarmonyBridge.Attach();
        }
        catch
        {
            // Running outside a hap (tests, desktop): the bridge is simply absent.
        }
    }
}
