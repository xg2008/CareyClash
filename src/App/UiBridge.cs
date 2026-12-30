using System;
using System.Globalization;
using System.IO;
using CareyClash.Shared;
using Path = System.IO.Path;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Media;
using System.Windows.Threading;
using Windows.Data.Json;

namespace CareyClash.App
{
    // Bridge v1 is a read-only, bounded visual protocol. Never deserialize AppSettings here.
    internal sealed class DeskMaterial
    {
        internal Color Surface, Elevated, Well, Card, Top, Bottom, Divider, Accent, Primary, Secondary;
        internal double Corner, CardRadius, Opacity, Depth;
        internal bool Dark;
        internal string Blur, Key;
        internal bool Live { get { return Blur == "acrylic" || (Blur == "backdrop" && Opacity < 1); } }

        static Color Rgba(JsonObject o, string key)
        {
            string value = o.GetNamedString(key + "Rgba");
            uint n;
            if (value.Length != 9 || value[0] != '#' ||
                !uint.TryParse(value.Substring(1), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out n))
                throw new FormatException(key);
            return Color.FromArgb((byte)n, (byte)(n >> 24), (byte)(n >> 16), (byte)(n >> 8));
        }

        internal static double Number(JsonObject o, string key, double min, double max)
        {
            double n = o.GetNamedNumber(key);
            if (!(n >= min && n <= max)) throw new FormatException(key);
            return n;
        }

        internal static DeskMaterial Parse(JsonObject o)
        {
            return new DeskMaterial {
                Surface = Rgba(o,"surface"), Elevated = Rgba(o,"elevated"), Well = Rgba(o,"recessedWell"),
                Card = Rgba(o,"cardBg"), Top = Rgba(o,"borderTop"), Bottom = Rgba(o,"borderBottom"),
                Divider = Rgba(o,"divider"), Accent = Rgba(o,"accent"),
                Primary = Rgba(o,"textPrimary"), Secondary = Rgba(o,"textSecondary"),
                Corner = Number(o,"cornerRadiusPx",0,512), CardRadius = Number(o,"cardRadiusPx",0,256),
                Opacity = Number(o,"glassOpacity",0,1), Depth = Number(o,"tactileDepth",0,1),
                Dark = o.GetNamedBoolean("dark"), Blur = o.GetNamedString("blurMode"), Key = o.Stringify()
            };
        }
    }

    internal sealed class DeskAnchor
    {
        internal int Center, Dock, Gap, Left, Right, Top, Bottom;
        static int Pixel(JsonObject o, string key)
        {
            double n = DeskMaterial.Number(o,key,-1000000,1000000);
            if (n != Math.Truncate(n)) throw new FormatException(key);
            return (int)n;
        }

        internal static DeskAnchor Parse(JsonObject o)
        {
            var w = o.GetNamedObject("workArea");
            var a = new DeskAnchor {
                Center = Pixel(o,"centerX"), Dock = Pixel(o,"dockTopY"), Gap = Pixel(o,"gapPx"),
                Left = Pixel(w,"left"), Top = Pixel(w,"top"), Right = Pixel(w,"right"), Bottom = Pixel(w,"bottom")
            };
            if (a.Gap < 0 || a.Gap > 256 || a.Right-a.Left < 100 || a.Dock-a.Gap-a.Top < 100 ||
                a.Bottom <= a.Top || a.Center < a.Left || a.Center > a.Right || a.Dock > a.Bottom+512)
                throw new FormatException("workArea");
            return a;
        }

        internal Rect Place(double scale)
        {
            // Round the requested WPF size once, then clamp entirely in device pixels.
            double width = Math.Min(Math.Round(392*scale), Right-Left-16);
            double bottom = Dock-Gap;
            double height = Math.Min(Math.Round(736*scale), bottom-Top-8);
            double x = Math.Max(Left+8, Math.Min(Center-Math.Floor(width/2), Right-width-8));
            return new Rect(x/scale, (bottom-height)/scale, width/scale, height/scale);
        }
    }

