using System;
using System.Numerics;
using System.Runtime.InteropServices;
using Windows.UI.Composition;
using Windows.UI.Composition.Desktop;

namespace CareyClash.App
{
    // A desktop composition target on the WPF HWND would cover its text. Place a
    // click-through, non-activating host directly behind it, in physical pixels.
    internal sealed class DeskGlass : IDisposable
    {
        [ComImport, Guid("29E691FA-4567-4DCA-B319-D0F207EB6807"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface ICompositorDesktopInterop
        {
            void CreateDesktopWindowTarget(IntPtr hwnd, [MarshalAs(UnmanagedType.Bool)] bool top, out IntPtr target);
        }
        [StructLayout(LayoutKind.Sequential)] private struct Options { public int size, thread, apartment; }
        [StructLayout(LayoutKind.Sequential)] private struct Rect { public int left, top, right, bottom; }
        [DllImport("CoreMessaging.dll")] private static extern int CreateDispatcherQueueController(Options options, out IntPtr controller);
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateWindowEx(int ex, string cls, string title, int style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr data);
        [DllImport("user32.dll")] private static extern bool DestroyWindow(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hwnd, int command);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int width, int height, uint flags);

        private IntPtr host;
        private Compositor compositor;
        private DesktopWindowTarget target;
        private ContainerVisual root;
        private SpriteVisual panel;
        private DropShadow shadow;
        private CompositionRoundedRectangleGeometry shape;
        private CompositionEffectFactory factory;
        private float dpi;
        private bool shown;
        // One dispatcher for the lifetime of the application's STA.
        private static IntPtr queue;

        public void Initialize(float scale)
        {
            if (queue == IntPtr.Zero && Windows.System.DispatcherQueue.GetForCurrentThread() == null)
                Marshal.ThrowExceptionForHR(CreateDispatcherQueueController(new Options { size = 12, thread = 2, apartment = 2 }, out queue));
            // NOACTIVATE | NOREDIRECTIONBITMAP | TOOLWINDOW | TRANSPARENT | TOPMOST
            host = CreateWindowEx(0x082000A8, "Static", "", unchecked((int)0x80000000),
                0, 0, 1, 1, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
            if (host == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
            int on = 1;
            Marshal.ThrowExceptionForHR(DwmSetWindowAttribute(host, 17, ref on, 4)); // USE_HOSTBACKDROPBRUSH
            DwmSetWindowAttribute(host, 12, ref on, 4); // EXCLUDED_FROM_PEEK
            compositor = new Compositor();
            IntPtr ptr;
            ((ICompositorDesktopInterop)(object)compositor).CreateDesktopWindowTarget(host, false, out ptr);
            try { target = (DesktopWindowTarget)Marshal.GetObjectForIUnknown(ptr); }
            finally { Marshal.Release(ptr); }
            root = compositor.CreateContainerVisual();
            panel = compositor.CreateSpriteVisual();
            root.Children.InsertAtTop(panel);
            shadow = compositor.CreateDropShadow();
            shadow.SourcePolicy = CompositionDropShadowSourcePolicy.InheritFromVisualContent;
            panel.Shadow = shadow;
            shape = compositor.CreateRoundedRectangleGeometry();
            panel.Clip = compositor.CreateGeometricClip(shape);
            SetScale(scale);
            target.Root = root;
        }

        private void SetScale(float scale)
        {
            if (scale == dpi) return;
            var next = compositor.CreateEffectFactory(new GlassBlur(16 * scale));
            var brush = next.CreateBrush();
            brush.SetSourceParameter("Backdrop", compositor.CreateHostBackdropBrush());
            panel.Brush = brush;
            shadow.BlurRadius = 22 * scale;
            shadow.Offset = new Vector3(0, 5 * scale, 0);
            factory = next;
            dpi = scale;
        }

        public void Sync(IntPtr front, bool visible, float scale, bool dark, float radius)
        {
            if (!visible)
            {
                if (shown) ShowWindow(host, 0);
                shown = false;
                return;
            }
            Rect r;
            if (!GetWindowRect(front, out r)) return;
            SetScale(scale);
            if (factory.LoadStatus != CompositionEffectFactoryLoadStatus.Success && factory.LoadStatus != CompositionEffectFactoryLoadStatus.Pending)
                throw new InvalidOperationException("Composition blur unavailable");
            int w = r.right - r.left, h = r.bottom - r.top;
            shape.CornerRadius = new Vector2(radius * scale);
            panel.Size = shape.Size = new Vector2(w, h);
            shadow.Opacity = dark ? 0.24f : 0.132f;
            int pad = (int)Math.Ceiling(28 * scale);
            root.Size = new Vector2(w + 2 * pad, h + 2 * pad);
            panel.Offset = new Vector3(pad, pad, 0);
            shown = SetWindowPos(host, front, r.left - pad, r.top - pad, w + 2 * pad, h + 2 * pad, 0x0050); // NOACTIVATE | SHOWWINDOW
            if (!shown) throw new InvalidOperationException("Cannot position backdrop");
        }

        public void Dispose()
        {
            if (host != IntPtr.Zero) { DestroyWindow(host); host = IntPtr.Zero; }
            if (target != null) target.Dispose();
            if (compositor != null) compositor.Dispose();
        }
    }
}
