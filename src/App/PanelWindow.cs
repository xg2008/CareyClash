using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;

namespace CareyClash.App
{
    public partial class MainWindow
    {
        private const int WM_WINDOWPOSCHANGING = 0x46, WM_WINDOWPOSCHANGED = 0x47,
            WM_SYSCOMMAND = 0x112, SC_MINIMIZE = 0xF020, SWP_SHOWWINDOW = 0x40, SWP_HIDEWINDOW = 0x80;
        [StructLayout(LayoutKind.Sequential)]
        private struct WindowPos { public IntPtr hwnd, after; public int x, y, width, height, flags; }
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll", EntryPoint = "ShowWindow")] private static extern bool NativeShow(IntPtr hwnd, int cmd);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hwnd);
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
        [DllImport("dwmapi.dll")] private static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, int[] margins);

        private IntPtr _hwnd;
        private HwndSource _source;
        private DeskGlass _glass;
        private Border _shell;
        private bool _normalizing, _changingVisibility, _reconcilePending, _minimizing;
        private readonly Stopwatch _sinceHide = new Stopwatch();
        private bool _hidOnBlur;
        private long _hiddenAnchor;
        private static bool _glassDark;
        private static readonly string AnchorPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "CareyDesk", "clash-anchor.json");

        private static long AnchorStamp()
        {
            try { return File.Exists(AnchorPath) ? File.GetLastWriteTimeUtc(AnchorPath).Ticks : 0; }
            catch { return 0; }
        }

        private static bool Personalization(string key, bool fallback)
        {
            try
            {
                return Convert.ToInt32(Registry.GetValue(
                    @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
                    key, fallback ? 1 : 0)) != 0;
            }
            catch { return fallback; }
        }

        protected override void OnSourceInitialized(EventArgs e)
        {
            base.OnSourceInitialized(e);
            _hwnd = new WindowInteropHelper(this).Handle;
            _source = HwndSource.FromHwnd(_hwnd);
            _source.AddHook(WindowMessage);
            _source.CompositionTarget.BackgroundColor = Colors.Transparent;
            // Keep the same non-layered, frameless HWND across all three themes.
            DwmExtendFrameIntoClientArea(_hwnd, new int[] { -1, -1, -1, -1 });
            int rounded = 2, noBorder = -2, on = 1;
            DwmSetWindowAttribute(_hwnd, 3, ref on, 4); // disable DWM minimize animation
            DwmSetWindowAttribute(_hwnd, 33, ref rounded, 4);
            DwmSetWindowAttribute(_hwnd, 34, ref noBorder, 4);
            RefreshBridge(false);
            ApplyMaterial();
            PositionNearTray();
        }

        private float Scale { get { return (float)_source.CompositionTarget.TransformToDevice.M11; } }
        private bool NativeVisible { get { return _hwnd != IntPtr.Zero && IsWindowVisible(_hwnd) && !IsIconic(_hwnd); } }

        private void ApplyMaterial()
        {
            if (_shell == null || _hwnd == IntPtr.Zero) return;
            int dark = _isDark ? 1 : 0;
            DwmSetWindowAttribute(_hwnd, 20, ref dark, 4);
            bool live = _isGlass && !SystemParameters.HighContrast && Personalization("EnableTransparency", true);
            if (live && _glass == null)
            {
                try { _glass = new DeskGlass(); _glass.Initialize(Scale); }
                catch (Exception ex) { DropMaterial(ex); }
            }
            if (Material != null && live && _glass != null)
            {
                // glassOpacity is the surface alpha expressed as a float, not a second opacity factor.
                var tint = Material.Surface;
                tint.A = (byte)Math.Round(255 * Material.Opacity);
                var low = tint;
                low.A = (byte)Math.Round(255 * (Material.Opacity + .25 * (1 - Material.Opacity)));
                _shell.Background = new LinearGradientBrush(tint,low,90);
            }
            else _shell.Background = live && _glass != null
                ? (Brush)new LinearGradientBrush(
                    _isDark ? Color.FromArgb(176, 38, 41, 48) : Color.FromArgb(191, 253, 254, 255),
                    _isDark ? Color.FromArgb(158, 22, 24, 30) : Color.FromArgb(172, 233, 238, 244), 90)
                : SolidSurface();
            SyncMaterial(live && NativeVisible);
        }

        private static Brush SolidSurface()
        {
            if (Material != null) return new SolidColorBrush(Color.FromRgb(ColBg.R, ColBg.G, ColBg.B));
            return new SolidColorBrush(_isGlass ? (_isDark ? Color.FromRgb(35, 37, 43) : Color.FromRgb(241, 244, 248)) : ColBg);
        }

        private void DropMaterial(Exception ex)
        {
            Trace.WriteLine(ex);
            if (_glass != null) { _glass.Dispose(); _glass = null; }
            _shell.Background = SolidSurface();
        }

        private void SyncMaterial(bool visible)
        {
            if (_glass == null) return;
            try { _glass.Sync(_hwnd, visible && _isGlass && _shell.Background is LinearGradientBrush, Scale, _isDark, (float)ShellRadius); }
            catch (Exception ex) { DropMaterial(ex); }
        }

        private void MarkHidden(bool blur)
        {
            _sinceHide.Restart();
            _hiddenAnchor = AnchorStamp();
            _hidOnBlur = blur;
        }

        private void CollapseToTray(bool blur)
        {
            if (_changingVisibility || _isExiting) return;
            MarkHidden(blur);
            _changingVisibility = true;
            try
            {
                SyncMaterial(false);
                Hide();
                // Hide() alone leaves WS_MINIMIZE on externally minimized HWNDs.
                // Restore placement while vetoing the implicit show and activation.
                if (IsIconic(_hwnd))
                {
                    _normalizing = true;
                    try { NativeShow(_hwnd, 4); } // SW_SHOWNOACTIVATE
                    finally { _normalizing = false; }
                }
                if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
                if (IsWindowVisible(_hwnd)) NativeShow(_hwnd, 0);
            }
            finally { _changingVisibility = false; }
        }

        internal void TogglePanel()
        {
            if (_modalOpen || _isExiting) return;
            if (NativeVisible) { CollapseToTray(false); return; }
            // A click can deactivate us on mouse-down and arrive at NotifyIcon on mouse-up.
            if (_hidOnBlur && _sinceHide.IsRunning && _sinceHide.ElapsedMilliseconds < 320)
            {
                MarkHidden(false);
                return;
            }
            ShowAndActivate();
        }

        private void QueueReconcile()
        {
            if (_reconcilePending || _changingVisibility || _isExiting) return;
            _reconcilePending = true;
            Dispatcher.BeginInvoke(DispatcherPriority.Send, new Action(delegate
            {
                _reconcilePending = false;
                if (_isExiting || _changingVisibility) return;
                if (_minimizing || IsIconic(_hwnd))
                {
                    _minimizing = false;
                    CollapseToTray(false);
                }
                else if (NativeVisible != IsVisible)
                {
                    // Native SW_HIDE/SW_SHOW do not necessarily update WPF Visibility.
                    _changingVisibility = true;
                    try
                    {
                        if (NativeVisible)
                        {
                            _userPlaced = false;
                            RefreshBridge(false);
                            PositionNearTray();
                            Show();
                        }
                        else Hide();
                    }
                    finally { _changingVisibility = false; }
                }
            }));
        }

        private IntPtr WindowMessage(IntPtr hwnd, int msg, IntPtr wp, IntPtr lp, ref bool handled)
        {
            if (_isExiting) return IntPtr.Zero;
            if (msg == 0x0231) _userPlaced = true; // WM_ENTERSIZEMOVE
            if (msg == 0x02E0) QueueBridge(); // WM_DPICHANGED
            if (msg == WM_SYSCOMMAND && (wp.ToInt64() & 0xfff0) == SC_MINIMIZE)
            {
                handled = true;
                CollapseToTray(false);
            }
            else if (msg == 5 && wp.ToInt64() == 1) // WM_SIZE, SIZE_MINIMIZED
            {
                _minimizing = true;
                SyncMaterial(false);
                QueueReconcile();
            }
            else if (msg == WM_WINDOWPOSCHANGING && (_normalizing || (!_changingVisibility && _sinceHide.IsRunning &&
                     _sinceHide.ElapsedMilliseconds < 2400 && !NativeVisible)))
            {
                // Desk polls up to 35 x 50ms, then sends SW_SHOW and SWP_SHOWWINDOW.
                // Reject the stale tail of that click. A fresh anchor or tray open wins.
                var pos = (WindowPos)Marshal.PtrToStructure(lp, typeof(WindowPos));
                if ((pos.flags & SWP_SHOWWINDOW) != 0 && (_normalizing || AnchorStamp() == _hiddenAnchor))
                {
                    pos.flags = (pos.flags & ~SWP_SHOWWINDOW) | 0x10; // NOACTIVATE
                    Marshal.StructureToPtr(pos, lp, false);
                }
            }
            else if (msg == WM_WINDOWPOSCHANGING && _deskAnchor != null && !_userPlaced &&
                     WindowState == WindowState.Normal && NativeVisible)
            {
                // Desk 2.3 also applies a move-only workBottom clamp after opening.
                // Match only that exact placement, leaving user moves and maximize alone.
                var pos = (WindowPos)Marshal.PtrToStructure(lp, typeof(WindowPos));
                if ((pos.flags & 3) == 1 && _deskAnchor.Dock - _deskAnchor.Gap > _deskAnchor.Bottom)
                {
                    var frame = _deskAnchor.Place(Scale);
                    if (pos.x == (int)Math.Round(frame.X * Scale) &&
                        pos.y == _deskAnchor.Bottom - (int)Math.Round(frame.Height * Scale))
                    {
                        pos.y = (int)Math.Round(frame.Top * Scale);
                        Marshal.StructureToPtr(pos, lp, false);
                    }
                }
            }
            else if (msg == WM_WINDOWPOSCHANGED)
            {
                var pos = (WindowPos)Marshal.PtrToStructure(lp, typeof(WindowPos));
                if ((pos.flags & SWP_HIDEWINDOW) != 0 && !_changingVisibility) MarkHidden(false);
                if (NativeVisible) _sinceHide.Reset();
                SyncMaterial(NativeVisible);
                if ((pos.flags & (SWP_HIDEWINDOW | SWP_SHOWWINDOW)) != 0) QueueReconcile();
            }
            else if (msg == 0x001A || msg == 0x031E) // settings / DWM change
            {
                Dispatcher.BeginInvoke(new Action(delegate
                {
                    if (!_isGlass || _isExiting) return;
                    if (Material == null && _glassDark != !Personalization("AppsUseLightTheme", true)) RebuildUiPreservingTab(_activeTab);
                    else ApplyMaterial();
                }));
            }
            return IntPtr.Zero;
        }
    }
}