    internal sealed class DeskSnapshot
    {
        internal DeskMaterial Material;
        internal DeskAnchor Anchor;
        internal static DeskSnapshot Read(string path)
        {
            var result = new DeskSnapshot();
            try
            {
                string raw;
                using (var f = new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read | FileShare.Delete))
                {
                    if (f.Length > 65536) return result;
                    using (var reader = new StreamReader(f,new UTF8Encoding(false,true))) raw = reader.ReadToEnd();
                }
                var json = JsonObject.Parse(raw);
                if (json.GetNamedNumber("schemaVersion") != 1) return result;
                // An invalid monitor must not invalidate a usable palette, or vice versa.
                try { result.Anchor = DeskAnchor.Parse(json.GetNamedObject("anchor")); } catch (Exception) { }
                result.Material = DeskMaterial.Parse(json.GetNamedObject("material"));
            }
            catch (Exception) { } // Optional producer, stale versions and malformed snapshots are harmless.
            return result;
        }
    }

    public partial class MainWindow
    {
        private static readonly string BridgePath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"CareyDesk","ui-bridge.json");
        internal static DeskMaterial Material;
        private DeskAnchor _deskAnchor;
        private EventWaitHandle _bridgeEvent;
        private RegisteredWaitHandle _bridgeWait;
        private FileSystemWatcher _bridgeWatcher;
        private int _bridgePending;
        private bool _userPlaced;
        private static double _pixelScale = 1;
        private static double ShellRadius { get { return Material == null ? 11 : Material.Corner/_pixelScale; } }
        private static double CardRadius(double original) { return Material == null ? original : Material.CardRadius/_pixelScale; }
        private static Brush Edge { get { return new LinearGradientBrush(Material.Top,Material.Bottom,90); } }
        private static Brush Raised { get { return new LinearGradientBrush(Material.Elevated,Material.Card,90); } }
        private static Brush AccentInk
        {
            get
            {
                var c = ColIosBlue;
                return (c.ScR*.2126+c.ScG*.7152+c.ScB*.0722) > .179 ? Brushes.Black : Brushes.White;
            }
        }

        private void StartBridge()
        {
            try
            {
                _bridgeEvent = new EventWaitHandle(false,EventResetMode.AutoReset,@"Local\CareyDeskUiBridgeChanged");
                _bridgeWait = ThreadPool.RegisterWaitForSingleObject(_bridgeEvent,delegate { QueueBridge(); },null,Timeout.Infinite,false);
            }
            catch (Exception) { }
            Closed += delegate {
                if (_bridgeWait != null) _bridgeWait.Unregister(null);
                if (_bridgeEvent != null) _bridgeEvent.Dispose();
                if (_bridgeWatcher != null) _bridgeWatcher.Dispose();
            };
            RefreshBridge(false);
        }

        private void WatchBridge()
        {
            if (_bridgeWatcher != null) return;
            string dir = Path.GetDirectoryName(BridgePath);
            if (!Directory.Exists(dir)) return;
            try
            {
                var watcher = new FileSystemWatcher(dir,Path.GetFileName(BridgePath));
                watcher.Changed += delegate { QueueBridge(); };
                watcher.Created += delegate { QueueBridge(); };
                watcher.Deleted += delegate { QueueBridge(); };
                watcher.Renamed += delegate { QueueBridge(); };
                watcher.Error += delegate { QueueBridge(); };
                watcher.EnableRaisingEvents = true;
                _bridgeWatcher = watcher;
            }
            catch (Exception) { }
        }

        private void QueueBridge()
        {
            if (Dispatcher.HasShutdownStarted || Interlocked.Exchange(ref _bridgePending,1) != 0) return;
            Dispatcher.BeginInvoke(DispatcherPriority.Background,new Action(delegate {
                Interlocked.Exchange(ref _bridgePending,0);
                if (_isExiting) return;
                RefreshBridge(false);
                if (NativeVisible && !_userPlaced && WindowState == WindowState.Normal && _deskAnchor != null)
                    PositionNearTray();
            }));
        }

        private void RefreshBridge(bool force)
        {
            WatchBridge();
            var snapshot = DeskSnapshot.Read(BridgePath);
            _deskAnchor = snapshot.Anchor;
            var next = _themeMode == "desk" ? snapshot.Material : null;
            double scale = _source == null ? 1 : Scale;
            bool changed = (next == null ? null : next.Key) != (Material == null ? null : Material.Key)
                || (next != null && scale != _pixelScale);
            _pixelScale = scale;
            Material = next;
            if ((changed || force) && _shell != null) RebuildUiPreservingTab(_activeTab);
        }

        private void SelectAppearance(string mode)
        {
            if (_themeMode == mode) return;
            _settings.ThemeMode = mode == "glass" ? "manual-glass" : mode;
            _settings.GlassDefaultApplied = true;
            SettingsStore.Save(_settings);
            _themeMode = mode;
            RefreshBridge(true);
        }
    }
}

