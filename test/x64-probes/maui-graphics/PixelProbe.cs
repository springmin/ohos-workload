using System.Runtime.InteropServices;

namespace X64MauiProbe;

internal static class PixelProbe
{
    [StructLayout(LayoutKind.Sequential)]
    private struct BitmapFormat
    {
        public int ColorFormat;
        public int AlphaFormat;
    }

    [DllImport("libnative_drawing.so")] private static safe extern IntPtr OH_Drawing_BitmapCreate();
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_BitmapDestroy(IntPtr bitmap);
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_BitmapBuild(IntPtr bitmap, uint width, uint height, ref BitmapFormat format);
    [DllImport("libnative_drawing.so")] private static safe extern IntPtr OH_Drawing_BitmapGetPixels(IntPtr bitmap);
    [DllImport("libnative_drawing.so")] private static safe extern IntPtr OH_Drawing_CanvasCreate();
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_CanvasDestroy(IntPtr canvas);
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_CanvasBind(IntPtr canvas, IntPtr bitmap);
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_CanvasClear(IntPtr canvas, uint color);
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_CanvasAttachBrush(IntPtr canvas, IntPtr brush);
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_CanvasDetachBrush(IntPtr canvas);
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_CanvasDrawRect(IntPtr canvas, IntPtr rect);
    [DllImport("libnative_drawing.so")] private static safe extern IntPtr OH_Drawing_BrushCreate();
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_BrushDestroy(IntPtr brush);
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_BrushSetColor(IntPtr brush, uint color);
    [DllImport("libnative_drawing.so")] private static safe extern IntPtr OH_Drawing_RectCreate(float left, float top, float right, float bottom);
    [DllImport("libnative_drawing.so")] private static safe extern void OH_Drawing_RectDestroy(IntPtr rect);

    public static string Run()
    {
        IntPtr bitmap = IntPtr.Zero;
        IntPtr canvas = IntPtr.Zero;
        IntPtr brush = IntPtr.Zero;
        IntPtr rect = IntPtr.Zero;
        try
        {
            const int width = 32;
            const int height = 16;
            var format = new BitmapFormat { ColorFormat = 4, AlphaFormat = 1 }; // RGBA_8888, OPAQUE
            bitmap = OH_Drawing_BitmapCreate();
            if (bitmap == IntPtr.Zero) return "fail(bitmap-null)";
            OH_Drawing_BitmapBuild(bitmap, width, height, ref format);
            canvas = OH_Drawing_CanvasCreate();
            if (canvas == IntPtr.Zero) return "fail(canvas-null)";
            OH_Drawing_CanvasBind(canvas, bitmap);
            OH_Drawing_CanvasClear(canvas, 0xFFFFFFFFu);
            brush = OH_Drawing_BrushCreate();
            if (brush == IntPtr.Zero) return "fail(brush-null)";
            OH_Drawing_BrushSetColor(brush, 0xFFFF6B35u);
            rect = OH_Drawing_RectCreate(4, 2, 28, 14);
            if (rect == IntPtr.Zero) return "fail(rect-null)";
            OH_Drawing_CanvasAttachBrush(canvas, brush);
            OH_Drawing_CanvasDrawRect(canvas, rect);
            OH_Drawing_CanvasDetachBrush(canvas);

            IntPtr pixels = OH_Drawing_BitmapGetPixels(bitmap);
            if (pixels == IntPtr.Zero) return "fail(pixels-null)";
            byte fillR, fillG, fillB, fillA, bg0, bg1, bg2, bg3;
            // RGBA_8888: 4 bytes per pixel; row stride is width * 4.
            int fillOffset = 8 * (width * 4) + 16 * 4;
            unsafe
            {
                byte* p = (byte*)pixels;
                fillR = p[fillOffset];
                fillG = p[fillOffset + 1];
                fillB = p[fillOffset + 2];
                fillA = p[fillOffset + 3];
                bg0 = p[0];
                bg1 = p[1];
                bg2 = p[2];
                bg3 = p[3];
            }
            string fill = $"{fillR:X2}{fillG:X2}{fillB:X2}{fillA:X2}";
            string bg = $"{bg0:X2}{bg1:X2}{bg2:X2}{bg3:X2}";
            bool fillOk = fill is "FF6B35FF" or "356BFFFF" or "FFFF6B35";
            bool bgOk = bg == "FFFFFFFF";
            return $"{(fillOk && bgOk ? "ok" : "fail")}(fill={fill},bg={bg})";
        }
        catch (Exception ex)
        {
            return $"error:{ex.GetType().Name}:{ex.Message.Replace(' ', '_')}";
        }
        finally
        {
            if (rect != IntPtr.Zero) OH_Drawing_RectDestroy(rect);
            if (brush != IntPtr.Zero) OH_Drawing_BrushDestroy(brush);
            if (canvas != IntPtr.Zero) OH_Drawing_CanvasDestroy(canvas);
            if (bitmap != IntPtr.Zero) OH_Drawing_BitmapDestroy(bitmap);
        }
    }
}
