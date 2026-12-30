using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;
using CareyClash.Shared;
using WpfBrush = System.Windows.Media.Brush;
using WpfColor = System.Windows.Media.Color;
using WpfBrushes = System.Windows.Media.Brushes;
using WpfPoint = System.Windows.Point;
using WpfPath = System.Windows.Shapes.Path;
using LinearGradientBrush = System.Windows.Media.LinearGradientBrush;

namespace CareyClash.App
{
    public partial class MainWindow : Window, Forms.IWin32Window
    {
        IntPtr Forms.IWin32Window.Handle { get { return new System.Windows.Interop.WindowInteropHelper(this).Handle; } }
        private Button _retryDownload;
        private TextBlock _nodeStatus;
        private bool _applyingDefault;
        private AppSettings _settings;
        private readonly CoreClient _client = new CoreClient();
        private DaemonStatus _status = new DaemonStatus();
        private List<ProxyNodeInfo> _nodes = new List<ProxyNodeInfo>();
        private List<ProxyNodeInfo> _aiNodes = new List<ProxyNodeInfo>();
        private List<RecommendedNode> _pinnedTop5 = new List<RecommendedNode>();
        private string _activeGroup = "CareyProxy";
        private string _currentNode = "";
        private string _currentAiNode = "";
        private int _currentDelay = -1;
        private bool _isPinned = false;
        private bool _isExiting = false;
        private bool _isBusy = false;
        private bool _modalOpen = false;
        private int _activeTab = 0; // 0=Home, 1=Nodes, 2=Audit(Claude), 3=Settings
        private bool _startupAuditDone = false;

        private System.Windows.Forms.NotifyIcon _trayIcon;
        private System.Windows.Forms.ContextMenuStrip _trayMenu;
        private DispatcherTimer _pollTimer;
        private Style _iosToggleStyle;

        // Pages
        private ScrollViewer _pageHome;
        private Grid _pageNodes;
        private ScrollViewer _pageAudit;
        private ScrollViewer _pageSettings;

        // Top controls
        private Border _btnPin;
        private TextBlock _txtSubBadge;

        // Home controls
        private Ellipse _orbHalo;
        private Border _orbOuter;
        private WpfPath _orbPowerIcon;
        private TextBlock _txtOrbState;
        private CitySkylineControl _skyline;
        private TextBlock _txtHeroNode;
        private Border _conflictStatusBar;
        private TextBlock _txtConflictBarMsg;
        private Border _aiDriftAlertBar;
        private TextBlock _txtAiDriftMsg;
        private Border _btnHomeAiIpLock;
        private TextBlock _txtHomeAiIpLock;
        private string _lastKnownAiIp = "--";
        private TextBlock _txtHomeAiNode;
        private TextBlock _txtHomeAiIp;
        private TextBlock _txtHomeAiDelay;
        private TextBlock _txtHomeDlNode;
        private TextBlock _txtHomeDlIp;
        private TextBlock _txtHomeDlDelay;
        private PipelineHealth _pipeline = new PipelineHealth();
        private Border _pipeNodeApp;
        private Border _pipeNodeCore;
        private Border _pipeNodeProxy;
        private Grid _pipeLink1Ok;
        private Grid _pipeLink1Fail;
        private Grid _pipeLink2Ok;
        private Grid _pipeLink2Fail;
        private string _lastIpFetchKey = "";
        private bool _ipFetchInFlight = false;
        private TextBlock _txtCardStatsValue;
        private TextBlock _txtCardRulesValue;
        private TextBlock _txtCardModeValue;

        // Nodes controls
        private int _nodeSubTab = 0; // 0=AI代理通道, 1=下载代理通道
        private Border _btnSubTabGoogle;
        private TextBlock _txtSubTabGoogle;
        private Border _btnSubTabAirport;
        private TextBlock _txtSubTabAirport;
        private StackPanel _nodesListStack;
        private TextBlock _txtTestAllLabel;

        // Cached 3-state calligraphy C tray icons (with 12-frame rising rainbow water-fill + splash animation)
        private System.Drawing.Icon _icoDisconnected;
        private System.Drawing.Icon[] _icoConnectingFrames;
        private System.Drawing.Icon _icoConnected;
        private DispatcherTimer _trayAnimTimer;
        private int _trayAnimFrame = 0;
        private int _lastTrayState = -1;

        // Claude Audit page controls
        private TextBlock _txtAuditSummary;
        private TextBlock _txtAuditSub;
        private Border _auditBanner;
        private StackPanel _auditItemsStack;
        private TextBlock _txtReAuditLabel;

        // Settings controls
        private TextBox _txtSubInput;
        private TextBox _txtGoogleSubInput;
        private TextBlock _txtImportBtnLabel;
        private TextBlock _txtServiceBadge;
        private TextBox _txtTrustedWifi;
        private TextBlock _txtCurrentWifiLabel;
        private TextBox _txtRuleCmd;
        private StackPanel _recentDomainsStack;
        private StackPanel _suggestionsStack;
        private ToggleButton _tglTun;
        private ToggleButton _tglStrictRoute;
        private ToggleButton _tglDisableSysProxy;
        private ToggleButton _tglAutoHeal;
        private ToggleButton _tglBlockQuic;
        private ToggleButton _tglAutoStart;
        private ToggleButton _tglAllowLan;
        private ToggleButton _tglServerMode;
        private ToggleButton _tglHighAvailRelay;
        private ToggleButton _tglKillSwitch;
        private ToggleButton _tglSovereigntyGuard;
        private TextBlock _txtAiGuardSettingBadge;
        private bool _suppressToggleEvents = false;

        // Bottom 4-tab bar
        private readonly Border[] _tabButtons = new Border[4];
        private TextBlock[] _tabIcons = new TextBlock[4];
        private TextBlock[] _tabLabels = new TextBlock[4];

        private static string _themeMode = "glass"; // desk, light, dark or glass
        private static bool _isGlass { get { return Material != null ? Material.Live : _themeMode == "glass" || _themeMode == "desk"; } }
        private static bool _isDark { get { return Material != null ? Material.Dark : _isGlass ? _glassDark : _themeMode == "dark"; } }
        private static WpfColor ColBg
        {
            get
            {
                if (Material != null) return Material.Surface;
                if (_isGlass) return _isDark ? WpfColor.FromArgb(47, 0, 0, 0) : WpfColor.FromArgb(98, 255, 255, 255);
                return _isDark ? WpfColor.FromRgb(24, 24, 28) : WpfColor.FromRgb(242, 244, 248);
            }
        }
        private static WpfColor ColCard
        {
            get
            {
                if (Material != null) return Material.Card;
                if (_isGlass) return _isDark ? WpfColor.FromArgb(23, 255, 255, 255) : WpfColor.FromArgb(126, 255, 255, 255);
                return _isDark ? WpfColor.FromRgb(36, 36, 42) : WpfColor.FromRgb(255, 255, 255);
            }
        }
        private static WpfColor ColTextPrimary { get { if (Material != null) return Material.Primary; return _isDark ? WpfColor.FromRgb(248, 250, 252) : WpfColor.FromRgb(23, 27, 38); } }
        private static WpfColor ColTextSub { get { if (Material != null) return Material.Secondary; return _isGlass ? (_isDark ? WpfColor.FromRgb(206, 211, 220) : WpfColor.FromRgb(67, 76, 91)) : (_isDark ? WpfColor.FromRgb(156, 163, 175) : WpfColor.FromRgb(126, 136, 154)); } }
        private static WpfColor ColIosBlue { get { if (Material != null) return Material.Accent; return _isGlass ? (_isDark ? WpfColor.FromRgb(136, 193, 255) : WpfColor.FromRgb(0, 87, 176)) : WpfColor.FromRgb(0, 122, 255); } }
        private static WpfColor ColActionBlue { get { return Material != null ? Material.Accent : WpfColor.FromRgb(0, 104, 213); } }
        private static readonly WpfColor ColEmerald = WpfColor.FromRgb(16, 185, 129);
        private static readonly WpfColor ColTeal = WpfColor.FromRgb(15, 118, 110);
        private static readonly WpfColor ColAmber = WpfColor.FromRgb(245, 158, 11);
        private static readonly WpfColor ColRose = WpfColor.FromRgb(244, 63, 94);
        private static WpfColor ColDivider
        {
            get
            {
                if (Material != null) return Material.Divider;
                if (_isGlass) return _isDark ? WpfColor.FromArgb(34, 255, 255, 255) : WpfColor.FromArgb(27, 20, 31, 44);
                return _isDark ? WpfColor.FromRgb(55, 55, 64) : WpfColor.FromRgb(238, 240, 245);
            }
        }

        private static string NormalizeThemeMode(string mode)
        {
            if (string.Equals(mode, "light", StringComparison.OrdinalIgnoreCase)) return "light";
            if (string.Equals(mode, "dark", StringComparison.OrdinalIgnoreCase)) return "dark";
            return mode == "manual-glass" ? "glass" : "desk";
        }

        public MainWindow(bool startSilent)
        {
            _settings = SettingsStore.Load();
            _themeMode = NormalizeThemeMode(_settings.ThemeMode);

            bool uiUpgrade = Array.IndexOf(Environment.GetCommandLineArgs(),"--ui-upgrade") >= 0;
            // Enforce auto-start and system proxy disabled on launch per user preferences
            if (!uiUpgrade && _settings.DisableSystemProxy) _client.DisableWindowsSystemProxy();
            if (!uiUpgrade && _settings.AutoStartEnabled) EnsureAutoStartRegistry(true);

            Title = "CareyClash v" + AppSettings.AppVersion + " · " + _settings.EditionLabel();
            Width = 392;
            Height = 736;
            WindowStyle = WindowStyle.None;
            AllowsTransparency = false;
            UseLayoutRounding = true;
            Background = WpfBrushes.Transparent;
            ResizeMode = ResizeMode.NoResize;
            ShowInTaskbar = false;
            Topmost = true;
            FontFamily = new System.Windows.Media.FontFamily("Microsoft YaHei UI, Segoe UI");

            _iosToggleStyle = CreateIosToggleStyle();
            ModalTheme.AnchorWindow = this;
            ModalTheme.OnExternalClickMinimize = delegate { if (!_isPinned && IsVisible) CollapseToTray(true); };

            StartBridge();
            BuildUi();
            SetupTray();
            PositionNearTray();

            SystemEvents.PowerModeChanged += OnSystemPowerModeChanged;
            Deactivated += OnWindowDeactivated;

            _pollTimer = new DispatcherTimer();
            _pollTimer.Interval = TimeSpan.FromSeconds(3.5);
            _pollTimer.Tick += delegate { RefreshStateAsync(); };
            _pollTimer.Start();StartFeatureClock();

            RefreshStateAsync();
            if(!uiUpgrade && Array.IndexOf(Environment.GetCommandLineArgs(),"--upgraded")<0)AutoSyncSubscriptionOnStartupAsync();

            // Check weekly rule suggestion schedule on startup
            if (!uiUpgrade) CheckWeeklyHabitSchedule();
        }

        private void PositionNearTray()
        {
            if (_userPlaced || WindowState != WindowState.Normal) return;
            if (_deskAnchor != null && _source != null)
            {
                Rect frame = _deskAnchor.Place(Scale);
                Width = frame.Width;
                Height = frame.Height;
                Left = frame.Left;
                Top = frame.Top;
                return;
            }
            Width = 392;
            var wa = SystemParameters.WorkArea;
            try
            {
                string local = System.IO.Path.Combine(System.IO.Path.GetDirectoryName(BridgePath),"clash-anchor.json");
                string anchorPath = File.GetLastWriteTimeUtc(local) > File.GetLastWriteTimeUtc(AnchorPath) ? local : AnchorPath;
                if (File.Exists(anchorPath))
                {
                    var fi = new FileInfo(anchorPath);
                    bool deskRunning = Process.GetProcessesByName("CareyDesk").Length > 0
                        || Process.GetProcessesByName("smooth-shell").Length > 0;
                    if (deskRunning || (DateTime.UtcNow - fi.LastWriteTimeUtc).TotalMinutes <= 10)
                    {
                        string raw = File.ReadAllText(anchorPath, System.Text.Encoding.UTF8);
                        var ser = new System.Web.Script.Serialization.JavaScriptSerializer();
                        var obj = ser.Deserialize<Dictionary<string, object>>(raw);
                        if (obj != null && obj.ContainsKey("iconCx") && obj.ContainsKey("barTop"))
                        {
                            double iconCxPx = Convert.ToDouble(obj["iconCx"]);
                            double barTopPx = Convert.ToDouble(obj["barTop"]);
                            double scaleX = 1.0, scaleY = 1.0;
                            try
                            {
                                var src = PresentationSource.FromVisual(this);
                                if (src != null && src.CompositionTarget != null)
                                {
                                    scaleX = src.CompositionTarget.TransformToDevice.M11;
                                    scaleY = src.CompositionTarget.TransformToDevice.M22;
                                }
                            }
                            catch { }
                            if (scaleX <= 0.1) scaleX = 1.0;
                            if (scaleY <= 0.1) scaleY = 1.0;

                            double iconCx = iconCxPx / scaleX;
                            double barTop = barTopPx / scaleY;
                            double left = obj.ContainsKey("workLeft") ? Convert.ToDouble(obj["workLeft"]) / scaleX :
                                (obj.ContainsKey("screenLeft") ? Convert.ToDouble(obj["screenLeft"]) / scaleX : wa.Left);
                            double top = obj.ContainsKey("workTop") ? Convert.ToDouble(obj["workTop"]) / scaleY :
                                (obj.ContainsKey("screenTop") ? Convert.ToDouble(obj["screenTop"]) / scaleY : wa.Top);
                            double right = obj.ContainsKey("workRight") ? Convert.ToDouble(obj["workRight"]) / scaleX :
                                left + (obj.ContainsKey("screenWidth") ? Convert.ToDouble(obj["screenWidth"]) / scaleX : wa.Width);
                            // Match Desk's physical-pixel clamp so its second pass cannot move the popup.
                            double minX = left + 8 / scaleX;
                            Left = Math.Max(minX, Math.Min(iconCx - Width / 2, right - Width - 8 / scaleX));
                            double gap = obj.ContainsKey("gapPx") ? Convert.ToDouble(obj["gapPx"]) : 10;
                            double room = barTop - top - (8 + gap) / scaleY;
                            if (room <= 0 || gap < 0 || gap > 256) throw new FormatException();
                            Height = Math.Min(736, room);
                            Top = barTop - Height - gap / scaleY;
                            return;
                        }
                    }
                }
            }
            catch { }
            Height = Math.Min(736, Math.Max(420, wa.Height - 32));
            Left = wa.Right - Width - 16;
            Top = wa.Bottom - Height - 16;
        }

        private void OnWindowDeactivated(object sender, EventArgs e)
        {
            // Auto-hide to tray on clicking desktop or any other window across ALL tabs (unless pinned or modal open)
            if (!_isPinned && !_modalOpen && IsVisible && NativeVisible)
            {
                CollapseToTray(true);
            }
        }

        private void SetupTray()
        {
            _trayMenu = new System.Windows.Forms.ContextMenuStrip();
            _trayMenu.Items.Add("打开 CareyClash", null, delegate { Dispatcher.Invoke(new Action(ShowAndActivate)); });
            _trayMenu.Items.Add("打开 Claude 节点质检", null, delegate
            {
                Dispatcher.Invoke(new Action(delegate { ShowAndActivate(); SwitchTab(2); RunClaudeAuditAsync(); }));
            });
            _trayMenu.Items.Add("立即网络巡检", null, delegate { RunBackground(delegate { _client.TriggerHeal(_settings); RefreshStateAsync(); }); });
            _trayMenu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
            _trayMenu.Items.Add("退出托盘界面", null, delegate
            {
                _isExiting = true;
                _trayIcon.Visible = false;
                if (!_status.ServiceReachable) _client.StopLocalCore();
                Application.Current.Shutdown();
            });

            _icoDisconnected = CreateCalligraphyCTrayIcon(0, 0);
            _icoConnectingFrames = new System.Drawing.Icon[12];
            for (int f = 0; f < _icoConnectingFrames.Length; f++)
            {
                _icoConnectingFrames[f] = CreateCalligraphyCTrayIcon(1, f);
            }
            _icoConnected = CreateCalligraphyCTrayIcon(2, 0);
            _lastTrayState = 0;

            _trayAnimTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(95) };
            _trayAnimTimer.Tick += delegate
            {
                if (_trayIcon == null || _lastTrayState != 1 || _icoConnectingFrames == null || _icoConnectingFrames.Length == 0)
                {
                    _trayAnimTimer.Stop();
                    return;
                }
                _trayAnimFrame = (_trayAnimFrame + 1) % _icoConnectingFrames.Length;
                _trayIcon.Icon = _icoConnectingFrames[_trayAnimFrame];
            };

            _trayIcon = new System.Windows.Forms.NotifyIcon();
            _trayIcon.Text = "CareyClash · 稳连守护";
            _trayIcon.Icon = _icoDisconnected;
            _trayIcon.ContextMenuStrip = _trayMenu;
            _trayIcon.Visible = true;
            _trayIcon.MouseClick += delegate(object s, System.Windows.Forms.MouseEventArgs e)
            {
                if (e.Button == System.Windows.Forms.MouseButtons.Left)
                {
                    Dispatcher.Invoke(new Action(TogglePanel));
                }
            };
        }

        private void UpdateTrayIconState(bool connected, bool connecting)
        {
            if (_trayIcon == null) return;
            int state = connecting ? 1 : (connected ? 2 : 0);
            if (state == _lastTrayState) return;
            _lastTrayState = state;
            if (state == 1)
            {
                _trayAnimFrame = 0;
                if (_icoConnectingFrames != null && _icoConnectingFrames.Length > 0) _trayIcon.Icon = _icoConnectingFrames[0];
                if (_trayAnimTimer != null) _trayAnimTimer.Start();
            }
            else
            {
                if (_trayAnimTimer != null) _trayAnimTimer.Stop();
                _trayIcon.Icon = (state == 2) ? _icoConnected : _icoDisconnected;
            }
        }

        private static System.Drawing.FontFamily ResolveBrushFontFamily()
        {
            string[] candidates = new[] { "STXingkai", "华文行楷", "Brush Script MT", "FZShuTi", "方正舒体", "KaiTi", "楷体", "Segoe Script", "Georgia" };
            var installed = new System.Drawing.Text.InstalledFontCollection();
            foreach (string c in candidates)
            {
                foreach (var ff in installed.Families)
                {
                    if (string.Equals(ff.Name, c, StringComparison.OrdinalIgnoreCase)) return ff;
                }
            }
            return System.Drawing.FontFamily.GenericSerif;
        }

        private static System.Drawing.Drawing2D.LinearGradientBrush CreateRainbowTileBrush(RectangleF rect)
        {
            var rb = new System.Drawing.Drawing2D.LinearGradientBrush(
                rect,
                System.Drawing.Color.FromArgb(255, 255, 59, 48),
                System.Drawing.Color.FromArgb(255, 175, 82, 222),
                135f);
            var cb = new ColorBlend();
            cb.Colors = new[]
            {
                System.Drawing.Color.FromArgb(255, 255, 59, 48),
                System.Drawing.Color.FromArgb(255, 255, 149, 0),
                System.Drawing.Color.FromArgb(255, 255, 204, 0),
                System.Drawing.Color.FromArgb(255, 52, 199, 89),
                System.Drawing.Color.FromArgb(255, 0, 199, 190),
                System.Drawing.Color.FromArgb(255, 0, 122, 255),
                System.Drawing.Color.FromArgb(255, 175, 82, 222)
            };
            cb.Positions = new[] { 0f, 0.166f, 0.333f, 0.5f, 0.666f, 0.833f, 1f };
            rb.InterpolationColors = cb;
            return rb;
        }

        private static Bitmap _cachedLogoColor;
        private static Bitmap _cachedLogoGray;

        private static void EnsureLogoBitmapsLoaded()
        {
            if (_cachedLogoColor != null) return;
            try
            {
                Bitmap raw = null;
                var asm = System.Reflection.Assembly.GetExecutingAssembly();
                using (var s = asm.GetManifestResourceStream("careyclash_logo.png"))
                {
                    if (s != null)
                    {
                        using (var img = System.Drawing.Image.FromStream(s))
                        {
                            raw = new Bitmap(img);
                        }
                    }
                }
                if (raw == null)
                {
                    string diskPath = System.IO.Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "assets", "careyclash_logo.png");
                    if (System.IO.File.Exists(diskPath))
                    {
                        using (var img = System.Drawing.Image.FromFile(diskPath))
                        {
                            raw = new Bitmap(img);
                        }
                    }
                }
                if (raw == null) return;

                _cachedLogoColor = raw;
                var gray = new Bitmap(raw.Width, raw.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
                using (var gg = Graphics.FromImage(gray))
                {
                    var cm = new System.Drawing.Imaging.ColorMatrix(new float[][]
                    {
                        new float[] { 0.28f, 0.28f, 0.28f, 0f, 0f },
                        new float[] { 0.56f, 0.56f, 0.56f, 0f, 0f },
                        new float[] { 0.14f, 0.14f, 0.14f, 0f, 0f },
                        new float[] { 0f,    0f,    0f,    0.88f, 0f },
                        new float[] { -0.06f, -0.05f, -0.03f, 0f, 1f }
                    });
                    using (var ia = new System.Drawing.Imaging.ImageAttributes())
                    {
                        ia.SetColorMatrix(cm);
                        gg.DrawImage(raw, new System.Drawing.Rectangle(0, 0, raw.Width, raw.Height), 0, 0, raw.Width, raw.Height, GraphicsUnit.Pixel, ia);
                    }
                }
                _cachedLogoGray = gray;
            }
            catch { }
        }

        // state: 0 = disconnected (frosted silver-gray glass logo), 1 = connecting (rising liquid wave revealing vibrant rainbow C + dual-channel cyan-violet glow & splash droplets), 2 = connected (full-color frosted glass rainbow C logo)
        private static System.Drawing.Icon CreateCalligraphyCTrayIcon(int state, int frame)
        {
            const int sz = 32;
            EnsureLogoBitmapsLoaded();

            var bmp = new Bitmap(sz, sz, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.CompositingQuality = CompositingQuality.HighQuality;
                g.Clear(System.Drawing.Color.Transparent);

                float pad = sz * 0.03f;
                float w = sz - pad * 2f;
                float r = w * 0.23f;
                float d = r * 2f;
                var tileRect = new RectangleF(pad, pad, w, w);

                if (_cachedLogoColor != null && _cachedLogoGray != null)
                {
                    if (state == 2)
                    {
                        // Connected: full-color frosted glass 7-color brushstroke C (1:1 identical to careyclash.ico)
                        g.DrawImage(_cachedLogoColor, 0, 0, sz, sz);
                    }
                    else if (state == 0)
                    {
                        // Disconnected: frosted silver-gray glass logo
                        g.DrawImage(_cachedLogoGray, 0, 0, sz, sz);
                    }
                    else
                    {
                        // Connecting: frosted silver-gray base + rising dual-channel water wave revealing full-color rainbow C
                        g.DrawImage(_cachedLogoGray, 0, 0, sz, sz);

                        using (var tilePath = new GraphicsPath())
                        {
                            tilePath.AddArc(pad, pad, d, d, 180f, 90f);
                            tilePath.AddArc(pad + w - d, pad, d, d, 270f, 90f);
                            tilePath.AddArc(pad + w - d, pad + w - d, d, d, 0f, 90f);
                            tilePath.AddArc(pad, pad + w - d, d, d, 90f, 90f);
                            tilePath.CloseFigure();

                            var clipState = g.Save();
                            g.SetClip(tilePath);

                            float fillRatio = 0.14f + 0.80f * (frame / 11f);
                            float waterY = pad + w * (1f - fillRatio);
                            double phase = frame * 0.85;

                            var wavePts = new List<PointF>();
                            for (int xi = 0; xi <= sz; xi += 2)
                            {
                                float wy = waterY + (float)(Math.Sin(xi * 0.40 + phase) * 1.9 + Math.Cos(xi * 0.24 - phase * 0.7) * 0.7);
                                wavePts.Add(new PointF(xi, wy));
                            }

                            using (var waterPath = new GraphicsPath())
                            {
                                waterPath.AddLines(wavePts.ToArray());
                                waterPath.AddLine(sz, sz, 0, sz);
                                waterPath.CloseFigure();

                                var waveClip = g.Save();
                                g.SetClip(waterPath, CombineMode.Intersect);
                                // Reveal vibrant full-color frosted glass rainbow C below the rising water surface
                                g.DrawImage(_cachedLogoColor, 0, 0, sz, sz);
                                // Subtle purple-to-cyan dual-channel liquid sheen matching the logo's glass ribbon
                                using (var sheenBrush = new System.Drawing.Drawing2D.LinearGradientBrush(
                                    tileRect,
                                    System.Drawing.Color.FromArgb(46, 134, 108, 255),
                                    System.Drawing.Color.FromArgb(46, 56, 206, 232),
                                    0f))
                                {
                                    g.FillRectangle(sheenBrush, tileRect);
                                }
                                g.Restore(waveClip);
                            }

                            // Crisp luminous cyan-white foam crest along the rising wave
                            using (var glowPen = new System.Drawing.Pen(System.Drawing.Color.FromArgb(145, 72, 202, 245), 2.2f))
                            {
                                g.DrawLines(glowPen, wavePts.ToArray());
                            }
                            using (var foamPen = new System.Drawing.Pen(System.Drawing.Color.FromArgb(225, 255, 255, 255), 1.0f))
                            {
                                g.DrawLines(foamPen, wavePts.ToArray());
                            }

                            // Sparkling cyan-white water droplets leaping above the rising wave
                            using (var dropHalo = new SolidBrush(System.Drawing.Color.FromArgb(145, 72, 202, 245)))
                            using (var dropCore = new SolidBrush(System.Drawing.Color.FromArgb(235, 255, 255, 255)))
                            {
                                float d1x = 7f + ((frame * 3) % 16);
                                float d1y = waterY - 2.8f - (float)Math.Abs(Math.Sin(phase * 1.4)) * 2.8f;
                                float d2x = 22f - ((frame * 2) % 14);
                                float d2y = waterY - 2.2f - (float)Math.Abs(Math.Cos(phase * 1.2)) * 2.5f;
                                float d3x = 14f + (float)Math.Sin(phase) * 4.8f;
                                float d3y = waterY - 3.8f - (float)Math.Abs(Math.Sin(phase * 0.9)) * 2.1f;

                                g.FillEllipse(dropHalo, d1x - 0.5f, d1y - 0.5f, 3.0f, 3.0f);
                                g.FillEllipse(dropCore, d1x, d1y, 2.0f, 2.0f);
                                g.FillEllipse(dropHalo, d2x - 0.4f, d2y - 0.4f, 2.5f, 2.5f);
                                g.FillEllipse(dropCore, d2x, d2y, 1.7f, 1.7f);
                                g.FillEllipse(dropCore, d3x, d3y, 1.5f, 1.5f);
                            }

                            g.Restore(clipState);
                        }
                    }

                    return System.Drawing.Icon.FromHandle(bmp.GetHicon());
                }

                // Fallback procedural icon if careyclash_logo.png is unavailable
                using (var tilePath = new GraphicsPath())
                {
                    tilePath.AddArc(pad, pad, d, d, 180f, 90f);
                    tilePath.AddArc(pad + w - d, pad, d, d, 270f, 90f);
                    tilePath.AddArc(pad + w - d, pad + w - d, d, d, 0f, 90f);
                    tilePath.AddArc(pad, pad + w - d, d, d, 90f, 90f);
                    tilePath.CloseFigure();

                    if (state == 2)
                    {
                        using (var rb = CreateRainbowTileBrush(tileRect)) { g.FillPath(rb, tilePath); }
                    }
                    else
                    {
                        using (var negBrush = new System.Drawing.Drawing2D.LinearGradientBrush(
                            tileRect,
                            System.Drawing.Color.FromArgb(245, 52, 56, 66),
                            System.Drawing.Color.FromArgb(250, 24, 26, 32),
                            135f))
                        {
                            g.FillPath(negBrush, tilePath);
                        }
                    }
                }
            }
            return System.Drawing.Icon.FromHandle(bmp.GetHicon());
        }

        private void ShowAndActivate()
        {
            _sinceHide.Reset();
            _minimizing = false;
            if (!NativeVisible) { _userPlaced = false; WindowState = WindowState.Normal; }
            RefreshBridge(false);
            PositionNearTray();
            if (IsVisible && !NativeVisible) Hide();
            Show();
            Activate();
            RefreshStateAsync();
        }

        private void BuildUi()
        {
            _glassDark = !Personalization("AppsUseLightTheme", true);
            var shell = _shell = new Border
            {
                CornerRadius = new CornerRadius(ShellRadius),
                Background = SolidSurface(),
                BorderBrush = Material != null ? Edge : new SolidColorBrush(_isGlass
                    ? (_isDark ? WpfColor.FromArgb(74, 255, 255, 255) : WpfColor.FromArgb(194, 255, 255, 255))
                    : ColDivider),
                BorderThickness = new Thickness(1)
            };
            Content = shell;
            ApplyMaterial();

            var rootGrid = new Grid();
            rootGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(46) });
            rootGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            rootGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(66) });
            shell.Child = rootGrid;

            var topGlow = new Border
            {
                CornerRadius = new CornerRadius(11, 11, 0, 0),
                IsHitTestVisible = false,
                Background = new RadialGradientBrush
                {
                    Center = new WpfPoint(0.5, 0.25),
                    GradientOrigin = new WpfPoint(0.5, 0.25),
                    RadiusX = 0.85,
                    RadiusY = 0.75,
                    GradientStops = new GradientStopCollection
                    {
                        new GradientStop(WpfColor.FromArgb(46, 129, 140, 248), 0.0),
                        new GradientStop(WpfColor.FromArgb(26, 56, 189, 248), 0.45),
                        new GradientStop(WpfColor.FromArgb(0, 242, 244, 248), 1.0)
                    }
                }
            };
            Grid.SetRowSpan(topGlow, 2);
            if (!_isGlass && Material == null) rootGrid.Children.Add(topGlow);

            // Row 0: Header Bar — Drag zone is SEPARATE from buttons so Close/Pin ALWAYS respond cleanly!
            var headerGrid = new Grid();
            Grid.SetRow(headerGrid, 0);
            rootGrid.Children.Add(headerGrid);

            var dragSurface = new Border { Background = WpfBrushes.Transparent };
            dragSurface.MouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e)
            {
                if (e.ButtonState == MouseButtonState.Pressed) { _userPlaced = true; DragMove(); }
            };
            headerGrid.Children.Add(dragSurface);

            _txtSubBadge = new TextBlock
            {
                Text = _settings.SubscriptionName,
                FontSize = 11.5,
                Foreground = new SolidColorBrush(ColTextSub),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                IsHitTestVisible = false
            };
            headerGrid.Children.Add(_txtSubBadge);

            var winBtns = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 14, 0)
            };
            headerGrid.Children.Add(winBtns);

            var pinTxt = new TextBlock { Text = "📌", FontSize = 11, Foreground = new SolidColorBrush(_isPinned ? ColIosBlue : ColTextSub), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            _btnPin = CreateHeaderCircleBtn(pinTxt, "置顶窗口（置顶后点击桌面不自动隐藏）", delegate
            {
                _isPinned = !_isPinned;
                _btnPin.Background = new SolidColorBrush(_isPinned ? WpfColor.FromArgb(55, 0, 122, 255) : (_isDark ? WpfColor.FromArgb(26, 255, 255, 255) : WpfColor.FromArgb(14, 15, 23, 42)));
                pinTxt.Foreground = new SolidColorBrush(_isPinned ? ColIosBlue : ColTextSub);
            });
            _btnPin.Margin = new Thickness(0, 0, 6, 0);
            winBtns.Children.Add(_btnPin);

            var closeTxt = new TextBlock { Text = "✕", FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextSub), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            var btnClose = CreateHeaderCircleBtn(closeTxt, "隐藏到托盘", delegate { CollapseToTray(false); });
            winBtns.Children.Add(btnClose);

            // Row 1: 4 Content Pages
            var pageHost = new Grid();
            var dock = new DockPanel();
            Grid.SetRow(dock,1);rootGrid.Children.Add(dock);
            InstallBanners(dock);dock.Children.Add(pageHost);

            var home = BuildHomePage();
            _pageHome = new ScrollViewer { Content = home, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalContentAlignment = VerticalAlignment.Stretch };
            _pageHome.SizeChanged += delegate(object sender, SizeChangedEventArgs e)
            {
                home.Height = Math.Max(576, e.NewSize.Height - home.Margin.Top - home.Margin.Bottom);
            };
            _pageNodes = BuildNodesPage();
            _pageAudit = BuildAuditPage();
            _pageSettings = BuildSettingsPage();

            pageHost.Children.Add(_pageHome);
            pageHost.Children.Add(_pageNodes);
            pageHost.Children.Add(_pageAudit);
            pageHost.Children.Add(_pageSettings);

            // Row 2: Bottom 4-Tab Bar
            var tabBar = BuildBottomTabBar();
            Grid.SetRow(tabBar, 2);
            rootGrid.Children.Add(tabBar);

            SwitchTab(0);
        }

        private Border CreateHeaderCircleBtn(UIElement content, string tooltip, Action onClick)
        {
            var b = new Border
            {
                Width = 28,
                Height = 28,
                CornerRadius = new CornerRadius(14),
                Background = new SolidColorBrush(_isDark ? WpfColor.FromArgb(26, 255, 255, 255) : WpfColor.FromArgb(14, 15, 23, 42)),
                Cursor = Cursors.Hand,
                ToolTip = tooltip,
                Child = content
            };
            b.PreviewMouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e)
            {
                e.Handled = true;
                onClick();
            };
            return b;
        }

        private Grid BuildHomePage()
        {
            var grid = new Grid { Margin = new Thickness(18, 0, 18, 8) };
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            var lblTitle = new TextBlock
            {
                Text = "CareyClash",
                FontSize = 26,
                FontWeight = FontWeights.Bold,
                Foreground = new SolidColorBrush(ColTextPrimary),
                Margin = new Thickness(2, 0, 0, 4)
            };
            Grid.SetRow(lblTitle, 0);
            grid.Children.Add(lblTitle);
            grid.Children.Add(new TextBlock { Text = "v" + AppSettings.AppVersion + " · " + _settings.EditionLabel(),
                FontSize = 11, Foreground = new SolidColorBrush(ColTextSub), HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center });

            var heroStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Stretch };
            Grid.SetRow(heroStack, 1);
            grid.Children.Add(heroStack);

            var orbCanvas = new Grid { Width = 132, Height = 132, Cursor = Cursors.Hand, HorizontalAlignment = HorizontalAlignment.Center };
            orbCanvas.MouseLeftButtonUp += delegate { OnPowerClicked(); };
            var heroLayer=new Grid();
            _skyline=new CitySkylineControl(_isDark,_isGlass);
            _skyline.ShowNode(_currentAiNode,_settings.ShowCitySkyline);
            heroLayer.Children.Add(_skyline);
            heroLayer.Children.Add(orbCanvas);
            heroStack.Children.Add(heroLayer);

            _orbHalo = new Ellipse { Width = 130, Height = 130, Fill = CreateOrbHaloBrush(false, false) };
            orbCanvas.Children.Add(_orbHalo);

            _orbOuter = new Border
            {
                Width = 96,
                Height = 96,
                CornerRadius = new CornerRadius(48),
                Background = CreateOrbSphereBrush(false, false),
                BorderBrush = new SolidColorBrush(WpfColor.FromArgb(200, 255, 255, 255)),
                BorderThickness = new Thickness(1.5),
                Effect = new DropShadowEffect { Color = WpfColor.FromRgb(100, 116, 139), BlurRadius = 22, ShadowDepth = 6, Opacity = 0.16 }
            };
            orbCanvas.Children.Add(_orbOuter);

            var orbInnerStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
            _orbOuter.Child = orbInnerStack;

            _orbPowerIcon = new WpfPath
            {
                Data = Geometry.Parse("M12,3 L12,11 M16.95,6.05 A8,8 0 1,1 7.05,6.05"),
                Stroke = new SolidColorBrush(ColTextSub),
                StrokeThickness = 2.4,
                StrokeStartLineCap = PenLineCap.Round,
                StrokeEndLineCap = PenLineCap.Round,
                Width = 24,
                Height = 24,
                Stretch = Stretch.Uniform,
                Margin = new Thickness(0, 0, 0, 5)
            };
            orbInnerStack.Children.Add(_orbPowerIcon);

            _txtOrbState = new TextBlock { Text = "未连接", FontSize = 12.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextSub), HorizontalAlignment = HorizontalAlignment.Center };
            orbInnerStack.Children.Add(_txtOrbState);

            _txtHeroNode = new TextBlock
            {
                Text = "点击按钮一键稳连",
                FontSize = 15,
                FontWeight = FontWeights.Bold,
                Foreground = new SolidColorBrush(ColTextPrimary),
                HorizontalAlignment = HorizontalAlignment.Center,
                TextTrimming = TextTrimming.CharacterEllipsis,
                MaxWidth = 310,
                Margin = new Thickness(0, 1, 0, 5)
            };
            heroStack.Children.Add(_txtHeroNode);
            _retryDownload = new Button {
                Visibility = Visibility.Collapsed, Background = WpfBrushes.Gold, Foreground = WpfBrushes.Black,
                Padding = new Thickness(6, 3, 6, 3), MaxWidth = 330, FontSize = 11, Cursor = Cursors.Hand
            };
            _retryDownload.Click += delegate { ThreadPool.QueueUserWorkItem(delegate { _client.RetryDownload(_settings); }); };
            heroStack.Children.Add(_retryDownload);

            // Multi-VPN Conflict Yellow Status Bar (hidden when healthy, clickable to reclaim core)
            _conflictStatusBar = new Border
            {
                Visibility = Visibility.Collapsed,
                Background = new SolidColorBrush(_isDark ? WpfColor.FromArgb(65, 245, 158, 11) : WpfColor.FromRgb(255, 251, 235)),
                BorderBrush = new SolidColorBrush(WpfColor.FromArgb(140, 245, 158, 11)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(12),
                Padding = new Thickness(10, 6, 8, 6),
                Margin = new Thickness(0, 0, 0, 6),
                Cursor = Cursors.Hand,
                ToolTip = "另一个代理进程已打开，CareyClash失效中，点击即可重启核心"
            };
            var conflictGrid = new Grid();
            conflictGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            conflictGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            conflictGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var yellowDot = new Ellipse { Width = 9, Height = 9, Fill = new SolidColorBrush(ColAmber), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 7, 0) };
            _txtConflictBarMsg = new TextBlock { Text = "另一个代理进程已打开，失效中", FontSize = 11.2, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(_isDark ? WpfColor.FromRgb(253, 224, 71) : WpfColor.FromRgb(180, 83, 9)), VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
            var btnTakeover = new Border
            {
                Background = new SolidColorBrush(ColAmber),
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(8, 3, 8, 3),
                Margin = new Thickness(6, 0, 0, 0),
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "重启核心", FontSize = 11, FontWeight = FontWeights.Bold, Foreground = WpfBrushes.White }
            };
            btnTakeover.MouseLeftButtonUp += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; TriggerCoreTakeover(); };
            _conflictStatusBar.MouseLeftButtonUp += delegate { TriggerCoreTakeover(); };
            Grid.SetColumn(yellowDot, 0);
            Grid.SetColumn(_txtConflictBarMsg, 1);
            Grid.SetColumn(btnTakeover, 2);
            conflictGrid.Children.Add(yellowDot);
            conflictGrid.Children.Add(_txtConflictBarMsg);
            conflictGrid.Children.Add(btnTakeover);
            _conflictStatusBar.Child = conflictGrid;
            heroStack.Children.Add(_conflictStatusBar);

            // Red AI Exit IP Drift Circuit-Breaker Alert Bar (shown when CareyAI is tripped to REJECT)
            _aiDriftAlertBar = new Border
            {
                Visibility = Visibility.Collapsed,
                Background = new SolidColorBrush(_isDark ? WpfColor.FromArgb(72, 244, 63, 94) : WpfColor.FromRgb(255, 241, 242)),
                BorderBrush = new SolidColorBrush(WpfColor.FromArgb(165, 244, 63, 94)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(12),
                Padding = new Thickness(10, 7, 10, 7),
                Margin = new Thickness(0, 0, 0, 6)
            };
            var driftStack = new StackPanel();
            var driftTop = new Grid();
            driftTop.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            driftTop.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var redDot = new Ellipse { Width = 8, Height = 8, Fill = new SolidColorBrush(ColRose), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 6, 0) };
            _txtAiDriftMsg = new TextBlock
            {
                Text = "检测到 AI 出口 IP 漂移，已自动熔断为 REJECT",
                FontSize = 11,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(_isDark ? WpfColor.FromRgb(253, 164, 175) : WpfColor.FromRgb(190, 18, 60)),
                TextWrapping = TextWrapping.Wrap,
                VerticalAlignment = VerticalAlignment.Center
            };
            Grid.SetColumn(redDot, 0);
            Grid.SetColumn(_txtAiDriftMsg, 1);
            driftTop.Children.Add(redDot);
            driftTop.Children.Add(_txtAiDriftMsg);
            driftStack.Children.Add(driftTop);

            var driftBtns = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 6, 0, 0) };
            var btnRetryOrig = new Border
            {
                Background = new SolidColorBrush(ColRose),
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(8, 3, 8, 3),
                Margin = new Thickness(0, 0, 6, 0),
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "切回原节点重试", FontSize = 10.5, FontWeight = FontWeights.Bold, Foreground = WpfBrushes.White }
            };
            btnRetryOrig.MouseLeftButtonUp += delegate { OnResetAiDriftClicked(false); };
            var btnTrustNew = new Border
            {
                Background = new SolidColorBrush(_isDark ? WpfColor.FromRgb(55, 55, 64) : WpfColor.FromRgb(255, 255, 255)),
                BorderBrush = new SolidColorBrush(WpfColor.FromArgb(140, 244, 63, 94)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(8, 3, 8, 3),
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "信任新 IP 并恢复", FontSize = 10.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(_isDark ? WpfColor.FromRgb(253, 164, 175) : ColRose) }
            };
            btnTrustNew.MouseLeftButtonUp += delegate { OnResetAiDriftClicked(true); };
            driftBtns.Children.Add(btnRetryOrig);
            driftBtns.Children.Add(btnTrustNew);
            driftStack.Children.Add(driftBtns);
            _aiDriftAlertBar.Child = driftStack;
            heroStack.Children.Add(_aiDriftAlertBar);

            // Two Spacious Apple-Style Channel Cards: AI Channel + Download Channel (with Subscription Tag, Exit IP & Live Delay)
            WpfColor aiAccent = Material != null ? Material.Accent : _isGlass && _isDark ? WpfColor.FromRgb(214, 222, 255) : _isDark ? WpfColor.FromRgb(165, 180, 252) : WpfColor.FromRgb(79, 70, 229);
            WpfColor dlAccent = _isGlass && _isDark ? WpfColor.FromRgb(146, 255, 210) : _isDark ? WpfColor.FromRgb(52, 211, 153) : ColTeal;

            _txtHomeAiIpLock = new TextBlock { Text = "🔓 IP锁", FontSize = 10.2, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextSub) };
            _btnHomeAiIpLock = new Border
            {
                Background = new SolidColorBrush(Material != null ? Material.Well : _isDark ? WpfColor.FromArgb(30, 255, 255, 255) : WpfColor.FromRgb(241, 245, 249)),
                CornerRadius = new CornerRadius(9),
                Padding = new Thickness(7, 3, 7, 3),
                Margin = new Thickness(0, 0, 5, 0),
                VerticalAlignment = VerticalAlignment.Center,
                Cursor = Cursors.Hand,
                ToolTip = "一键锁定/解锁当前 AI 纯净出口 IP（漂移时自动熔断为 REJECT）",
                Child = _txtHomeAiIpLock
            };
            _btnHomeAiIpLock.MouseLeftButtonUp += delegate { ToggleAiIpGuardQuick(); };
            UpdateAiIpLockVisuals();

            _txtHomeAiNode = new TextBlock { Text = "未连接", FontSize = 12.2, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColTextPrimary), TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 6, 0) };
            _txtHomeAiIp = new TextBlock { Text = "IP：--", FontSize = 11, FontFamily = new System.Windows.Media.FontFamily("Consolas, Segoe UI"), Foreground = new SolidColorBrush(ColTextSub), VerticalAlignment = VerticalAlignment.Center };
            _txtHomeAiDelay = new TextBlock { Text = "延迟 --", FontSize = 10.8, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextSub), VerticalAlignment = VerticalAlignment.Center };
            var aiChannelCard = CreateExpandedChannelCard("AI节点", "AI代理通道", aiAccent, _txtHomeAiNode, _txtHomeAiIp, _txtHomeAiDelay, delegate { SwitchTab(1); SwitchNodeSubTab(0); }, _btnHomeAiIpLock);
            aiChannelCard.Margin = new Thickness(0, 4, 0, 6);
            heroStack.Children.Add(aiChannelCard);

            _txtHomeDlNode = new TextBlock { Text = "未连接", FontSize = 12.2, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColTextPrimary), TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 6, 0) };
            _txtHomeDlIp = new TextBlock { Text = "IP：--", FontSize = 11, FontFamily = new System.Windows.Media.FontFamily("Consolas, Segoe UI"), Foreground = new SolidColorBrush(ColTextSub), VerticalAlignment = VerticalAlignment.Center };
            _txtHomeDlDelay = new TextBlock { Text = "延迟 --", FontSize = 10.8, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextSub), VerticalAlignment = VerticalAlignment.Center };
            var dlChannelCard = CreateExpandedChannelCard("下载节点", "下载代理通道", dlAccent, _txtHomeDlNode, _txtHomeDlIp, _txtHomeDlDelay, delegate { SwitchTab(1); SwitchNodeSubTab(1); }, null);
            dlChannelCard.Margin = new Thickness(0, 0, 0, 7);
            heroStack.Children.Add(dlChannelCard);

            // 3-Node Connection Pipeline Bar: 应用 ──→ 核心 ──→ 代理 (clickable × for 1-click fix)
            var pipeGrid = new Grid { Margin = new Thickness(0, 1, 0, 4) };
            pipeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            pipeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(42) });
            pipeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            pipeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(42) });
            pipeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

            _pipeNodeApp = CreatePipelineNodePill("💻", "应用", delegate { ShowPipelineFixDialog(1); });
            _pipeNodeCore = CreatePipelineNodePill("⚙️", "核心", delegate { ShowPipelineFixDialog(1); });
            _pipeNodeProxy = CreatePipelineNodePill("🌐", "代理", delegate { ShowPipelineFixDialog(2); });
            var link1Wrap = CreatePipelineConnector(out _pipeLink1Ok, out _pipeLink1Fail, delegate { ShowPipelineFixDialog(1); });
            var link2Wrap = CreatePipelineConnector(out _pipeLink2Ok, out _pipeLink2Fail, delegate { ShowPipelineFixDialog(2); });

            Grid.SetColumn(_pipeNodeApp, 0);
            Grid.SetColumn(link1Wrap, 1);
            Grid.SetColumn(_pipeNodeCore, 2);
            Grid.SetColumn(link2Wrap, 3);
            Grid.SetColumn(_pipeNodeProxy, 4);
            pipeGrid.Children.Add(_pipeNodeApp);
            pipeGrid.Children.Add(link1Wrap);
            pipeGrid.Children.Add(_pipeNodeCore);
            pipeGrid.Children.Add(link2Wrap);
            pipeGrid.Children.Add(_pipeNodeProxy);
            heroStack.Children.Add(pipeGrid);

            // Bottom 3-Card Row: 统计 / 规则 / 代理
            var bento = new Grid { Margin = new Thickness(0, 8, 0, 8) };
            bento.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            bento.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
            bento.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            bento.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
            bento.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            Grid.SetRow(bento, 2);
            grid.Children.Add(bento);

            string lang = _settings.Language;
            var statsDb = TrafficStore.Load();
            _txtCardStatsValue = new TextBlock { Text = TrafficStore.FormatBytes(statsDb.TotalProxyBytes), FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextSub), TextTrimming = TextTrimming.CharacterEllipsis, HorizontalAlignment = HorizontalAlignment.Center };
            var cardStats = CreateHomeActionCard("📊", WpfColor.FromRgb(0, 122, 255), I18n.T(lang, "card_stats", "统计"), _txtCardStatsValue, delegate { OpenStatsModal(); });
            Grid.SetColumn(cardStats, 0);
            bento.Children.Add(cardStats);

            _txtCardRulesValue = new TextBlock { Text = I18n.T(lang, "card_rules_sub", "可视化分流"), FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextSub), TextTrimming = TextTrimming.CharacterEllipsis, HorizontalAlignment = HorizontalAlignment.Center };
            var cardRules = CreateHomeActionCard("📋", WpfColor.FromRgb(99, 102, 241), I18n.T(lang, "card_rules", "规则"), _txtCardRulesValue, delegate { OpenRulesModal(); });
            Grid.SetColumn(cardRules, 2);
            bento.Children.Add(cardRules);

            _txtCardModeValue = new TextBlock { Text = FormatModeName(_settings.Mode), FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(_isGlass && _isDark ? WpfColor.FromRgb(146, 255, 210) : _isDark ? ColEmerald : ColTeal), TextTrimming = TextTrimming.CharacterEllipsis, HorizontalAlignment = HorizontalAlignment.Center };
            var cardProxy = CreateHomeActionCard("⚡", WpfColor.FromRgb(16, 185, 129), I18n.T(lang, "card_proxy", "代理"), _txtCardModeValue, delegate { OpenProxyModeModal(); });
            Grid.SetColumn(cardProxy, 4);
            bento.Children.Add(cardProxy);

            return grid;
        }

        private static Border CreateHomeActionCard(string iconGlyph, WpfColor accent, string title, TextBlock valueBlock, Action onClick)
        {
            var card = new Border
            {
                Height = 116,
                CornerRadius = new CornerRadius(CardRadius(_isGlass ? 8 : 18)),
                Background = Material != null ? Raised : new SolidColorBrush(ColCard),
                BorderBrush = Material != null ? Edge : null, BorderThickness = new Thickness(Material != null ? 1 : 0),
                Padding = new Thickness(10, 12, 10, 12),
                Cursor = Cursors.Hand,
                Effect = CreateCardShadow()
            };
            card.MouseLeftButtonUp += delegate { onClick(); };
            var sp = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
            card.Child = sp;

            WpfColor glyphCol = _isDark
                ? WpfColor.FromRgb((byte)Math.Min(255, accent.R + 75), (byte)Math.Min(255, accent.G + 75), (byte)Math.Min(255, accent.B + 75))
                : accent;
            var iconBg = new Border
            {
                Width = 38,
                Height = 38,
                CornerRadius = new CornerRadius(19),
                Background = new SolidColorBrush(WpfColor.FromArgb(_isDark ? (byte)55 : (byte)28, accent.R, accent.G, accent.B)),
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(0, 0, 0, 8),
                Child = new TextBlock { Text = iconGlyph, FontSize = 17, Foreground = new SolidColorBrush(glyphCol), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }
            };
            sp.Children.Add(iconBg);
            sp.Children.Add(new TextBlock { Text = title, FontSize = 13.5, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColTextPrimary), HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 3) });
            sp.Children.Add(valueBlock);
            return card;
        }

        private static Border CreateExpandedChannelCard(string roleLabel, string subBadge, WpfColor accent, TextBlock nodeText, TextBlock ipText, TextBlock delayText, Action onSwap, UIElement extraRightBtn)
        {
            var card = new Border
            {
                Background = new SolidColorBrush(Material != null || _isGlass ? ColCard : (_isDark ? WpfColor.FromArgb(240, 36, 36, 42) : WpfColor.FromArgb(238, 255, 255, 255))),
                CornerRadius = new CornerRadius(CardRadius(_isGlass ? 8 : 16)),
                Padding = new Thickness(12, 9, 12, 9),
                BorderBrush = Material != null ? Edge : new SolidColorBrush(_isGlass ? ColDivider : WpfColor.FromArgb(_isDark ? (byte)55 : (byte)32, accent.R, accent.G, accent.B)),
                BorderThickness = new Thickness(1),
                Effect = CreateCardShadow()
            };
            var stack = new StackPanel();
            card.Child = stack;

            var topRow = new Grid { Margin = new Thickness(0, 0, 0, 5) };
            topRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            topRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            topRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var rolePill = new Border
            {
                Background = new SolidColorBrush(WpfColor.FromArgb(_isDark ? (byte)48 : (byte)24, accent.R, accent.G, accent.B)),
                CornerRadius = new CornerRadius(7),
                Padding = new Thickness(6, 2, 6, 2),
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock { Text = roleLabel, FontSize = 10.5, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(accent) }
            };
            var btnSwap = new Border
            {
                Background = new SolidColorBrush(WpfColor.FromArgb(_isDark ? (byte)45 : (byte)22, accent.R, accent.G, accent.B)),
                CornerRadius = new CornerRadius(9),
                Padding = new Thickness(8, 3, 8, 3),
                VerticalAlignment = VerticalAlignment.Center,
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "更换", FontSize = 10.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(accent) }
            };
            btnSwap.MouseLeftButtonUp += delegate { onSwap(); };

            var rightOps = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            if (extraRightBtn != null) rightOps.Children.Add(extraRightBtn);
            rightOps.Children.Add(btnSwap);

            Grid.SetColumn(rolePill, 0);
            Grid.SetColumn(nodeText, 1);
            Grid.SetColumn(rightOps, 2);
            topRow.Children.Add(rolePill);
            topRow.Children.Add(nodeText);
            topRow.Children.Add(rightOps);
            stack.Children.Add(topRow);

            var botRow = new Grid();
            botRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            botRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            botRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var subTag = new Border
            {
                Background = new SolidColorBrush(Material != null ? Material.Well : _isDark ? WpfColor.FromArgb(30, 255, 255, 255) : WpfColor.FromRgb(241, 245, 249)),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(6, 1.5, 6, 1.5),
                Margin = new Thickness(0, 0, 8, 0),
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock { Text = "订阅·" + subBadge, FontSize = 10, Foreground = new SolidColorBrush(ColTextSub) }
            };
            var delayPill = new Border
            {
                Background = new SolidColorBrush(Material != null ? Material.Well : _isDark ? WpfColor.FromArgb(24, 255, 255, 255) : WpfColor.FromRgb(241, 245, 249)),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(6, 1.5, 6, 1.5),
                VerticalAlignment = VerticalAlignment.Center,
                Child = delayText
            };
            Grid.SetColumn(subTag, 0);
            Grid.SetColumn(ipText, 1);
            Grid.SetColumn(delayPill, 2);
            botRow.Children.Add(subTag);
            botRow.Children.Add(ipText);
            botRow.Children.Add(delayPill);
            stack.Children.Add(botRow);

            return card;
        }

        private void OpenStatsModal()
        {
            _modalOpen = true;
            try { StatsDialog.Show(_isDark); }
            finally { _modalOpen = false; RefreshStateAsync(); }
        }

        private void OpenRulesModal()
        {
            _modalOpen = true;
            try
            {
                var draft=SettingsStore.Load();
                RulesDialog.Show(draft,_isDark,delegate{
                    if(_status.CoreRunning)GuardApply(new{draft.CustomRules});
                    else{SettingsStore.Save(draft);_settings=draft;}
                });
            }
            finally { _modalOpen = false; }
        }

        private void OpenProxyModeModal()
        {
            _modalOpen = true;
            try
            {
                string chosen = ProxyModeDialog.Show(_settings.Mode, _isDark);
                if (!string.IsNullOrEmpty(chosen) && !string.Equals(chosen, _settings.Mode, StringComparison.OrdinalIgnoreCase))
                {
                    if(_status.CoreRunning){GuardApply(new{mode=chosen});return;}
                    _settings.Mode = chosen;
                    SettingsStore.Save(_settings);
                    if (_txtCardModeValue != null) _txtCardModeValue.Text = FormatModeName(chosen);
                    RunBackground(delegate { _client.SetMode(_settings, chosen); RefreshStateAsync(); });
                }
            }
            finally { _modalOpen = false; }
        }

        private Grid BuildNodesPage()
        {
            var grid = new Grid { Margin = new Thickness(18, 0, 18, 8) };
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

            var header = new Grid { Margin = new Thickness(2, 0, 2, 10) };
            Grid.SetRow(header, 0);
            grid.Children.Add(header);

            header.Children.Add(new TextBlock { Text = "节点", FontSize = 24, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColTextPrimary), VerticalAlignment = VerticalAlignment.Center });

            var rightBtnStack = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
            var btnAddSub = new Border
            {
                Background = new SolidColorBrush(_isDark ? WpfColor.FromRgb(48, 48, 58) : WpfColor.FromRgb(230, 236, 246)),
                BorderBrush = new SolidColorBrush(_isDark ? WpfColor.FromArgb(65, 255, 255, 255) : WpfColor.FromArgb(30, 15, 23, 42)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(13),
                Padding = new Thickness(12, 5, 12, 5),
                Margin = new Thickness(0, 0, 8, 0),
                VerticalAlignment = VerticalAlignment.Center,
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "增加订阅", FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextPrimary) }
            };
            btnAddSub.MouseLeftButtonUp += delegate { OpenAddSubscriptionModal(); };
            rightBtnStack.Children.Add(btnAddSub);

            _txtTestAllLabel = new TextBlock { Text = "全部测速", FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = AccentInk };
            var btnTest = new Border
            {
                Background = new SolidColorBrush(ColActionBlue),
                CornerRadius = new CornerRadius(13),
                Padding = new Thickness(12, 5, 12, 5),
                VerticalAlignment = VerticalAlignment.Center,
                Cursor = Cursors.Hand,
                Child = _txtTestAllLabel
            };
            btnTest.MouseLeftButtonUp += delegate { RunDelayTestAll(); };
            rightBtnStack.Children.Add(btnTest);
            header.Children.Add(rightBtnStack);

            // iOS Segmented Tab Bar: AI代理通道 | 下载代理通道
            var segTrack = new Border
            {
                Background = new SolidColorBrush(Material != null ? Material.Well : _isDark ? WpfColor.FromRgb(46, 46, 54) : WpfColor.FromRgb(226, 232, 240)),
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(3),
                Margin = new Thickness(0, 0, 0, 10)
            };
            Grid.SetRow(segTrack, 1);
            grid.Children.Add(segTrack);

            var segGrid = new Grid();
            segGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            segGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            segTrack.Child = segGrid;

            _txtSubTabGoogle = new TextBlock
            {
                Text = "AI 代理通道",
                FontSize = 12.5,
                FontWeight = FontWeights.Bold,
                Foreground = new SolidColorBrush(ColIosBlue),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center
            };
            _btnSubTabGoogle = new Border
            {
                Background = new SolidColorBrush(ColCard),
                CornerRadius = new CornerRadius(11),
                Padding = new Thickness(0, 7, 0, 7),
                Cursor = Cursors.Hand,
                Effect = CreateCardShadow(),
                Child = _txtSubTabGoogle
            };
            _btnSubTabGoogle.MouseLeftButtonUp += delegate { SwitchNodeSubTab(0); };
            Grid.SetColumn(_btnSubTabGoogle, 0);
            segGrid.Children.Add(_btnSubTabGoogle);

            _txtSubTabAirport = new TextBlock
            {
                Text = "下载代理通道",
                FontSize = 12.5,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(ColTextSub),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center
            };
            _btnSubTabAirport = new Border
            {
                Background = WpfBrushes.Transparent,
                CornerRadius = new CornerRadius(11),
                Padding = new Thickness(0, 7, 0, 7),
                Cursor = Cursors.Hand,
                Child = _txtSubTabAirport
            };
            _btnSubTabAirport.MouseLeftButtonUp += delegate { SwitchNodeSubTab(1); };
            Grid.SetColumn(_btnSubTabAirport, 1);
            segGrid.Children.Add(_btnSubTabAirport);

            var sv = CreateCleanScrollViewer();
            Grid.SetRow(sv, 2);
            grid.Children.Add(sv);

            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            _nodeStatus = new TextBlock { Text = "右键节点可设为默认，单击仅切换当前连接", FontSize = 11,
                TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(ColTextSub),
                Margin = new Thickness(6, 6, 6, 0) };
            Grid.SetRow(_nodeStatus, 3);
            grid.Children.Add(_nodeStatus);

            _nodesListStack = new StackPanel { Margin = new Thickness(0, 0, 0, 12) };
            sv.Content = _nodesListStack;

            return grid;
        }

        private ScrollViewer BuildAuditPage()
        {
            var sv = CreateCleanScrollViewer();
            sv.Margin = new Thickness(18, 0, 18, 8);

            var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 16) };
            sv.Content = stack;

            Network(stack);
            var hdr = new Grid { Margin = new Thickness(2, 0, 2, 12) };
            hdr.Children.Add(new TextBlock { Text = "节点质检", FontSize = 24, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColTextPrimary), VerticalAlignment = VerticalAlignment.Center });

            _txtReAuditLabel = new TextBlock { Text = "重新质检", FontSize = 12, FontWeight = FontWeights.SemiBold, Foreground = AccentInk };
            var btnReAudit = new Border
            {
                Background = new SolidColorBrush(ColActionBlue),
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(12, 6, 12, 6),
                Cursor = Cursors.Hand,
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center,
                Child = _txtReAuditLabel
            };
            btnReAudit.MouseLeftButtonUp += delegate { RunClaudeAuditAsync(); };
            hdr.Children.Add(btnReAudit);
            stack.Children.Add(hdr);

            // Top Claude Status Banner
            _auditBanner = new Border
            {
                CornerRadius = new CornerRadius(CardRadius(_isGlass ? 8 : 18)),
                Padding = new Thickness(16, 14, 16, 14),
                Margin = new Thickness(0, 0, 0, 14),
                Background = _isDark
                    ? new LinearGradientBrush(WpfColor.FromRgb(22, 42, 38), WpfColor.FromRgb(24, 34, 52), 45)
                    : new LinearGradientBrush(WpfColor.FromRgb(230, 238, 255), WpfColor.FromRgb(236, 253, 245), 45),
                BorderBrush = new SolidColorBrush(_isDark ? WpfColor.FromArgb(80, 52, 211, 153) : WpfColor.FromArgb(40, 15, 118, 110)),
                BorderThickness = new Thickness(1),
                Effect = CreateCardShadow()
            };
            var bStack = new StackPanel();
            _txtAuditSummary = new TextBlock { Text = "正在按 Claude 完美标准体检...", FontSize = 15, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColTextPrimary) };
            _txtAuditSub = new TextBlock { Text = "每次开机与连接后自动质检，有问题可直接在下方拨动开关修复", FontSize = 11.5, Foreground = new SolidColorBrush(_isDark ? WpfColor.FromRgb(203, 213, 225) : ColTextSub), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 0) };
            bStack.Children.Add(_txtAuditSummary);
            bStack.Children.Add(_txtAuditSub);
            _auditBanner.Child = bStack;
            stack.Children.Add(_auditBanner);

            stack.Children.Add(CreateGroupHeader("Claude 极严零泄露 · 10 项核心质检（行内可直接修复）"));

            var card = CreateIosGroupCard();
            _auditItemsStack = new StackPanel();
            card.Child = _auditItemsStack;
            stack.Children.Add(card);

            return sv;
        }

        private ScrollViewer BuildSettingsPage()
        {
            var sv = CreateCleanScrollViewer();
            sv.Margin = new Thickness(18, 0, 18, 8);

            var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 18) };
            sv.Content = stack;

            stack.Children.Add(new TextBlock { Text = "设置", FontSize = 24, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColTextPrimary), Margin = new Thickness(2, 0, 0, 10) });

            SyncSettings(stack);
            // Group 1: General, Appearance, Backup, Auto-Update & Disclaimer
            stack.Children.Add(CreateGroupHeader("通用、外观与系统（v" + AppSettings.AppVersion + " " + _settings.EditionLabel() + "）"));
            var genCard = CreateIosGroupCard();
            stack.Children.Add(genCard);
            var genStack = new StackPanel();
            genCard.Child = genStack;

            genStack.Children.Add(CreateActionRow("🌍", WpfColor.FromRgb(0, 122, 255), "语言 / Language",
                new TextBlock { Text = I18n.GetDisplayName(_settings.Language) + " ›", FontSize = 12, Foreground = new SolidColorBrush(ColTextSub), VerticalAlignment = VerticalAlignment.Center },
                delegate
                {
                    _modalOpen = true;
                    try
                    {
                        string langCode = LanguageDialog.Show(_settings.Language, _isDark);
                        if (!string.IsNullOrEmpty(langCode) && langCode != _settings.Language)
                        {
                            _settings.Language = langCode;
                            SettingsStore.Save(_settings);
                            RebuildUiPreservingTab(3);
                        }
                    }
                    finally { _modalOpen = false; }
                }, true));

            var themeTogglePanel = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            foreach (string choice in new[] { "desk", "light", "dark", "glass" })
            {
                string label = choice == "desk" ? "跟随 CareyDesk" : choice == "light" ? "浅色" : choice == "dark" ? "深色" : "透明";
                var button = CreateThemeChoiceBtn(label, _themeMode == choice, delegate { SelectAppearance(choice); });
                button.Margin = new Thickness(3, 0, 0, 0);
                themeTogglePanel.Children.Add(button);
            }
            genStack.Children.Add(CreateBaseSettingRow("🌗", WpfColor.FromRgb(88, 86, 214), "主题风格", themeTogglePanel, true));

            genStack.Children.Add(CreateActionRow("↕", WpfColor.FromRgb(14, 165, 233), "自定义节点地区排序",
                new TextBlock { Text = (string.IsNullOrEmpty(_settings.NodePriorityOrder) ? "HK,JP,SG,TW,US" : _settings.NodePriorityOrder) + " ›", FontSize = 11.5, Foreground = new SolidColorBrush(ColTextSub), VerticalAlignment = VerticalAlignment.Center },
                delegate
                {
                    _modalOpen = true;
                    try
                    {
                        string newOrd = NodePriorityDialog.Show(_settings.NodePriorityOrder, _isDark);
                        if (!string.IsNullOrEmpty(newOrd))
                        {
                            _settings.NodePriorityOrder = newOrd;
                            SettingsStore.Save(_settings);
                            RebuildUiPreservingTab(3);
                        }
                    }
                    finally { _modalOpen = false; }
                }, true));

            _tglAutoStart = CreateIosToggle(_settings.AutoStartEnabled, delegate(bool v)
            {
                _settings.AutoStartEnabled = v; SettingsStore.Save(_settings);
                EnsureAutoStartRegistry(v);
            });
            genStack.Children.Add(CreateBaseSettingRow("▶", WpfColor.FromRgb(50, 173, 230), "开机静默自启到托盘", _tglAutoStart, true));

            _tglServerMode = CreateIosToggle(_settings.ServerAlwaysOnMode, delegate(bool v)
            {
                _settings.ServerAlwaysOnMode = v; SettingsStore.Save(_settings);
                if (v) RunPowerShellScript("optimize_network.ps1", "-Action apply-server", "已开启 Windows 7×24 永不休眠服务器模式（关闭网卡节能、禁止休眠与硬盘停转，已自动备份原设置）。");
                else RunPowerShellScript("optimize_network.ps1", "-Action restore", "已关闭服务器模式并还原原电源与网卡节能设置。");
            });
            genStack.Children.Add(CreateBaseSettingRow("🖥", WpfColor.FromRgb(99, 102, 241), "Windows 7×24 永不休眠服务器模式", _tglServerMode, true));

            genStack.Children.Add(CreateActionRow("🔋", WpfColor.FromRgb(16, 185, 129), "一键关闭网卡节能断网",
                new TextBlock { Text = "优化 ›", FontSize = 12, Foreground = new SolidColorBrush(ColIosBlue), VerticalAlignment = VerticalAlignment.Center },
                delegate { RunPowerShellScript("optimize_network.ps1", "-Action apply", "已关闭物理网卡节能断网（已自动备份）。"); }, true));

            genStack.Children.Add(CreateActionRow("📁", WpfColor.FromRgb(175, 82, 222), "打开配置与运行日志目录",
                new TextBlock { Text = "查看 ›", FontSize = 12, Foreground = new SolidColorBrush(ColTextSub), VerticalAlignment = VerticalAlignment.Center },
                delegate { Process.Start("explorer.exe", AppPaths.DataDir); }, true));

            genStack.Children.Add(CreateActionRow("💾", WpfColor.FromRgb(16, 185, 129), "备份与恢复",
                new TextBlock { Text = "导出 / 还原 ›", FontSize = 12, Foreground = new SolidColorBrush(ColIosBlue), VerticalAlignment = VerticalAlignment.Center },
                delegate
                {
                    _modalOpen = true;
                    try
                    {
                        if (BackupRestoreDialog.Show(_isDark))
                        {
                            _settings = SettingsStore.Load();
                            _themeMode = NormalizeThemeMode(_settings.ThemeMode);
                            RefreshBridge(false);
                            Title = "CareyClash v" + AppSettings.AppVersion + " · " + _settings.EditionLabel();
                            RebuildUiPreservingTab(3);
                            if (_status.CoreRunning) RunBackground(delegate { _client.RestartCore(_settings); RefreshStateAsync(); });
                        }
                    }
                    finally { _modalOpen = false; }
                }, true));

            genStack.Children.Add(CreateBaseSettingRow("🔄", WpfColor.FromRgb(245, 158, 11), "自动更新（检查 GitHub 新版本）", CreateIosToggle(_settings.AutoUpdateEnabled, delegate(bool v)
            {
                _settings.AutoUpdateEnabled = v; SettingsStore.Save(_settings);
                if (v) CheckForUpdatesAsync(false);
            }), true));

            genStack.Children.Add(CreateActionRow("⬆", WpfColor.FromRgb(59, 130, 246), "立即检查更新（当前 v" + AppSettings.AppVersion + "）",
                new TextBlock { Text = "检查 ›", FontSize = 12, Foreground = new SolidColorBrush(ColIosBlue), VerticalAlignment = VerticalAlignment.Center },
                delegate { CheckForUpdatesAsync(true); }, true));

            genStack.Children.Add(CreateActionRow("📜", WpfColor.FromRgb(100, 116, 139), "免责声明",
                new TextBlock { Text = "查看 ›", FontSize = 12, Foreground = new SolidColorBrush(ColTextSub), VerticalAlignment = VerticalAlignment.Center },
                delegate
                {
                    _modalOpen = true;
                    try { DisclaimerDialog.Show(_isDark); }
                    finally { _modalOpen = false; }
                }, false));

            AddAgentSettings(stack);
            // Group 2: Independent Routing Modules (Shadowrocket #5 - survives subscription updates)
            stack.Children.Add(CreateGroupHeader("独立分流模块（更新订阅不覆盖）"));
            var modCard = CreateIosGroupCard();
            stack.Children.Add(modCard);
            var modStack = new StackPanel();
            modCard.Child = modStack;

            modStack.Children.Add(CreateBaseSettingRow("🔗", WpfColor.FromRgb(99, 102, 241), "AI 链式代理（下载通道中转 → AI 通道落地）", CreateIosToggle(_settings.EnableAiChainRelay, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{EnableAiChainRelay=v});
                else{_settings.EnableAiChainRelay=v;SettingsStore.Save(_settings);}
            }), true));

            _tglHighAvailRelay = CreateIosToggle(_settings.EnableHighAvailRelay, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{EnableHighAvailRelay=v});
                else{_settings.EnableHighAvailRelay=v;SettingsStore.Save(_settings);}
            });
            modStack.Children.Add(CreateBaseSettingRow("♻", WpfColor.FromRgb(14, 165, 233), "CareyRelay 每 20 秒检查中转节点", _tglHighAvailRelay, true));

            modStack.Children.Add(CreateBaseSettingRow("🤖", WpfColor.FromRgb(16, 185, 129), "AI 工具走 AI 代理通道", CreateIosToggle(_settings.ModuleAiGoogle, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{ModuleAiGoogle=v});
                else{_settings.ModuleAiGoogle=v;SettingsStore.Save(_settings);}
            }), true));

            modStack.Children.Add(CreateBaseSettingRow("🎬", WpfColor.FromRgb(245, 158, 11), "专用文件下载走下载通道", CreateIosToggle(_settings.ModuleVideoAirport, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{ModuleVideoAirport=v});
                else{_settings.ModuleVideoAirport=v;SettingsStore.Save(_settings);}
            }), true));

            modStack.Children.Add(CreateBaseSettingRow("🇨🇳", WpfColor.FromRgb(0, 122, 255), "中国网站高速直连（不扣流量）", CreateIosToggle(_settings.ModuleCnDirect, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{ModuleCnDirect=v});
                else{_settings.ModuleCnDirect=v;SettingsStore.Save(_settings);}
            }), true));

            modStack.Children.Add(CreateBaseSettingRow("🛡", WpfColor.FromRgb(244, 63, 94), "广告与系统遥测拦截模块", CreateIosToggle(_settings.ModulePrivacyBlock, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{ModulePrivacyBlock=v});
                else{_settings.ModulePrivacyBlock=v;SettingsStore.Save(_settings);}
            }), false));

            // Group 4: Core & Anti-Leak Protection
            stack.Children.Add(CreateGroupHeader("稳连与防 IP 泄露引擎"));
            var coreCard = CreateIosGroupCard();
            stack.Children.Add(coreCard);
            var coreStack = new StackPanel();
            coreCard.Child = coreStack;

            _txtServiceBadge = new TextBlock { Text = "未安装 ›", FontSize = 12, Foreground = new SolidColorBrush(ColAmber), VerticalAlignment = VerticalAlignment.Center };
            coreStack.Children.Add(CreateActionRow("🛡", WpfColor.FromRgb(0, 122, 255), "Windows 后台守护服务（开机优先拉起）", _txtServiceBadge, delegate
            {
                RunPowerShellScript("install_service.ps1", "-Action install", "系统服务已安装并设为开机自启！");
            }, true));

            _tglTun = CreateIosToggle(_settings.TunEnabled, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{TunEnabled=v});
                else{_settings.TunEnabled=v;SettingsStore.Save(_settings);}
            });
            coreStack.Children.Add(CreateBaseSettingRow("🌐", WpfColor.FromRgb(52, 199, 89), "自动开启 TUN 虚拟网卡", _tglTun, true));

            _tglStrictRoute = CreateIosToggle(_settings.StrictRoute, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{StrictRoute=v});
                else{_settings.StrictRoute=v;SettingsStore.Save(_settings);}
            });
            coreStack.Children.Add(CreateBaseSettingRow("🔒", WpfColor.FromRgb(88, 86, 214), "严格防泄露路由（阻断绕过本地IP）", _tglStrictRoute, true));

            _tglDisableSysProxy = CreateIosToggle(_settings.DisableSystemProxy, delegate(bool v)
            {
                _settings.DisableSystemProxy = v; SettingsStore.Save(_settings);
                if (v) _client.DisableWindowsSystemProxy();
            });
            coreStack.Children.Add(CreateBaseSettingRow("🚫", WpfColor.FromRgb(100, 116, 139), "自动关闭系统代理（防与TUN冲突）", _tglDisableSysProxy, true));

            _tglSovereigntyGuard = CreateIosToggle(_settings.SovereigntyGuardEnabled, delegate(bool v)
            {
                _settings.SovereigntyGuardEnabled = v; SettingsStore.Save(_settings);
            });
            var sovereigntyRow = CreateBaseSettingRow("👑", WpfColor.FromRgb(234, 88, 12), "主权最高优先级防抢占（防 Nano/FlClash 抢内核，断开即放行）", _tglSovereigntyGuard, true);
            sovereigntyRow.ToolTip = "开启后服务每 5 秒锁定 CareyClashTUN 最高路由优先级、反劫持系统代理并自动抢回冲突内核；点击断开后立即停止干预。";
            coreStack.Children.Add(sovereigntyRow);

            _tglAutoHeal = CreateIosToggle(_settings.AutoHealEnabled, delegate(bool v)
            {
                _settings.AutoHealEnabled = v; SettingsStore.Save(_settings);
            });
            coreStack.Children.Add(CreateBaseSettingRow("⚡", WpfColor.FromRgb(255, 149, 0), "后台静默自愈（仅下载节点自动切换）", _tglAutoHeal, true));

            _tglBlockQuic = CreateIosToggle(_settings.BlockQuic, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{BlockQuic=v});
                else{_settings.BlockQuic=v;SettingsStore.Save(_settings);}
            });
            coreStack.Children.Add(CreateBaseSettingRow("🚀", WpfColor.FromRgb(255, 45, 85), "屏蔽 QUIC (防机场 UDP 断流)", _tglBlockQuic, true));

            _tglKillSwitch = CreateIosToggle(_settings.KillSwitchEnabled, delegate(bool v)
            {
                OnKillSwitchToggleChanged(v);
            });
            coreStack.Children.Add(CreateBaseSettingRow("🧱", WpfColor.FromRgb(225, 29, 72), "Windows 防火墙极严断网锁 (Kill-Switch)", _tglKillSwitch, true));

            _txtAiGuardSettingBadge = new TextBlock
            {
                Text = (_settings.AiIpGuardEnabled && !string.IsNullOrWhiteSpace(_settings.LockedAiExitIp)) ? ("已锁 " + _settings.LockedAiExitIp + " ›") : "未开启 ›",
                FontSize = 11.5,
                Foreground = new SolidColorBrush((_settings.AiIpGuardEnabled && !string.IsNullOrWhiteSpace(_settings.LockedAiExitIp)) ? ColEmerald : ColTextSub),
                VerticalAlignment = VerticalAlignment.Center
            };
            coreStack.Children.Add(CreateActionRow("🔐", WpfColor.FromRgb(79, 70, 229), "AI 出口 IP 漂移熔断锁 (IP Guard)", _txtAiGuardSettingBadge, delegate
            {
                ToggleAiIpGuardQuick();
            }, true));

            coreStack.Children.Add(CreateActionRow("🌐", WpfColor.FromRgb(245, 158, 11), "一键关闭物理网卡 IPv6（防旁路泄露）",
                new TextBlock { Text = "执行 ›", FontSize = 12, Foreground = new SolidColorBrush(ColIosBlue), VerticalAlignment = VerticalAlignment.Center },
                delegate
                {
                    RunPowerShellScript("disable_ipv6.ps1", "-Action disable", "已关闭全部物理网卡 IPv6（Tailscale/TUN 虚拟网卡不受影响，已自动备份）。");
                }, true));

            _tglAllowLan = CreateIosToggle(_settings.AllowLan, delegate(bool v)
            {
                if(_status.CoreRunning)GuardApply(new{AllowLan=v});
                else{_settings.AllowLan=v;SettingsStore.Save(_settings);}
            });
            coreStack.Children.Add(CreateBaseSettingRow("📡", WpfColor.FromRgb(142, 142, 147), "局域网共享代理（默认关更安全）", _tglAllowLan, true));

            var wifiBadge = new TextBlock
            {
                Text = _settings.OnDemandWifiDirect ? "已开启 ›" : "未开启 ›",
                FontSize = 12,
                Foreground = new SolidColorBrush(_settings.OnDemandWifiDirect ? WpfColor.FromRgb(52, 199, 89) : ColTextSub),
                VerticalAlignment = VerticalAlignment.Center
            };
            coreStack.Children.Add(CreateActionRow("📶", WpfColor.FromRgb(56, 189, 248), "Wi-Fi 按需情景模式（信任网络自动直连）", wifiBadge, delegate
            {
                OpenWifiOnDemandSheet(wifiBadge);
            }, true));

            coreStack.Children.Add(CreateActionRow("🧩", WpfColor.FromRgb(99, 102, 241), "最近域名一键设规则 · 指令 & 每周建议",
                new TextBlock { Text = "打开 ›", FontSize = 12, Foreground = new SolidColorBrush(ColIosBlue), VerticalAlignment = VerticalAlignment.Center },
                delegate { OpenQuickRulesSheet(); }, false));

            return sv;
        }

        private void OpenWifiOnDemandSheet(TextBlock badgeToUpdate)
        {
            _modalOpen = true;
            try
            {
                StackPanel body;
                var win = ModalTheme.CreateSheetWindow("Wi-Fi 按需情景模式", 390, 290, _isDark, out body);
                var wifiCard = CreateIosGroupCard();
                var wifiStack = new StackPanel();
                wifiCard.Child = wifiStack;

                wifiStack.Children.Add(CreateBaseSettingRow("📶", WpfColor.FromRgb(56, 189, 248), "信任 Wi-Fi 自动直连（离网恢复）", CreateIosToggle(_settings.OnDemandWifiDirect, delegate(bool v)
                {
                    _settings.OnDemandWifiDirect = v;
                    SettingsStore.Save(_settings);
                    if (badgeToUpdate != null)
                    {
                        badgeToUpdate.Text = v ? "已开启 ›" : "未开启 ›";
                        badgeToUpdate.Foreground = new SolidColorBrush(v ? WpfColor.FromRgb(52, 199, 89) : ColTextSub);
                    }
                }), true));

                var wifiInner = new StackPanel { Margin = new Thickness(14, 12, 14, 14) };
                wifiStack.Children.Add(wifiInner);

                var wifiHdr = new Grid { Margin = new Thickness(0, 0, 0, 8) };
                string curWifi = (_status != null && !string.IsNullOrEmpty(_status.ActiveWifiSsid))
                    ? ("当前 Wi-Fi：" + _status.ActiveWifiSsid)
                    : "当前 Wi-Fi：未连接（有线网）";
                _txtCurrentWifiLabel = new TextBlock { Text = curWifi, FontSize = 11.5, Foreground = new SolidColorBrush(ColTextSub), VerticalAlignment = VerticalAlignment.Center };
                wifiHdr.Children.Add(_txtCurrentWifiLabel);
                var btnTrustCur = CreatePillActionButton("信任当前 Wi-Fi", false, delegate
                {
                    ModalTheme.SuspendAutoClose = true;
                    try { OnTrustCurrentWifiClicked(); }
                    finally { ModalTheme.SuspendAutoClose = false; }
                }, new Thickness(0));
                btnTrustCur.Background = new SolidColorBrush(ColBg);
                btnTrustCur.HorizontalAlignment = HorizontalAlignment.Right;
                wifiHdr.Children.Add(btnTrustCur);
                wifiInner.Children.Add(wifiHdr);

                var wifiInputRow = new Grid();
                wifiInputRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                wifiInputRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
                wifiInputRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                wifiInner.Children.Add(wifiInputRow);

                _txtTrustedWifi = new TextBox
                {
                    Text = _settings.TrustedWifiSsids,
                    Height = 32,
                    FontSize = 12,
                    Padding = new Thickness(8, 5, 8, 5),
                    Background = new SolidColorBrush(ColBg),
                    Foreground = new SolidColorBrush(ColTextPrimary),
                    BorderBrush = new SolidColorBrush(ColDivider),
                    BorderThickness = new Thickness(1),
                    ToolTip = "多个 Wi-Fi 名称用英文逗号分隔，例如：HomeWiFi,Office5G"
                };
                Grid.SetColumn(_txtTrustedWifi, 0);
                wifiInputRow.Children.Add(_txtTrustedWifi);

                var btnSaveWifi = CreatePillActionButton("保存", true, delegate
                {
                    _settings.TrustedWifiSsids = _txtTrustedWifi.Text.Trim();
                    SettingsStore.Save(_settings);
                    ModalTheme.SuspendAutoClose = true;
                    try { ShowModalInfo("已保存信任 Wi-Fi 列表。"); }
                    finally { ModalTheme.SuspendAutoClose = false; }
                }, new Thickness(0));
                Grid.SetColumn(btnSaveWifi, 2);
                wifiInputRow.Children.Add(btnSaveWifi);

                body.Children.Add(wifiCard);
                win.ShowDialog();
            }
            finally
            {
                _txtCurrentWifiLabel = null;
                _txtTrustedWifi = null;
                _modalOpen = false;
            }
        }

        private void OpenQuickRulesSheet()
        {
            _modalOpen = true;
            try
            {
                StackPanel body;
                var win = ModalTheme.CreateSheetWindow("最近域名一键设规则 · 指令 & 每周建议", 415, 500, _isDark, out body);

                var ruleCard = CreateIosGroupCard();
                var ruleStack = new StackPanel { Margin = new Thickness(14, 12, 14, 14) };
                ruleCard.Child = ruleStack;

                var cmdRow = new Grid();
                cmdRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                cmdRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
                cmdRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                ruleStack.Children.Add(cmdRow);

                _txtRuleCmd = new TextBox
                {
                    Text = "",
                    Height = 32,
                    FontSize = 12,
                    Padding = new Thickness(8, 5, 8, 5),
                    Background = new SolidColorBrush(ColBg),
                    Foreground = new SolidColorBrush(ColTextPrimary),
                    BorderBrush = new SolidColorBrush(ColDivider),
                    BorderThickness = new Thickness(1),
                    ToolTip = "示例：直连 baidu.com / AI落地 cursor.sh / 机场 steamcontent.com"
                };
                Grid.SetColumn(_txtRuleCmd, 0);
                cmdRow.Children.Add(_txtRuleCmd);

                var btnApplyCmd = CreatePillActionButton("执行更新", true, delegate
                {
                    ModalTheme.SuspendAutoClose = true;
                    try { OnExecuteRuleCommand(); }
                    finally { ModalTheme.SuspendAutoClose = false; }
                }, new Thickness(0));
                Grid.SetColumn(btnApplyCmd, 2);
                cmdRow.Children.Add(btnApplyCmd);

                ruleStack.Children.Add(new TextBlock
                {
                    Text = "指令：「直连 域名」「AI落地 域名」「机场 域名」「屏蔽 域名」",
                    FontSize = 10.5,
                    Foreground = new SolidColorBrush(ColTextSub),
                    Margin = new Thickness(0, 6, 0, 10)
                });

                var btnRecent = CreatePillActionButton("刷新最近访问域名（点选一键分流）", false, delegate { LoadRecentDomains(); }, new Thickness(0, 0, 0, 6));
                btnRecent.Background = new SolidColorBrush(ColBg);
                btnRecent.HorizontalAlignment = HorizontalAlignment.Stretch;
                ruleStack.Children.Add(btnRecent);

                _recentDomainsStack = new StackPanel { Margin = new Thickness(0, 0, 0, 10) };
                ruleStack.Children.Add(_recentDomainsStack);

                var btnGenSug = CreatePillActionButton("查看 / 生成每周习惯规则建议", false, delegate { LoadRuleSuggestions(); }, new Thickness(0, 0, 0, 6));
                btnGenSug.Background = new SolidColorBrush(ColBg);
                btnGenSug.HorizontalAlignment = HorizontalAlignment.Stretch;
                ruleStack.Children.Add(btnGenSug);

                _suggestionsStack = new StackPanel();
                ruleStack.Children.Add(_suggestionsStack);

                body.Children.Add(ruleCard);
                LoadRecentDomains();
                win.ShowDialog();
            }
            finally
            {
                _txtRuleCmd = null;
                _recentDomainsStack = null;
                _suggestionsStack = null;
                _modalOpen = false;
            }
        }

        private static Border CreateThemeChoiceBtn(string label, bool active, Action onClick)
        {
            var b = new Border
            {
                Background = new SolidColorBrush(active ? ColIosBlue : Material != null ? Material.Well : ColBg),
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(6, 4, 6, 4),
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = label, FontSize = 11.5, FontWeight = active ? FontWeights.Bold : FontWeights.Normal, Foreground = active ? AccentInk : new SolidColorBrush(ColTextSub) }
            };
            if ((Material != null || _isGlass) && !active)
            {
                b.MouseEnter += delegate { b.Background = new SolidColorBrush(ColDivider); };
                b.MouseLeave += delegate { b.Background = new SolidColorBrush(Material != null ? Material.Well : ColBg); };
            }
            b.MouseLeftButtonUp += delegate { onClick(); };
            return b;
        }

        private void RebuildUiPreservingTab(int tabIndex)
        {
            string aiIp = _txtHomeAiIp.Text, dlIp = _txtHomeDlIp.Text;
            double savedHomeScroll = _pageHome.VerticalOffset;
            double savedSettingsScroll = _pageSettings != null ? _pageSettings.VerticalOffset : 0;
            double savedAuditScroll = _pageAudit != null ? _pageAudit.VerticalOffset : 0;
            BuildUi();
            _txtHomeAiIp.Text = aiIp;
            _txtHomeDlIp.Text = dlIp;
            _pageHome.ScrollToVerticalOffset(savedHomeScroll);
            SwitchTab(tabIndex);
            Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(delegate
            {
                if (_pageSettings != null && savedSettingsScroll > 0) _pageSettings.ScrollToVerticalOffset(savedSettingsScroll);
                if (_pageAudit != null && savedAuditScroll > 0) _pageAudit.ScrollToVerticalOffset(savedAuditScroll);
            }));
            RefreshStateAsync();
        }

        private void AutoSyncSubscriptionOnStartupAsync()
        {
            RunBackground(delegate
            {
                try
                {
                    // Probe the active nodes first.
                    int waited = 0;
                    while (!_status.CoreRunning && waited < 3500)
                    {
                        Thread.Sleep(350);
                        waited += 350;
                    }

                    if (_status.CoreRunning)
                    {
                        var priorityTargets = new List<ProxyNodeInfo>();
                        foreach (var n in _aiNodes)
                        {
                            bool isPreferredAi = n.Name == _settings.DefaultAiNode;
                            if (string.Equals(n.Name, _currentAiNode, StringComparison.Ordinal) || isPreferredAi)
                            {
                                priorityTargets.Add(n);
                                break;
                            }
                        }
                        foreach (var n in _nodes)
                        {
                            if (string.Equals(n.Name, _currentNode, StringComparison.Ordinal) || n.Name == _settings.DefaultDownloadNode)
                            {
                                priorityTargets.Add(n);
                                break;
                            }
                        }

                        if (priorityTargets.Count > 0)
                        {
                            int rem = priorityTargets.Count;
                            var fastEvt = new ManualResetEvent(false);
                            foreach (var pt in priorityTargets)
                            {
                                var cap = pt;
                                ThreadPool.QueueUserWorkItem(delegate
                                {
                                    try
                                    {
                                        int d = _client.TestNodeDelay(_settings, cap.Name);
                                        if (d > 0) cap.Delay = d;
                                    }
                                    finally { if (Interlocked.Decrement(ref rem) == 0) fastEvt.Set(); }
                                });
                            }
                            fastEvt.WaitOne(3500);
                            InvokeUi(delegate { RenderNodeList(); });
                            RefreshStateAsync();
                        }
                    }

                    // Stage 2 (Deferred after network is smooth): silently refresh full subscriptions & benchmark remaining nodes
                    Thread.Sleep(5500);

                    string subUrl = _settings.SubscriptionUrl;
                    if (string.IsNullOrWhiteSpace(subUrl)) subUrl = AppSettings.DefaultBuiltInSubUrl;
                    if (!string.IsNullOrWhiteSpace(subUrl))
                    {
                        string oldRaw = File.Exists(AppPaths.RawSubscriptionPath) ? File.ReadAllText(AppPaths.RawSubscriptionPath, System.Text.Encoding.UTF8) : "";
                        string oldGoogle = File.Exists(AppPaths.GoogleSubPath) ? File.ReadAllText(AppPaths.GoogleSubPath, System.Text.Encoding.UTF8) : "";

                        string summary;
                        ConfigBuilder.ImportFromTextOrUrl(subUrl, _settings, out summary);

                        string newRaw = File.Exists(AppPaths.RawSubscriptionPath) ? File.ReadAllText(AppPaths.RawSubscriptionPath, System.Text.Encoding.UTF8) : "";
                        string newGoogle = File.Exists(AppPaths.GoogleSubPath) ? File.ReadAllText(AppPaths.GoogleSubPath, System.Text.Encoding.UTF8) : "";

                        bool subChanged = !string.Equals(oldRaw, newRaw, StringComparison.Ordinal) || !string.Equals(oldGoogle, newGoogle, StringComparison.Ordinal);
                        if (_status.CoreRunning && !subChanged) _client.ApplyLocalDefaults(_settings);
                        if (_status.CoreRunning && subChanged)
                        {
                            _client.RestartCore(_settings);
                            Thread.Sleep(800);
                        }
                        RefreshStateAsync();
                    }

                    // Background delay test for remaining nodes
                    if (_status.CoreRunning)
                    {
                        Thread.Sleep(1500);
                        var rest = new List<ProxyNodeInfo>();
                        foreach (var n in _aiNodes)
                        {
                            if (!string.Equals(n.Name, _currentAiNode, StringComparison.Ordinal) && n.Delay <= 0) rest.Add(n);
                        }
                        foreach (var n in _nodes)
                        {
                            if (!n.IsGroup && !string.Equals(n.Name, _currentNode, StringComparison.Ordinal) && n.Delay <= 0)
                            {
                                rest.Add(n);
                                if (rest.Count >= 24) break;
                            }
                        }

                        if (rest.Count > 0)
                        {
                            var bgDelays = new Dictionary<string, int>(StringComparer.Ordinal);
                            var bgLock = new object();
                            int rem2 = rest.Count;
                            var bgEvt = new ManualResetEvent(false);
                            foreach (var node in rest)
                            {
                                var cap = node;
                                ThreadPool.QueueUserWorkItem(delegate
                                {
                                    try
                                    {
                                        int d = _client.TestNodeDelay(_settings, cap.Name);
                                        cap.Delay = d;
                                        lock (bgLock) { bgDelays[cap.Name] = d; }
                                    }
                                    finally { if (Interlocked.Decrement(ref rem2) == 0) bgEvt.Set(); }
                                });
                            }
                            bgEvt.WaitOne(9000);
                            if (bgDelays.Count > 0) NodeHistoryStore.RecordBatch(bgDelays, "bg_startup");
                            InvokeUi(delegate { RenderNodeList(); });
                        }
                    }
                }
                catch { }
            });
        }

        private void CheckForUpdatesAsync(bool interactive)
        {
            RunBackground(delegate
            {
                try
                {
                    string repo = _settings.GitHubRepo;
                    if(string.IsNullOrWhiteSpace(repo) && !AppSettings.IsPrivateEdition)repo="xg2008/CareyClash";
                    if (string.IsNullOrWhiteSpace(repo))
                    {
                        if (interactive) InvokeUi(delegate { ShowModalInfo("尚未配置更新仓库，请在设置文件中填写 GitHubRepo。"); });
                        return;
                    }
                    var req = (System.Net.HttpWebRequest)System.Net.WebRequest.Create("https://api.github.com/repos/" + repo + "/releases/latest");
                    req.UserAgent = "CareyClash/" + AppSettings.AppVersion;
                    req.Timeout = 6000;
                    using (var resp = (System.Net.HttpWebResponse)req.GetResponse())
                    using (var sr = new StreamReader(resp.GetResponseStream(), System.Text.Encoding.UTF8))
                    {
                        string json = sr.ReadToEnd();
                        var d = new System.Web.Script.Serialization.JavaScriptSerializer().Deserialize<Dictionary<string, object>>(json);
                        string tag = d != null && d.ContainsKey("tag_name") && d["tag_name"] != null ? d["tag_name"].ToString().Trim() : "";
                        string url = d != null && d.ContainsKey("html_url") && d["html_url"] != null ? d["html_url"].ToString().Trim() : ("https://github.com/" + repo + "/releases");
                        string cleanTag = tag.TrimStart('v', 'V');
                        Version releaseVersion;
                        if (Version.TryParse(cleanTag,out releaseVersion) && releaseVersion > new Version(AppSettings.AppVersion))
                        {
                            InvokeUi(delegate
                            {
                                _modalOpen = true;
                                try
                                {
                                    if (ModalTheme.ShowAppleConfirm("发现新版本", "发现新版本 " + tag + "（当前 v" + AppSettings.AppVersion + "），将校验安装包并保留当前连接和配置。", _isDark, "一键无感升级", "稍后"))
                                    {
                                        RunBackground(delegate { DownloadUpgrade(d,repo,cleanTag); });
                                    }
                                }
                                finally { _modalOpen = false; }
                            });
                        }
                        else if (interactive)
                        {
                            InvokeUi(delegate
                            {
                                _modalOpen = true;
                                try
                                {
                                    if (ModalTheme.ShowAppleConfirm("检查更新", "当前为 v" + AppSettings.AppVersion + " " +
                                        _settings.EditionLabel() + "。如需获取同版本更新，可下载 Windows 安装包覆盖安装，保留本地配置。",
                                        _isDark, "前往下载", "关闭")) Process.Start(url);
                                }
                                finally { _modalOpen = false; }
                            });
                        }
                    }
                }
                catch (Exception ex)
                {
                    if (interactive) InvokeUi(delegate { ShowModalInfo("检查更新失败（仓库可能尚未发布 Release 或网络波动）：\n" + ex.Message); });
                }
            });
        }

        private static ScrollViewer CreateCleanScrollViewer()
        {
            return new ScrollViewer
            {
                VerticalScrollBarVisibility = ScrollBarVisibility.Hidden,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                Focusable = false,
                FocusVisualStyle = null,
                PanningMode = PanningMode.VerticalOnly
            };
        }

        private Border BuildBottomTabBar()
        {
            var bar = new Border
            {
                Background = new SolidColorBrush(Material != null || _isGlass ? ColCard : (_isDark ? WpfColor.FromArgb(248, 30, 30, 36) : WpfColor.FromArgb(248, 255, 255, 255))),
                CornerRadius = new CornerRadius(0, 0, Math.Max(0,ShellRadius-1), Math.Max(0,ShellRadius-1)),
                BorderBrush = new SolidColorBrush(ColDivider),
                BorderThickness = new Thickness(0, 1, 0, 0)
            };

            var g = new Grid();
            for (int i = 0; i < 4; i++) g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            bar.Child = g;

            g.Children.Add(CreateTabButton(0, "⌂", "首页"));
            g.Children.Add(CreateTabButton(1, "◎", "节点"));
            g.Children.Add(CreateTabButton(2, "✓", "质检"));
            g.Children.Add(CreateTabButton(3, "⚙", "设置"));

            return bar;
        }

        private Border CreateTabButton(int index, string icon, string title)
        {
            var b = _tabButtons[index] = new Border { Background = WpfBrushes.Transparent, Cursor = Cursors.Hand };
            if (Material != null || _isGlass)
            {
                b.Margin = new Thickness(5, 8, 5, 8);
                b.CornerRadius = new CornerRadius(12);
                b.MouseEnter += delegate { if (_activeTab != index) b.Background = new SolidColorBrush(ColDivider); };
                b.MouseLeave += delegate { if (_activeTab != index) b.Background = WpfBrushes.Transparent; };
            }
            b.MouseLeftButtonUp += delegate
            {
                SwitchTab(index);
                if (index == 2) RunClaudeAuditAsync();
            };
            Grid.SetColumn(b, index);

            var sp = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
            b.Child = sp;

            var txtIcon = new TextBlock { Text = icon, FontSize = 17, HorizontalAlignment = HorizontalAlignment.Center };
            var txtLbl = new TextBlock { Text = title, FontSize = 11, Margin = new Thickness(0, 2, 0, 0), HorizontalAlignment = HorizontalAlignment.Center };
            sp.Children.Add(txtIcon);
            sp.Children.Add(txtLbl);

            _tabIcons[index] = txtIcon;
            _tabLabels[index] = txtLbl;
            return b;
        }

        private void SwitchTab(int index)
        {
            _activeTab = index;
            _pageHome.Visibility = index == 0 ? Visibility.Visible : Visibility.Collapsed;
            _pageNodes.Visibility = index == 1 ? Visibility.Visible : Visibility.Collapsed;
            _pageAudit.Visibility = index == 2 ? Visibility.Visible : Visibility.Collapsed;
            _pageSettings.Visibility = index == 3 ? Visibility.Visible : Visibility.Collapsed;

            for (int i = 0; i < 4; i++)
            {
                if (Material != null) _tabButtons[i].Background = i == index ? (WpfBrush)new SolidColorBrush(Material.Well) : WpfBrushes.Transparent;
                else if (_isGlass) _tabButtons[i].Background = i == index
                    ? (WpfBrush)new SolidColorBrush(WpfColor.FromArgb(_isDark ? (byte)46 : (byte)30, 50, 145, 255)) : WpfBrushes.Transparent;
                var brush = new SolidColorBrush(i == index ? ColIosBlue : ColTextSub);
                _tabIcons[i].Foreground = brush;
                _tabLabels[i].Foreground = brush;
                _tabLabels[i].FontWeight = i == index ? FontWeights.SemiBold : FontWeights.Normal;
            }
        }

        private void RunClaudeAuditAsync()
        {
            _txtReAuditLabel.Text = "体检中...";
            _txtAuditSummary.Text = "正在按 Claude 完美标准全面质检...";
            RunBackground(delegate
            {
                var st = _client.GetDaemonStatus(_settings);
                var res = _client.RunClaudeQualityCheck(_settings, st, _currentNode);
                InvokeUi(delegate
                {
                    _txtReAuditLabel.Text = "重新质检";
                    RenderAuditResults(res);
                });
            });
        }

        private void RenderAuditResults(ClaudeCheckResult r)
        {
            _auditItemsStack.Children.Clear();
            int passed = 0;
            int total = 10;

            bool ok1 = r.ClaudeReachable && r.RegionAllowedForClaude;
            bool ok2 = r.NodeLocked && r.AiIpGuardSafe;
            if (ok1) passed++;
            if (ok2) passed++;
            if (r.TunOn) passed++;
            if (r.StrictRouteOn) passed++;
            if (r.SystemProxyOff) passed++;
            if (r.BlockQuicOn) passed++;
            if (r.ServiceRunning) passed++;
            if (r.BrowserDohSafe) passed++;
            if (r.Ipv6DisabledSafe) passed++;
            if (r.KillSwitchActive) passed++;

            if (passed == total)
            {
                _txtAuditSummary.Text = string.Format("极严满分通过 ({0}/{1}) · 零泄露安心用 Claude", passed, total);
                _txtAuditSummary.Foreground = new SolidColorBrush(_isDark ? WpfColor.FromRgb(52, 211, 153) : ColTeal);
                if (_auditBanner != null)
                {
                    _auditBanner.Background = _isDark
                        ? new LinearGradientBrush(WpfColor.FromRgb(20, 44, 38), WpfColor.FromRgb(22, 34, 52), 45)
                        : new LinearGradientBrush(WpfColor.FromRgb(230, 238, 255), WpfColor.FromRgb(236, 253, 245), 45);
                    _auditBanner.BorderBrush = new SolidColorBrush(_isDark ? WpfColor.FromArgb(90, 52, 211, 153) : WpfColor.FromArgb(40, 15, 118, 110));
                }
            }
            else
            {
                _txtAuditSummary.Text = string.Format("发现 {0} 项待加固 ({1}/{2})", total - passed, passed, total);
                _txtAuditSummary.Foreground = new SolidColorBrush(_isDark ? WpfColor.FromRgb(251, 191, 36) : ColAmber);
                if (_auditBanner != null)
                {
                    _auditBanner.Background = _isDark
                        ? new LinearGradientBrush(WpfColor.FromRgb(48, 34, 16), WpfColor.FromRgb(38, 28, 20), 45)
                        : new LinearGradientBrush(WpfColor.FromRgb(255, 251, 235), WpfColor.FromRgb(254, 243, 199), 45);
                    _auditBanner.BorderBrush = new SolidColorBrush(_isDark ? WpfColor.FromArgb(95, 251, 191, 36) : WpfColor.FromArgb(55, 245, 158, 11));
                }
            }
            _txtAuditSub.Text = string.Format("出口 IP：{0} · 地区：{1} · Claude 延迟：{2} · 质检时间 {3}",
                r.ExitIp, r.ExitRegion, r.ClaudeLatencyMs > 0 ? (r.ClaudeLatencyMs + "ms") : "--", r.CheckedAt);

            // 1. Claude Reachability & Region
            string regionText = ok1 ? ("通过 (" + r.ExitRegion + " · " + r.ClaudeLatencyMs + "ms)") : ("异常 (" + r.ExitRegion + " 请检查 AI 节点)");
            _auditItemsStack.Children.Add(CreateAuditActionRow("Claude 官网与出口地区", regionText, ok1, "切换默认节点", delegate { PickDefaultNode(false); }, true));

            // 2. Fixed Node Lock + AI IP Guard (Combined)
            string item2Desc = ok2
                ? ("已锁定 " + r.CurrentNodeName + " · " + r.AiIpGuardSummary)
                : (r.NodeLocked ? ("节点已固定 · " + r.AiIpGuardSummary) : ("未锁定固定节点 · " + r.AiIpGuardSummary));
            string item2Btn = r.NodeLocked ? "锁定当前IP" : "去锁定";
            Action item2Act = r.NodeLocked ? (Action)(delegate { ToggleAiIpGuardQuick(); }) : (Action)(delegate { SwitchTab(1); });
            _auditItemsStack.Children.Add(CreateAuditActionRow("固定节点 & AI IP 漂移熔断锁", item2Desc, ok2, item2Btn, item2Act, true));

            // 3. TUN Mode inline switch
            _auditItemsStack.Children.Add(CreateAuditToggleRow("TUN 虚拟网卡（桌面端/CLI 全接管）", r.TunOn, delegate(bool v)
            {
                _settings.TunEnabled = v; SettingsStore.Save(_settings); SyncSettingsToggles();
                RunBackground(delegate { _client.RestartCore(_settings); Thread.Sleep(700); InvokeUi(RunClaudeAuditAsync); });
            }, true));

            // 4. Strict Route inline switch
            _auditItemsStack.Children.Add(CreateAuditToggleRow("严格路由防本地 IP 泄露", r.StrictRouteOn, delegate(bool v)
            {
                _settings.StrictRoute = v; SettingsStore.Save(_settings); SyncSettingsToggles();
                RunBackground(delegate { _client.RestartCore(_settings); Thread.Sleep(700); InvokeUi(RunClaudeAuditAsync); });
            }, true));

            // 5. System Proxy OFF inline switch (checked = closed/safe)
            _auditItemsStack.Children.Add(CreateAuditToggleRow("关闭 Windows 系统代理（防冲突）", r.SystemProxyOff, delegate(bool v)
            {
                _settings.DisableSystemProxy = v; SettingsStore.Save(_settings); SyncSettingsToggles();
                if (v) _client.DisableWindowsSystemProxy();
                RunClaudeAuditAsync();
            }, true));

            // 6. QUIC Block inline switch (HotReload)
            _auditItemsStack.Children.Add(CreateAuditToggleRow("屏蔽 QUIC (防机场 UDP 断流)", r.BlockQuicOn, delegate(bool v)
            {
                _settings.BlockQuic = v; SettingsStore.Save(_settings); SyncSettingsToggles();
                RunBackground(delegate { _client.HotReloadConfig(_settings); Thread.Sleep(500); InvokeUi(RunClaudeAuditAsync); });
            }, true));

            // 7. Background Service
            _auditItemsStack.Children.Add(CreateAuditActionRow("Windows 后台防杀守护服务", r.ServiceRunning ? "运行中（开机优先启动）" : "未安装", r.ServiceRunning, "一键安装", delegate
            {
                RunPowerShellScript("install_service.ps1", "-Action install", "后台服务安装成功！");
            }, true));

            // 8. Browser Secure DNS (DoH) Auto Scanner & 1-Click Fix
            _auditItemsStack.Children.Add(CreateAuditActionRow("关闭浏览器安全 DNS（防绕过分流）", r.BrowserDohSummary, r.BrowserDohSafe, "一键关闭", delegate
            {
                RunPowerShellScript("disable_browser_doh.ps1", "-Action disable", "已通过官方策略自动关闭全部浏览器安全 DNS！重启已打开的浏览器窗口后立即生效。");
                RunClaudeAuditAsync();
            }, true));

            // 9. Disable Physical Adapter IPv6 (Prevent Bypass Leaks)
            _auditItemsStack.Children.Add(CreateAuditActionRow("关闭物理网卡 IPv6（防旁路泄露）", r.Ipv6Summary, r.Ipv6DisabledSafe, "一键关闭", delegate
            {
                RunPowerShellScript("disable_ipv6.ps1", "-Action disable", "已关闭全部物理网卡 IPv6（已自动备份，Tailscale/TUN 不受影响）。");
            }, true));

            // 10. Windows Firewall Ultra-Strict Kill-Switch
            _auditItemsStack.Children.Add(CreateAuditActionRow("Windows 防火墙极严断网锁 (Kill-Switch)", r.KillSwitchSummary, r.KillSwitchActive, "一键开启", delegate
            {
                EnableKillSwitchFromAudit();
            }, false));
        }

        private Grid CreateAuditToggleRow(string title, bool ok, Action<bool> onToggle, bool divider)
        {
            var tgl = CreateIosToggle(ok, onToggle);
            return CreateBaseSettingRow(ok ? "✓" : "!", ok ? ColEmerald : ColAmber, title, tgl, divider);
        }

        private Grid CreateAuditActionRow(string title, string statusDesc, bool ok, string btnText, Action onFix, bool divider)
        {
            var container = new Grid { Height = 54 };
            var inner = new Grid { Margin = new Thickness(14, 0, 14, 0) };
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(34) });
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            container.Children.Add(inner);

            var badge = new Border
            {
                Width = 24, Height = 24, CornerRadius = new CornerRadius(12),
                Background = new SolidColorBrush(ok ? ColEmerald : ColRose),
                HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock { Text = ok ? "✓" : "!", FontSize = 12, FontWeight = FontWeights.Bold, Foreground = WpfBrushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }
            };
            Grid.SetColumn(badge, 0);
            inner.Children.Add(badge);

            var sp = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            sp.Children.Add(new TextBlock { Text = title, FontSize = 12.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextPrimary) });
            sp.Children.Add(new TextBlock { Text = statusDesc, FontSize = 11, Foreground = new SolidColorBrush(ok ? ColTextSub : ColRose), TextTrimming = TextTrimming.CharacterEllipsis });
            Grid.SetColumn(sp, 1);
            inner.Children.Add(sp);

            if (!ok)
            {
                var btn = CreatePillActionButton(btnText, true, onFix, new Thickness(6, 0, 0, 0));
                btn.VerticalAlignment = VerticalAlignment.Center;
                Grid.SetColumn(btn, 2);
                inner.Children.Add(btn);
            }

            if (divider)
            {
                container.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ColDivider), VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(48, 0, 0, 0) });
            }
            return container;
        }

        private void SyncSettingsToggles()
        {
            _suppressToggleEvents = true;
            try
            {
                if (_tglTun != null) _tglTun.IsChecked = _settings.TunEnabled;
                if (_tglStrictRoute != null) _tglStrictRoute.IsChecked = _settings.StrictRoute;
                if (_tglDisableSysProxy != null) _tglDisableSysProxy.IsChecked = _settings.DisableSystemProxy;
                if (_tglBlockQuic != null) _tglBlockQuic.IsChecked = _settings.BlockQuic;
                if (_tglKillSwitch != null) _tglKillSwitch.IsChecked = _settings.KillSwitchEnabled;
                if (_tglServerMode != null) _tglServerMode.IsChecked = _settings.ServerAlwaysOnMode;
                if (_tglHighAvailRelay != null) _tglHighAvailRelay.IsChecked = _settings.EnableHighAvailRelay;
                if (_tglSovereigntyGuard != null) _tglSovereigntyGuard.IsChecked = _settings.SovereigntyGuardEnabled;
            }
            finally { _suppressToggleEvents = false; }
        }

        private void UpdateAiIpLockVisuals()
        {
            bool locked = _settings.AiIpGuardEnabled && !string.IsNullOrWhiteSpace(_settings.LockedAiExitIp);
            if (_txtHomeAiIpLock != null && _btnHomeAiIpLock != null)
            {
                _txtHomeAiIpLock.Text = locked ? "🔒 IP锁" : "🔓 IP锁";
                _txtHomeAiIpLock.Foreground = new SolidColorBrush(locked ? ColEmerald : ColTextSub);
                _btnHomeAiIpLock.Background = new SolidColorBrush(locked
                    ? WpfColor.FromArgb(_isDark ? (byte)52 : (byte)28, 16, 185, 129)
                    : (_isDark ? WpfColor.FromArgb(30, 255, 255, 255) : WpfColor.FromRgb(241, 245, 249)));
                _btnHomeAiIpLock.ToolTip = locked
                    ? ("已锁定 AI 出口 IP：" + _settings.LockedAiExitIp + "（点击解锁）")
                    : "一键锁定当前 AI 纯净出口 IP（发生漂移自动熔断为 REJECT）";
            }
            if (_txtAiGuardSettingBadge != null)
            {
                _txtAiGuardSettingBadge.Text = locked ? ("已锁 " + _settings.LockedAiExitIp + " ›") : "未开启 ›";
                _txtAiGuardSettingBadge.Foreground = new SolidColorBrush(locked ? ColEmerald : ColTextSub);
            }
        }

        private void ToggleAiIpGuardQuick()
        {
            if (_settings.AiIpGuardEnabled)
            {
                _settings.AiIpGuardEnabled = false;
                _settings.LockedAiExitIp = "";
                SettingsStore.Save(_settings);
                UpdateAiIpLockVisuals();
                ShowModalInfo("已解除 AI 出口 IP 漂移熔断锁。");
                if (_activeTab == 2) RunClaudeAuditAsync();
                return;
            }

            if (!_status.CoreRunning)
            {
                ShowModalInfo("请先连接代理核心后再锁定当前 AI 出口 IP。");
                return;
            }

            string candidateIp = "";
            if (_status != null && !string.IsNullOrEmpty(_status.AiExitIp) && _status.AiExitIp != "--") candidateIp = _status.AiExitIp.Trim();
            else if (!string.IsNullOrEmpty(_lastKnownAiIp) && _lastKnownAiIp != "--") candidateIp = _lastKnownAiIp.Trim();

            if (!string.IsNullOrEmpty(candidateIp))
            {
                _settings.AiIpGuardEnabled = true;
                _settings.LockedAiExitIp = candidateIp;
                SettingsStore.Save(_settings);
                UpdateAiIpLockVisuals();
                ShowModalInfo("已锁定当前 AI 纯净出口 IP：" + candidateIp + "\n如后续检测到 IP 漂移，后台将立即把 CareyAI 熔断为 REJECT 保护账号安全。");
                if (_activeTab == 2) RunClaudeAuditAsync();
                return;
            }

            if (_txtHomeAiIpLock != null) _txtHomeAiIpLock.Text = "🔒 探测中";
            RunBackground(delegate
            {
                string aiIp, dlIp;
                _client.FetchDualChannelIps(_settings, out aiIp, out dlIp);
                InvokeUi(delegate
                {
                    if (!string.IsNullOrEmpty(aiIp) && aiIp != "--")
                    {
                        _lastKnownAiIp = aiIp;
                        _settings.AiIpGuardEnabled = true;
                        _settings.LockedAiExitIp = aiIp;
                        SettingsStore.Save(_settings);
                        UpdateAiIpLockVisuals();
                        ShowModalInfo("已锁定当前 AI 纯净出口 IP：" + aiIp + "\n如后续检测到 IP 漂移，后台将立即把 CareyAI 熔断为 REJECT 保护账号安全。");
                        if (_activeTab == 2) RunClaudeAuditAsync();
                    }
                    else
                    {
                        UpdateAiIpLockVisuals();
                        ShowModalInfo("未能探测到当前 AI 出口 IP，请确认 AI 通道已正常连通后重试。");
                    }
                });
            });
        }

        private void OnResetAiDriftClicked(bool trustNewIp)
        {
            RunBackground(delegate
            {
                try
                {
                    string lip = _client.ResetAiIpGuard(_settings, trustNewIp);
                    _settings = SettingsStore.Load();
                    InvokeUi(delegate
                    {
                        UpdateAiIpLockVisuals();
                        _lastIpFetchKey = "";
                        ShowModalInfo(trustNewIp
                            ? ("已信任新出口 IP（" + (string.IsNullOrEmpty(lip) ? "已更新" : lip) + "）并恢复 CareyAI 通道。")
                            : "已切回原 AI 落地节点并清空连接池，正在重新检测出口 IP。");
                    });
                    RefreshStateAsync();
                }
                catch (Exception ex)
                {
                    InvokeUi(delegate { ShowModalInfo("恢复失败：" + ex.Message); });
                }
            });
        }

        private void OnKillSwitchToggleChanged(bool enable)
        {
            if (enable)
            {
                _modalOpen = true;
                bool ok = false;
                try
                {
                    ok = ModalTheme.ShowAppleConfirm(
                        "开启极严防火墙断网锁 (Kill-Switch)",
                        "开启后 Windows 防火墙将默认阻断所有非代理出站流量并拦截公网 IPv6，仅放行 Mihomo、CareyClash 服务、局域网、DHCP 与 Tailscale。确认开启？",
                        _isDark, "确认开启", "取消");
                }
                finally { _modalOpen = false; }
                if (!ok)
                {
                    SyncSettingsToggles();
                    return;
                }
                _settings.KillSwitchEnabled = true;
                SettingsStore.Save(_settings);
                RunPowerShellScript("killswitch_fw.ps1", "-Action enable", "已开启 Windows 防火墙极严断网锁 (Kill-Switch)！已备份原防火墙策略，随时可一键关闭恢复。");
            }
            else
            {
                _settings.KillSwitchEnabled = false;
                SettingsStore.Save(_settings);
                RunPowerShellScript("killswitch_fw.ps1", "-Action disable", "已关闭 Windows 防火墙断网锁并恢复原防火墙出站策略。");
            }
        }

        private void EnableKillSwitchFromAudit()
        {
            _modalOpen = true;
            bool ok = false;
            try
            {
                ok = ModalTheme.ShowAppleConfirm(
                    "开启极严防火墙断网锁 (Kill-Switch)",
                    "开启后 Windows 防火墙仅放行 Mihomo、CareyClash 服务、局域网、DHCP 与 Tailscale，并阻断公网直连与 IPv6 泄露。确认开启？",
                    _isDark, "确认开启", "取消");
            }
            finally { _modalOpen = false; }
            if (!ok) return;
            _settings.KillSwitchEnabled = true;
            SettingsStore.Save(_settings);
            SyncSettingsToggles();
            RunPowerShellScript("killswitch_fw.ps1", "-Action enable", "已开启 Windows 防火墙极严断网锁 (Kill-Switch)！");
        }

        private void CheckWeeklyHabitSchedule()
        {
            try
            {
                if (string.IsNullOrEmpty(_settings.LastWeeklySuggestionUtc))
                {
                    _settings.LastWeeklySuggestionUtc = DateTime.UtcNow.ToString("yyyy-MM-dd");
                    SettingsStore.Save(_settings);
                    return;
                }
                DateTime last;
                if (DateTime.TryParse(_settings.LastWeeklySuggestionUtc, out last))
                {
                    if ((DateTime.UtcNow - last).TotalDays >= 7)
                    {
                        _settings.LastWeeklySuggestionUtc = DateTime.UtcNow.ToString("yyyy-MM-dd");
                        SettingsStore.Save(_settings);
                        LoadRuleSuggestions();
                    }
                }
            }
            catch { }
        }

        private void LoadRuleSuggestions()
        {
            if (_suggestionsStack == null) return;
            _suggestionsStack.Children.Clear();
            var list = _client.GenerateWeeklyRuleSuggestions(_settings);
            foreach (var sug in list)
            {
                var captured = sug;
                var box = new Border
                {
                    Background = new SolidColorBrush(ColBg),
                    CornerRadius = new CornerRadius(10),
                    Padding = new Thickness(10, 8, 10, 8),
                    Margin = new Thickness(0, 6, 0, 0)
                };
                var g = new Grid();
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                box.Child = g;

                var sp = new StackPanel();
                sp.Children.Add(new TextBlock { Text = captured.RuleLine, FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextPrimary), TextWrapping = TextWrapping.Wrap });
                sp.Children.Add(new TextBlock { Text = captured.Reason, FontSize = 10.5, Foreground = new SolidColorBrush(ColTextSub), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 2, 0, 0) });
                Grid.SetColumn(sp, 0);
                g.Children.Add(sp);

                var btnAdd = CreatePillActionButton("应用", true, delegate
                {
                    ApplyQuickDomainRule(captured.RuleLine);
                }, new Thickness(8, 0, 0, 0));
                btnAdd.VerticalAlignment = VerticalAlignment.Center;
                Grid.SetColumn(btnAdd, 1);
                g.Children.Add(btnAdd);

                _suggestionsStack.Children.Add(box);
            }
        }

        private void OnExecuteRuleCommand()
        {
            string cmd = _txtRuleCmd.Text.Trim();
            if (string.IsNullOrEmpty(cmd)) return;
            ApplyQuickDomainRule(cmd);
            _txtRuleCmd.Text="";
        }

        private string AvailableDownloadDefault()
        {
            return _nodes.Exists(n => !n.IsGroup && n.Name == _settings.DefaultDownloadNode)
                ? _settings.DefaultDownloadNode : "";
        }

        private void ShowModalInfo(string msg)
        {
            _modalOpen = true;
            try
            {
                bool isErr = !string.IsNullOrEmpty(msg) && (msg.Contains("失败") || msg.Contains("错误") || msg.Contains("异常"));
                ModalTheme.ShowAppleAlert(isErr ? "提示" : "CareyClash", msg, _isDark, isErr);
            }
            finally { _modalOpen = false; }
        }

        private static TextBlock CreateGroupHeader(string text)
        {
            return new TextBlock { Text = text, FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextSub), Margin = new Thickness(6, 10, 0, 6) };
        }

        private static Border CreateIosGroupCard()
        {
            return new Border
            {
                CornerRadius = new CornerRadius(CardRadius(_isGlass ? 8 : 16)),
                Background = new SolidColorBrush(ColCard),
                BorderBrush = Material != null ? Edge : _isGlass ? new SolidColorBrush(ColDivider) : null,
                BorderThickness = Material != null || _isGlass ? new Thickness(1) : new Thickness(0),
                Effect = CreateCardShadow()
            };
        }

        private static Border CreateSoftPill(TextBlock content, Thickness margin)
        {
            return new Border { Background = new SolidColorBrush(WpfColor.FromArgb(220, 255, 255, 255)), CornerRadius = new CornerRadius(12), Padding = new Thickness(12, 4, 12, 4), Margin = margin, Child = content };
        }

        private static Border CreateRightBentoCard(string iconGlyph, string title, TextBlock valueBlock, Action onClick)
        {
            var card = new Border { Height = 68, CornerRadius = new CornerRadius(CardRadius(_isGlass ? 8 : 18)), Background = new SolidColorBrush(ColCard), Padding = new Thickness(12, 10, 12, 10), Cursor = Cursors.Hand, Effect = CreateCardShadow() };
            card.MouseLeftButtonUp += delegate { onClick(); };
            var g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(36) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            card.Child = g;

            var iconBg = new Border { Width = 30, Height = 30, CornerRadius = new CornerRadius(15), Background = new SolidColorBrush(WpfColor.FromRgb(239, 244, 255)), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center, Child = new TextBlock { Text = iconGlyph, FontSize = 14, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
            Grid.SetColumn(iconBg, 0);
            g.Children.Add(iconBg);

            var txtStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(txtStack, 1);
            g.Children.Add(txtStack);
            txtStack.Children.Add(new TextBlock { Text = title, FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextPrimary), Margin = new Thickness(0, 0, 0, 2) });
            txtStack.Children.Add(valueBlock);
            return card;
        }

        private static Border CreatePillActionButton(string text, bool primary, Action onClick, Thickness margin)
        {
            var b = new Border
            {
                Background = new SolidColorBrush(primary ? ColActionBlue : ColCard),
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(12, 6, 12, 6),
                Margin = margin,
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = text, FontSize = 12, FontWeight = FontWeights.SemiBold, Foreground = primary ? AccentInk : new SolidColorBrush(ColTextPrimary), HorizontalAlignment = HorizontalAlignment.Center }
            };
            b.MouseLeftButtonUp += delegate { onClick(); };
            return b;
        }

        private Grid CreateActionRow(string icon, WpfColor iconBg, string title, UIElement rightEl, Action onClick, bool divider)
        {
            var row = CreateBaseSettingRow(icon, iconBg, title, rightEl, divider);
            row.Cursor = Cursors.Hand;
            row.Background = WpfBrushes.Transparent;
            row.MouseLeftButtonUp += delegate { onClick(); };
            return row;
        }

        private static Grid CreateBaseSettingRow(string icon, WpfColor iconBg, string title, UIElement rightEl, bool divider)
        {
            var container = new Grid { Height = 46 };
            var inner = new Grid { Margin = new Thickness(14, 0, 14, 0) };
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(36) });
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            container.Children.Add(inner);

            var squircle = new Border { Width = 26, Height = 26, CornerRadius = new CornerRadius(7), Background = new SolidColorBrush(iconBg), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center, Child = new TextBlock { Text = icon, FontSize = 12.5, Foreground = Material != null && iconBg == ColIosBlue ? AccentInk : WpfBrushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
            Grid.SetColumn(squircle, 0);
            inner.Children.Add(squircle);

            var lbl = new TextBlock { Text = title, FontSize = 12.5, Foreground = new SolidColorBrush(ColTextPrimary), VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
            Grid.SetColumn(lbl, 1);
            inner.Children.Add(lbl);

            Grid.SetColumn(rightEl, 2);
            inner.Children.Add(rightEl);

            if (divider) container.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ColDivider), VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(50, 0, 0, 0) });
            return container;
        }

        private ToggleButton CreateIosToggle(bool initial, Action<bool> onChanged)
        {
            var tb = new ToggleButton { Style = _iosToggleStyle, IsChecked = initial, VerticalAlignment = VerticalAlignment.Center };
            tb.Checked += delegate { if (!_suppressToggleEvents) onChanged(true); };
            tb.Unchecked += delegate { if (!_suppressToggleEvents) onChanged(false); };
            return tb;
        }

        private static Style CreateIosToggleStyle()
        {
            string xaml =
                "<Style xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' " +
                "xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' TargetType='ToggleButton'>" +
                "<Setter Property='Width' Value='44'/><Setter Property='Height' Value='26'/><Setter Property='Cursor' Value='Hand'/>" +
                "<Setter Property='Template'><Setter.Value><ControlTemplate TargetType='ToggleButton'>" +
                "<Border x:Name='Track' CornerRadius='13' Background='#E2E8F0'>" +
                "<Ellipse x:Name='Thumb' Width='22' Height='22' Fill='White' HorizontalAlignment='Left' Margin='2,0,0,0'>" +
                "<Ellipse.Effect><DropShadowEffect BlurRadius='4' ShadowDepth='1' Opacity='0.18'/></Ellipse.Effect></Ellipse></Border>" +
                "<ControlTemplate.Triggers><Trigger Property='IsChecked' Value='True'>" +
                "<Setter TargetName='Track' Property='Background' Value='#34C759'/>" +
                "<Setter TargetName='Thumb' Property='HorizontalAlignment' Value='Right'/>" +
                "<Setter TargetName='Thumb' Property='Margin' Value='0,0,2,0'/></Trigger></ControlTemplate.Triggers>" +
                "</ControlTemplate></Setter.Value></Setter></Style>";
            return (Style)XamlReader.Parse(xaml);
        }

        private static DropShadowEffect CreateCardShadow()
        {
            if (Material != null) return new DropShadowEffect { Color = WpfColor.FromRgb(5,12,24),
                BlurRadius = 3+7*Material.Depth, ShadowDepth = 3*Material.Depth, Opacity = Material.Depth*(_isDark ? .35 : .17) };
            if (_isGlass) return null;
            return new DropShadowEffect { Color = WpfColor.FromRgb(15, 23, 42), BlurRadius = 16, ShadowDepth = 2, Opacity = 0.055 };
        }

        private static WpfBrush CreateOrbHaloBrush(bool connected, bool busy)
        {
            WpfColor c = busy ? ColAmber : Material != null ? Material.Accent : (connected ? WpfColor.FromRgb(56, 189, 248) : WpfColor.FromRgb(148, 163, 184));
            return new RadialGradientBrush
            {
                GradientStops = new GradientStopCollection
                {
                    new GradientStop(WpfColor.FromArgb(connected ? (byte)76 : (byte)42, c.R, c.G, c.B), 0.35),
                    new GradientStop(WpfColor.FromArgb(0, c.R, c.G, c.B), 1.0)
                }
            };
        }

        private static WpfBrush CreateOrbSphereBrush(bool connected, bool busy)
        {
            if (Material != null) return new LinearGradientBrush(Material.Elevated, Material.Well, 75);
            if (_isDark)
            {
                if (busy) return new LinearGradientBrush(WpfColor.FromRgb(56, 40, 16), WpfColor.FromRgb(40, 28, 12), 45);
                if (connected) return new LinearGradientBrush(WpfColor.FromRgb(22, 52, 48), WpfColor.FromRgb(18, 38, 56), 45);
                return new LinearGradientBrush(WpfColor.FromRgb(46, 46, 54), WpfColor.FromRgb(34, 34, 40), 45);
            }
            if (busy) return new LinearGradientBrush(WpfColor.FromRgb(255, 251, 235), WpfColor.FromRgb(254, 243, 199), 45);
            if (connected) return new LinearGradientBrush(WpfColor.FromRgb(236, 253, 245), WpfColor.FromRgb(224, 242, 254), 45);
            return new LinearGradientBrush(WpfColor.FromRgb(255, 255, 255), WpfColor.FromRgb(241, 245, 249), 45);
        }

        private static Border CreatePipelineNodePill(string icon, string label, Action onClick)
        {
            var card = new Border
            {
                Height = 40,
                CornerRadius = new CornerRadius(12),
                Background = Material != null ? Raised : new SolidColorBrush(ColCard),
                BorderBrush = new SolidColorBrush(ColDivider),
                BorderThickness = new Thickness(1),
                Cursor = Cursors.Hand,
                Effect = CreateCardShadow()
            };
            card.MouseLeftButtonUp += delegate { onClick(); };
            var sp = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            sp.Children.Add(new TextBlock { Text = icon, FontSize = 13, Foreground = new SolidColorBrush(ColTextPrimary), Margin = new Thickness(0, 0, 5, 0), VerticalAlignment = VerticalAlignment.Center });
            sp.Children.Add(new TextBlock { Text = label, FontSize = 12, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColTextPrimary), VerticalAlignment = VerticalAlignment.Center });
            card.Child = sp;
            return card;
        }

        private static Grid CreatePipelineConnector(out Grid okLayer, out Grid failLayer, Action onFailClick)
        {
            var wrap = new Grid { VerticalAlignment = VerticalAlignment.Center, Height = 30 };

            okLayer = new Grid { VerticalAlignment = VerticalAlignment.Center };
            var okLine = new Border { Height = 2, Background = new SolidColorBrush(ColEmerald), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(2, 0, 10, 0), CornerRadius = new CornerRadius(1) };
            var okArrow = new TextBlock { Text = "▸", FontSize = 13, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColEmerald), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, -1, 1, 0) };
            okLayer.Children.Add(okLine);
            okLayer.Children.Add(okArrow);

            failLayer = new Grid { VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed, Cursor = Cursors.Hand, ToolTip = "检测到连接异常，点击查看原因并一键修复" };
            var failLine = new Border { Height = 2, Background = new SolidColorBrush(ColRose), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(2, 0, 2, 0), CornerRadius = new CornerRadius(1) };
            var failX = new Border
            {
                Width = 20,
                Height = 20,
                CornerRadius = new CornerRadius(10),
                Background = new SolidColorBrush(ColRose),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock { Text = "×", FontSize = 13.5, FontWeight = FontWeights.Bold, Foreground = WpfBrushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, -1.5, 0, 0) }
            };
            failLayer.Children.Add(failLine);
            failLayer.Children.Add(failX);
            failLayer.MouseLeftButtonUp += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; onFailClick(); };

            wrap.Children.Add(okLayer);
            wrap.Children.Add(failLayer);
            return wrap;
        }

        private void UpdatePipelineVisuals(PipelineHealth h)
        {
            if (_pipeLink1Ok == null || _pipeLink1Fail == null || _pipeLink2Ok == null || _pipeLink2Fail == null) return;
            _pipeLink1Ok.Visibility = h.AppToCoreOk ? Visibility.Visible : Visibility.Collapsed;
            _pipeLink1Fail.Visibility = h.AppToCoreOk ? Visibility.Collapsed : Visibility.Visible;
            _pipeLink2Ok.Visibility = h.CoreToProxyOk ? Visibility.Visible : Visibility.Collapsed;
            _pipeLink2Fail.Visibility = h.CoreToProxyOk ? Visibility.Collapsed : Visibility.Visible;

            WpfColor okBorder = WpfColor.FromArgb(95, 16, 185, 129);
            WpfColor errBorder = WpfColor.FromArgb(130, 244, 63, 94);
            if (_pipeNodeApp != null) _pipeNodeApp.BorderBrush = new SolidColorBrush(h.AppToCoreOk ? okBorder : ColDivider);
            if (_pipeNodeCore != null) _pipeNodeCore.BorderBrush = new SolidColorBrush(h.AppToCoreOk ? okBorder : errBorder);
            if (_pipeNodeProxy != null) _pipeNodeProxy.BorderBrush = new SolidColorBrush(h.CoreToProxyOk ? okBorder : errBorder);
        }

        private void ShowPipelineFixDialog(int stage)
        {
            var h = _pipeline ?? new PipelineHealth();
            bool isOk = (stage == 1) ? h.AppToCoreOk : h.CoreToProxyOk;
            string title = (stage == 1)
                ? (isOk ? "应用 → 核心：连接正常" : (string.IsNullOrEmpty(h.AppToCoreIssueTitle) ? "应用到核心连接异常" : h.AppToCoreIssueTitle))
                : (isOk ? "核心 → 代理：链路正常" : (string.IsNullOrEmpty(h.CoreToProxyIssueTitle) ? "核心到代理连接异常" : h.CoreToProxyIssueTitle));
            string detail = (stage == 1)
                ? (isOk ? "CareyClash 应用已稳定连接到本地 Mihomo 核心，端口与 TUN 虚拟网卡工作正常，无其他 VPN 冲突。" : h.AppToCoreIssueDetail)
                : (isOk ? "本地核心已通过当前节点稳定连通外网，AI 通道与下载通道正常运行。" : h.CoreToProxyIssueDetail);
            string action = (stage == 1) ? h.AppToCoreFixAction : h.CoreToProxyFixAction;

            _modalOpen = true;
            try
            {
                StackPanel body;
                var dlg = ModalTheme.CreateSheetWindow(isOk ? "链路状态正常" : "链路异常诊断", 386, isOk ? 235 : 285, _isDark, out body);

                var infoCard = new Border
                {
                    Background = new SolidColorBrush(ModalTheme.Card(_isDark)),
                    CornerRadius = new CornerRadius(14),
                    Padding = new Thickness(14, 12, 14, 12),
                    Margin = new Thickness(0, 4, 0, 12)
                };
                var cardStack = new StackPanel();
                cardStack.Children.Add(new TextBlock
                {
                    Text = (isOk ? "✅ " : "⚠️ ") + title,
                    FontSize = 13.8,
                    FontWeight = FontWeights.Bold,
                    Foreground = new SolidColorBrush(isOk ? ColEmerald : ColRose),
                    TextWrapping = TextWrapping.Wrap,
                    Margin = new Thickness(0, 0, 0, 8)
                });
                cardStack.Children.Add(new TextBlock
                {
                    Text = detail,
                    FontSize = 12.2,
                    Foreground = new SolidColorBrush(ModalTheme.TextSub(_isDark)),
                    TextWrapping = TextWrapping.Wrap,
                    LineHeight = 20
                });
                infoCard.Child = cardStack;
                body.Children.Add(infoCard);

                var footer = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 2, 0, 4) };
                if (!isOk)
                {
                    var btnFix = new Border
                    {
                        Background = new SolidColorBrush(ColActionBlue),
                        CornerRadius = new CornerRadius(10),
                        Padding = new Thickness(16, 8, 16, 8),
                        Cursor = Cursors.Hand,
                        Margin = new Thickness(0, 0, 8, 0),
                        Child = new TextBlock { Text = "一键修复", FontSize = 12.5, FontWeight = FontWeights.Bold, Foreground = AccentInk }
                    };
                    btnFix.MouseLeftButtonUp += delegate
                    {
                        dlg.Close();
                        ExecutePipelineFix(action);
                    };
                    footer.Children.Add(btnFix);
                }
                var btnClose = new Border
                {
                    Background = new SolidColorBrush(ModalTheme.Divider(_isDark)),
                    CornerRadius = new CornerRadius(10),
                    Padding = new Thickness(14, 8, 14, 8),
                    Cursor = Cursors.Hand,
                    Child = new TextBlock { Text = "关闭", FontSize = 12.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ModalTheme.TextPrimary(_isDark)) }
                };
                btnClose.MouseLeftButtonUp += delegate { dlg.Close(); };
                footer.Children.Add(btnClose);
                body.Children.Add(footer);

                dlg.ShowDialog();
            }
            finally { _modalOpen = false; RefreshStateAsync(); }
        }

        private void ExecutePipelineFix(string action)
        {
            if (action == "takeover") { TriggerCoreTakeover(); return; }
            if (_isBusy) return;
            _isBusy = true;
            UpdateOrbVisual(false, true, false);
            UpdateTrayIconState(false, true);
            _txtOrbState.Text = "修复中...";
            RunBackground(delegate
            {
                try
                {
                    if (action == "start_core") { _client.StartCore(_settings); Thread.Sleep(800); }
                    else if (action == "disable_sysproxy") { _client.DisableWindowsSystemProxy(); _client.RestartCore(_settings); Thread.Sleep(700); }
                    else { _client.TriggerHeal(_settings); _client.RestartCore(_settings); Thread.Sleep(800); }
                }
                catch (Exception ex) { InvokeUi(delegate { ShowModalInfo("修复失败：" + ex.Message); }); }
                finally { _isBusy = false; _lastIpFetchKey = ""; RefreshStateAsync(); }
            });
        }

        private void TriggerCoreTakeover()
        {
            if (_isBusy) return;
            _isBusy = true;
            UpdateOrbVisual(false, true, false);
            UpdateTrayIconState(false, true);
            _txtOrbState.Text = "接管中...";
            if (_txtHeroNode != null) _txtHeroNode.Text = "正在重启核心并重新接管网络...";
            RunBackground(delegate
            {
                try
                {
                    _client.ForceTakeoverAndRestartCore(_settings);
                }
                catch (Exception ex)
                {
                    InvokeUi(delegate { ShowModalInfo("重启核心失败：" + ex.Message); });
                }
                finally
                {
                    _isBusy = false;
                    _lastIpFetchKey = "";
                    RefreshStateAsync();
                }
            });
        }

        private static string FormatModeName(string mode)
        {
            string m = (mode ?? "rule").ToLowerInvariant();
            if (m == "global") return "全局";
            if (m == "direct") return "直连";
            return "规则";
        }

        private void CycleProxyMode()
        {
            string m = (_settings.Mode ?? "rule").ToLowerInvariant();
            string next = m == "rule" ? "global" : (m == "global" ? "direct" : "rule");
            _settings.Mode = next;
            _txtCardModeValue.Text = FormatModeName(next);
            RunBackground(delegate { _client.SetMode(_settings, next); });
        }

        private void OnPowerClicked()
        {
            if (_isBusy) return;
            if (_pipeline != null && _pipeline.CompetingProxyDetected)
            {
                TriggerCoreTakeover();
                return;
            }
            _isBusy = true;
            UpdateOrbVisual(false, true, false);
            UpdateTrayIconState(false, true);
            _txtOrbState.Text = _status.CoreRunning ? "断开中..." : "连接中...";

            RunBackground(delegate
            {
                try
                {
                    if (_status.CoreRunning) _client.StopCore(_settings);
                    else { _client.StartCore(_settings); Thread.Sleep(700); }
                }
                catch (Exception ex) { InvokeUi(delegate { ShowModalInfo(ex.Message); }); }
                finally { _isBusy = false; _lastIpFetchKey = ""; RefreshStateAsync(); }
            });
        }

        private void UpdateOrbVisual(bool connected, bool busy, bool warning)
        {
            bool amberState = busy || warning;
            _orbHalo.Fill = CreateOrbHaloBrush(connected && !warning, amberState);
            _orbOuter.Background = CreateOrbSphereBrush(connected && !warning, amberState);
            _orbOuter.BorderBrush = Material != null ? Edge : new SolidColorBrush(_isDark
                ? (amberState ? WpfColor.FromArgb(115, 251, 191, 36) : (connected ? WpfColor.FromArgb(110, 52, 211, 153) : WpfColor.FromArgb(65, 255, 255, 255)))
                : WpfColor.FromArgb(200, 255, 255, 255));
            WpfColor iconCol = amberState
                ? (_isDark ? WpfColor.FromRgb(251, 191, 36) : ColAmber)
                : (connected ? (_isDark ? WpfColor.FromRgb(52, 211, 153) : ColTeal) : (_isDark ? WpfColor.FromRgb(203, 213, 225) : ColTextSub));
            _orbPowerIcon.Data = Geometry.Parse(warning
                ? "M12,3 L22,20 L2,20 Z M12,9 L12,14 M12,17 L12,17.6"
                : "M12,3 L12,11 M16.95,6.05 A8,8 0 1,1 7.05,6.05");
            if (Material != null && connected && !amberState) iconCol = Material.Accent;
            _orbPowerIcon.Stroke = new SolidColorBrush(iconCol);
            _txtOrbState.Foreground = new SolidColorBrush(iconCol);
        }

        private void OpenAddSubscriptionModal()
        {
            _modalOpen = true;
            try
            {
                StackPanel body;
                var dlg = ModalTheme.CreateSheetWindow("双通道订阅（下载代理通道 + AI 代理通道）", 410, 355, _isDark, out body);

                var subCard = new Border
                {
                    Background = new SolidColorBrush(ModalTheme.Card(_isDark)),
                    CornerRadius = new CornerRadius(CardRadius(_isGlass ? 8 : 16)),
                    Padding = new Thickness(14, 12, 14, 12),
                    Margin = new Thickness(0, 2, 0, 8)
                };
                var subStack = new StackPanel();
                subCard.Child = subStack;

                subStack.Children.Add(new TextBlock { Text = "下载代理通道订阅（香港、日本、新加坡）", FontSize = 11.2, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ModalTheme.TextSub(_isDark)), Margin = new Thickness(0, 0, 0, 5) });
                _txtSubInput = new TextBox
                {
                    Text = _settings.SubscriptionUrl,
                    Height = 46,
                    TextWrapping = TextWrapping.Wrap,
                    FontSize = 11.2,
                    Padding = new Thickness(8, 6, 8, 6),
                    Background = new SolidColorBrush(ModalTheme.Bg(_isDark)),
                    Foreground = new SolidColorBrush(ModalTheme.TextPrimary(_isDark)),
                    CaretBrush = new SolidColorBrush(ModalTheme.TextPrimary(_isDark)),
                    BorderBrush = new SolidColorBrush(ModalTheme.Divider(_isDark)),
                    BorderThickness = new Thickness(1)
                };
                subStack.Children.Add(_txtSubInput);

                subStack.Children.Add(new TextBlock { Text = "AI 代理通道订阅（默认新加坡固定出口）", FontSize = 11.2, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ModalTheme.TextSub(_isDark)), Margin = new Thickness(0, 10, 0, 5) });
                _txtGoogleSubInput = new TextBox
                {
                    Text = _settings.GoogleLandingSubUrl,
                    Height = 46,
                    TextWrapping = TextWrapping.Wrap,
                    FontSize = 11.2,
                    Padding = new Thickness(8, 6, 8, 6),
                    Background = new SolidColorBrush(ModalTheme.Bg(_isDark)),
                    Foreground = new SolidColorBrush(ModalTheme.TextPrimary(_isDark)),
                    CaretBrush = new SolidColorBrush(ModalTheme.TextPrimary(_isDark)),
                    BorderBrush = new SolidColorBrush(ModalTheme.Divider(_isDark)),
                    BorderThickness = new Thickness(1)
                };
                subStack.Children.Add(_txtGoogleSubInput);
                subStack.Children.Add(new TextBlock
                {
                    Text = "只有 1 条订阅？留空第二栏即可自动复用双通道，AI 与下载可分别锁定不同节点，并自动关闭链式代理防自环。",
                    FontSize = 10.6,
                    Foreground = new SolidColorBrush(ModalTheme.TextSub(_isDark)),
                    TextWrapping = TextWrapping.Wrap,
                    Margin = new Thickness(0, 7, 0, 0)
                });

                var subBtnRow = new Grid { Margin = new Thickness(0, 12, 0, 0) };
                subBtnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                subBtnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
                subBtnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                subStack.Children.Add(subBtnRow);

                _txtImportBtnLabel = new TextBlock { Text = "同步双订阅", FontSize = 12.2, FontWeight = FontWeights.SemiBold, Foreground = AccentInk, HorizontalAlignment = HorizontalAlignment.Center };
                var btnImport = new Border { Background = new SolidColorBrush(ColActionBlue), CornerRadius = new CornerRadius(10), Padding = new Thickness(0, 9, 0, 9), Cursor = Cursors.Hand, Child = _txtImportBtnLabel };
                btnImport.MouseLeftButtonUp += delegate { OnImportSubscriptionClicked(); };
                Grid.SetColumn(btnImport, 0);
                subBtnRow.Children.Add(btnImport);

                var btnLocal = new Border
                {
                    Background = new SolidColorBrush(ModalTheme.Bg(_isDark)),
                    BorderBrush = new SolidColorBrush(ModalTheme.Divider(_isDark)),
                    BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(10),
                    Padding = new Thickness(0, 9, 0, 9),
                    Cursor = Cursors.Hand,
                    Child = new TextBlock { Text = "导入本地 YAML", FontSize = 12.2, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ModalTheme.TextPrimary(_isDark)), HorizontalAlignment = HorizontalAlignment.Center }
                };
                btnLocal.MouseLeftButtonUp += delegate
                {
                    ModalTheme.SuspendAutoClose = true;
                    try { OnImportLocalFileClicked(); }
                    finally { ModalTheme.SuspendAutoClose = false; }
                };
                Grid.SetColumn(btnLocal, 2);
                subBtnRow.Children.Add(btnLocal);

                body.Children.Add(subCard);
                dlg.ShowDialog();
            }
            finally { _modalOpen = false; RefreshStateAsync(); }
        }

        private void OnImportSubscriptionClicked()
        {
            string input = _txtSubInput != null ? _txtSubInput.Text.Trim() : _settings.SubscriptionUrl;
            string gUrl = _txtGoogleSubInput != null ? _txtGoogleSubInput.Text.Trim() : (_settings.GoogleLandingSubUrl ?? "");
            if (string.IsNullOrEmpty(input) && !string.IsNullOrEmpty(gUrl))
            {
                // Single subscription pasted in the second box -> promote to primary and enter single-sub dual-channel reuse
                input = gUrl;
                gUrl = "";
                if (_txtSubInput != null) _txtSubInput.Text = input;
                if (_txtGoogleSubInput != null) _txtGoogleSubInput.Text = "";
            }
            if (string.IsNullOrEmpty(input)) { ShowModalInfo("请先粘贴下载代理通道订阅链接。"); return; }
            if (_txtGoogleSubInput != null) _settings.GoogleLandingSubUrl = gUrl;

            if (_txtImportBtnLabel != null) _txtImportBtnLabel.Text = "同步中...";
            RunBackground(delegate
            {
                try
                {
                    string summary;
                    ConfigBuilder.ImportFromTextOrUrl(input, _settings, out summary);
                    if (_status.CoreRunning) { try { _client.RestartCore(_settings); } catch { } Thread.Sleep(700); }
                    InvokeUi(delegate
                    {
                        if (_txtImportBtnLabel != null) _txtImportBtnLabel.Text = "同步双订阅";
                        if (_txtSubBadge != null) _txtSubBadge.Text = _settings.SubscriptionName;
                        ShowModalInfo(summary);
                    });
                    RefreshStateAsync();
                }
                catch (Exception ex)
                {
                    InvokeUi(delegate { if (_txtImportBtnLabel != null) _txtImportBtnLabel.Text = "同步双订阅"; ShowModalInfo("同步失败：" + ex.Message); });
                }
            });
        }

        private void OnTrustCurrentWifiClicked()
        {
            RunBackground(delegate
            {
                string ssid = _client.GetCurrentWifiSsid();
                InvokeUi(delegate
                {
                    if (string.IsNullOrEmpty(ssid))
                    {
                        ShowModalInfo("当前未检测到 Wi-Fi 连接（可能正在使用有线网）。");
                        return;
                    }
                    string cur = (_txtTrustedWifi != null ? (_txtTrustedWifi.Text ?? "") : (_settings.TrustedWifiSsids ?? "")).Trim();
                    if (cur.IndexOf(ssid, StringComparison.OrdinalIgnoreCase) < 0)
                    {
                        cur = string.IsNullOrEmpty(cur) ? ssid : (cur + "," + ssid);
                    }
                    if (_txtTrustedWifi != null) _txtTrustedWifi.Text = cur;
                    _settings.TrustedWifiSsids = cur;
                    _settings.OnDemandWifiDirect = true;
                    SettingsStore.Save(_settings);
                    ShowModalInfo("已将当前 Wi-Fi「" + ssid + "」加入信任列表，连上它时将自动直连，离开自动恢复代理。");
                });
            });
        }

        private void LoadRecentDomains()
        {
            if (_recentDomainsStack == null) return;
            _recentDomainsStack.Children.Clear();
            RunBackground(delegate
            {
                var items = _client.FetchRecentDomains(_settings, 10);
                InvokeUi(delegate
                {
                    if (_recentDomainsStack == null) return;
                    _recentDomainsStack.Children.Clear();
                    if (items.Count == 0)
                    {
                        _recentDomainsStack.Children.Add(new TextBlock { Text = "暂无最近访问记录，浏览网页后点击刷新即可。", FontSize = 11, Foreground = new SolidColorBrush(ColTextSub), Margin = new Thickness(0, 4, 0, 4) });
                        return;
                    }
                    foreach (var it in items)
                    {
                        var captured = it;
                        var row = new Border
                        {
                            Background = new SolidColorBrush(ColBg),
                            CornerRadius = new CornerRadius(9),
                            Padding = new Thickness(8, 6, 8, 6),
                            Margin = new Thickness(0, 4, 0, 0)
                        };
                        var g = new Grid();
                        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                        row.Child = g;

                        var left = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                        left.Children.Add(new TextBlock { Text = captured.Host, FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColTextPrimary), TextTrimming = TextTrimming.CharacterEllipsis });
                        left.Children.Add(new TextBlock { Text = "当前：" + captured.Route, FontSize = 10, Foreground = new SolidColorBrush(ColTextSub) });
                        Grid.SetColumn(left, 0);
                        g.Children.Add(left);

                        var btns = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
                        btns.Children.Add(CreateMiniRuleBtn("直连", ColEmerald, delegate { ApplyQuickDomainRule("直连 " + captured.Host); }));
                        btns.Children.Add(CreateMiniRuleBtn("AI落地", ColIosBlue, delegate { ApplyQuickDomainRule("AI落地 " + captured.Host); }));
                        btns.Children.Add(CreateMiniRuleBtn("机场", ColAmber, delegate { ApplyQuickDomainRule("机场 " + captured.Host); }));
                        Grid.SetColumn(btns, 1);
                        g.Children.Add(btns);

                        _recentDomainsStack.Children.Add(row);
                    }
                });
            });
        }

        private Border CreateMiniRuleBtn(string text, WpfColor col, Action onClick)
        {
            var b = new Border
            {
                Background = new SolidColorBrush(WpfColor.FromArgb(28, col.R, col.G, col.B)),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(6, 3, 6, 3),
                Margin = new Thickness(4, 0, 0, 0),
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = text, FontSize = 10, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(col) }
            };
            b.MouseLeftButtonUp += delegate { onClick(); };
            return b;
        }

        private void ApplyQuickDomainRule(string cmd)
        {
            try{
                var draft=SettingsStore.Load();
                _client.ApplyNaturalRuleCommand(draft,cmd,true);
                var owner=_txtRuleCmd==null?null:Window.GetWindow(_txtRuleCmd);
                if(owner!=null&&owner!=this)owner.Close();
                GuardApply(new{draft.CustomRules});
            }catch{Message106("请检查分流指令和域名。");}
        }

        private void OnImportLocalFileClicked()
        {
            _modalOpen = true;
            try
            {
                var ofd = new OpenFileDialog { Filter = "Clash 配置文件 (*.yaml;*.yml;*.txt)|*.yaml;*.yml;*.txt|所有文件 (*.*)|*.*" };
                if (ofd.ShowDialog() == true)
                {
                    _txtSubInput.Text = ofd.FileName;
                    OnImportSubscriptionClicked();
                }
            }
            finally { _modalOpen = false; }
        }

        private void RunDelayTestAll()
        {
            if (!_status.CoreRunning)
            {
                ShowModalInfo("请先在首页点击大圆钮启动连接，内核运行后即可一键全部测速。");
                return;
            }
            if (_nodes.Count == 0 && _aiNodes.Count == 0) return;
            _txtTestAllLabel.Text = "测速中...";
            RunBackground(delegate
            {
                var snapshot = new List<ProxyNodeInfo>(_nodes);
                var aiSnapshot = new List<ProxyNodeInfo>(_aiNodes);
                var batchDelays = new Dictionary<string, int>(StringComparer.Ordinal);
                var dictLock = new object();

                var allToTest = new List<ProxyNodeInfo>();
                allToTest.AddRange(snapshot);
                allToTest.AddRange(aiSnapshot);

                int remaining = allToTest.Count;
                var doneEvt = new ManualResetEvent(false);
                foreach (var node in allToTest)
                {
                    var captured = node;
                    ThreadPool.QueueUserWorkItem(delegate
                    {
                        try
                        {
                            int d = _client.TestNodeDelay(_settings, captured.Name);
                            captured.Delay = d;
                            if (!captured.IsGroup)
                            {
                                lock (dictLock) { batchDelays[captured.Name] = d; }
                            }
                        }
                        finally { if (Interlocked.Decrement(ref remaining) == 0) doneEvt.Set(); }
                    });
                }
                doneEvt.WaitOne(8500);

                NodeHistoryStore.RecordBatch(batchDelays, "ui_test");

                snapshot.Sort(delegate(ProxyNodeInfo a, ProxyNodeInfo b)
                {
                    if (a.IsGroup != b.IsGroup) return a.IsGroup ? -1 : 1;
                    int da = a.Delay > 0 ? a.Delay : 99999;
                    int db = b.Delay > 0 ? b.Delay : 99999;
                    return da.CompareTo(db);
                });
                _nodes = snapshot;
                _aiNodes = aiSnapshot;
                string twDef = AvailableDownloadDefault();
                _pinnedTop5 = NodeScorer.BuildTop5FromNodes(_nodes, twDef);

                InvokeUi(delegate { _txtTestAllLabel.Text = "全部测速"; RenderNodeList(); });
            });
        }

        private void SelectNodeAsync(string nodeName)
        {
            RunBackground(delegate
            {
                try
                {
                    if (_status.CoreRunning) _client.SelectNode(_settings, _activeGroup, nodeName);
                    else { _settings.LastSelectedNode = nodeName; SettingsStore.Save(_settings); }
                    _currentNode = nodeName;
                    RefreshStateAsync();
                }
                catch { }
            });
        }

        private void SelectAiNodeAsync(string nodeName)
        {
            RunBackground(delegate
            {
                try
                {
                    if (_status.CoreRunning) _client.SelectGroupNode(_settings, _settings.AiGroupName, nodeName, true);
                    else { _settings.AiSelectedNode = nodeName; SettingsStore.Save(_settings); }
                    _currentAiNode = nodeName;
                    RefreshStateAsync();
                }
                catch { }
            });
        }

        private List<ProxyNodeInfo> ChannelNodes(bool ai)
        {
            var seen = new HashSet<string>(StringComparer.Ordinal);
            return (ai ? _aiNodes : _nodes).FindAll(n => !n.IsGroup && NodeScorer.IsRealNode(n.Name, n.Type)
                && n.Name != _activeGroup && n.Name != _settings.AiGroupName && seen.Add(n.Name));
        }

        private string DefaultName(bool ai)
        {
            string name = ai ? _settings.DefaultAiNode : _settings.DefaultDownloadNode;
            return string.IsNullOrWhiteSpace(name) ? "未指定" : name;
        }

        private void AddDefaultHeader(bool ai)
        {
            var bar = new DockPanel { Margin = new Thickness(6, 4, 2, 8) };
            var button = CreatePillActionButton("切换默认节点", true, delegate { PickDefaultNode(ai); }, new Thickness(8, 0, 0, 0));
            button.Padding = new Thickness(9, 5, 9, 5);
            DockPanel.SetDock(button, Dock.Right);
            bar.Children.Add(button);
            string label = (ai ? "默认 AI 节点：" : "默认下载节点：") + DefaultName(ai);
            bar.Children.Add(new TextBlock { Text = label, ToolTip = label, FontSize = 12, FontWeight = FontWeights.SemiBold,
                VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis,
                Foreground = new SolidColorBrush(ColTextPrimary) });
            _nodesListStack.Children.Add(bar);
        }

        private void PickDefaultNode(bool ai)
        {
            if (_applyingDefault) return;
            var nodes = ChannelNodes(ai);
            if (nodes.Count == 0) { SetNodeStatus("暂无可选节点，请先同步订阅。"); return; }
            string current = ai ? _settings.DefaultAiNode : _settings.DefaultDownloadNode;
            string target = null;
            _modalOpen = true;
            try
            {
                StackPanel body;
                var picker = ModalTheme.CreateSheetWindow(ai ? "切换默认 AI 节点" : "切换默认下载节点",
                    380, Math.Min(490, 104 + 50 * nodes.Count), _isDark, out body);
                picker.Owner = this;
                foreach (var node in nodes)
                {
                    string name = node.Name;
                    bool active = name == current;
                    var row = new DockPanel();
                    var delay = new TextBlock { Text = node.Delay > 0 ? node.Delay + " ms" : node.Delay == 0 ? "超时" : "未测速",
                        FontSize = 12, Foreground = new SolidColorBrush(node.Delay > 0 ? ColEmerald : ColTextSub),
                        Margin = new Thickness(10, 0, 0, 0) };
                    DockPanel.SetDock(delay, Dock.Right);
                    row.Children.Add(delay);
                    row.Children.Add(new TextBlock { Text = (active ? "★ 默认  " : "") + name, ToolTip = name,
                        FontWeight = active ? FontWeights.Bold : FontWeights.Normal, TextTrimming = TextTrimming.CharacterEllipsis,
                        Foreground = new SolidColorBrush(active ? ColIosBlue : ColTextPrimary) });
                    var item = new Border { Child = row, Cursor = Cursors.Hand, Padding = new Thickness(12, 10, 12, 10),
                        Margin = new Thickness(0, 0, 0, 5), CornerRadius = new CornerRadius(10),
                        Background = new SolidColorBrush(active ? WpfColor.FromArgb(35, 0, 122, 255) : ColCard) };
                    item.MouseLeftButtonUp += delegate { target = name; picker.Close(); };
                    body.Children.Add(item);
                }
                picker.ShowDialog();
            }
            finally { _modalOpen = false; }
            if (target != null) ConfirmDefaultNode(ai, target);
        }

        private void AttachDefaultMenu(Grid row, bool ai, string name)
        {
            var action = new MenuItem { Header = "设为默认", IsEnabled = name != (ai ? _settings.DefaultAiNode : _settings.DefaultDownloadNode) };
            action.Click += delegate { ConfirmDefaultNode(ai, name); };
            row.ContextMenu = new ContextMenu();
            row.ContextMenu.Items.Add(action);
        }

        private void SetNodeStatus(string message)
        {
            _nodeStatus.Text = message;
            _nodeStatus.ToolTip = message;
        }

        private void ConfirmDefaultNode(bool ai, string target)
        {
            if (_applyingDefault || target == (ai ? _settings.DefaultAiNode : _settings.DefaultDownloadNode)) return;
            string channel = ai ? "AI代理通道" : "下载代理通道";
            _modalOpen = true;
            try
            {
                if (Forms.MessageBox.Show(this, "确认把默认【" + channel + "】节点「" + DefaultName(ai) + "」切换成「" + target + "」吗？",
                    "确认切换默认节点（1/2）", Forms.MessageBoxButtons.YesNo, Forms.MessageBoxIcon.Question,
                    Forms.MessageBoxDefaultButton.Button2) != Forms.DialogResult.Yes) return;
                if (Forms.MessageBox.Show(this, "切换到「" + target + "」，有可能对你的 Claude、Gemini 等高风险 AI 工具产生影响，甚至存在封号的风险，确认继续吗？",
                    "高风险二次确认（2/2）", Forms.MessageBoxButtons.YesNo, Forms.MessageBoxIcon.Warning,
                    Forms.MessageBoxDefaultButton.Button2) != Forms.DialogResult.Yes) return;
                if (!ChannelNodes(ai).Exists(n => n.Name == target))
                {
                    SetNodeStatus("节点已不可用，请重新选择。");
                    return;
                }
                SettingsStore.SaveDefaultNode(_settings, ai, target);
            }
            catch (Exception ex) { SetNodeStatus("保存失败：" + ex.Message); return; }
            finally { _modalOpen = false; }

            _applyingDefault = true;
            string group = ai ? _settings.AiGroupName : _activeGroup;
            SetNodeStatus(channel + "默认节点已保存，正在应用…");
            RenderNodeList();
            RunBackground(delegate
            {
                string message;
                bool switched = false;
                try
                {
                    var status = _client.GetDaemonStatus(_settings);
                    if (!status.CoreRunning) message = "已保存，下次连接时生效";
                    else if (ai && status.AiIpDriftDetected) message = "已保存，请先解除 AI 出口保护";
                    else
                    {
                        _client.SwitchGroup(_settings, group, target);
                        switched = true;
                        message = "已切换";
                    }
                }
                catch (Exception ex) { message = "已保存，实时切换失败：" + ex.Message; }
                InvokeUi(delegate
                {
                    _applyingDefault = false;
                    if (switched || !_status.CoreRunning)
                    {
                        if (ai) _currentAiNode = target;
                        else _currentNode = target;
                    }
                    SetNodeStatus(channel + message + " · " + target);
                    RenderNodeList();
                    RefreshStateAsync();
                });
            });
        }

        private void RefreshStateAsync()
        {
            if (_isExiting) return;
            RunBackground(delegate
            {
                var st = _client.GetDaemonStatus(_settings);
                _status = st;
                InvokeUi(UpdateBanners);

                List<ProxyNodeInfo> nodes = null;
                List<ProxyNodeInfo> aiNodes = null;
                string grp = _activeGroup;
                string cur = _currentNode;
                string curAi = _currentAiNode;
                if (st.CoreRunning)
                {
                    try { nodes = _client.FetchNodes(_settings, out grp, out cur); }
                    catch { }
                    try { aiNodes = _client.FetchAiGroupNodes(_settings, out curAi); }
                    catch { }
                }
                if (nodes == null || nodes.Count == 0 || aiNodes == null || aiNodes.Count == 0)
                {
                    List<ProxyNodeInfo> offAirport, offAi;
                    _client.ReadOfflineNodesFromYaml(_settings, out offAirport, out offAi);
                    if (nodes == null || nodes.Count == 0)
                    {
                        nodes = offAirport;
                        if (!st.CoreRunning || string.IsNullOrEmpty(cur))
                            cur = offAirport.Exists(n => n.Name == _settings.DefaultDownloadNode) ? _settings.DefaultDownloadNode
                                : offAirport.Exists(n => n.Name == _settings.LastSelectedNode) ? _settings.LastSelectedNode
                                : offAirport.Count > 0 ? offAirport[0].Name : "";
                    }
                    if (aiNodes == null || aiNodes.Count == 0)
                    {
                        aiNodes = offAi;
                        if (!st.CoreRunning || string.IsNullOrEmpty(curAi))
                            curAi = offAi.Count == 0 ? "" : NodeScorer.FixedAiNode(_settings, offAi.ConvertAll(n => n.Name));
                    }
                }

                string wifiSsid = !string.IsNullOrEmpty(st.ActiveWifiSsid) ? st.ActiveWifiSsid : _client.GetCurrentWifiSsid();
                var pipe = _client.InspectPipelineAndConflicts(_settings, st);
                _pipeline = pipe;

                int curDelay = -1;
                if (nodes != null)
                {
                    foreach (var n in nodes) { if (string.Equals(n.Name, cur, StringComparison.Ordinal)) { curDelay = n.Delay; break; } }
                }

                InvokeUi(delegate
                {
                    bool busy = _isBusy || st.HealthState == "healing";
                    bool conflict = pipe.CompetingProxyDetected;
                    bool trulyConnected = st.CoreRunning && !conflict && pipe.AppToCoreOk;
                    UpdateOrbVisual(trulyConnected, busy, conflict);
                    UpdateTrayIconState(trulyConnected, busy || conflict);
                    UpdatePipelineVisuals(pipe);

                    if (_conflictStatusBar != null)
                    {
                        _conflictStatusBar.Visibility = conflict ? Visibility.Visible : Visibility.Collapsed;
                        if (conflict && _txtConflictBarMsg != null)
                        {
                            string who = string.IsNullOrEmpty(pipe.CompetingProxyName) ? "另一个代理进程" : pipe.CompetingProxyName;
                            _txtConflictBarMsg.Text = who + " 已打开，CareyClash 失效中";
                            _conflictStatusBar.ToolTip = "另一个代理进程已打开，CareyClash失效中，点击即可重启核心";
                        }
                    }

                    _skyline.ShowNode(st.CoreRunning ? curAi : "",_settings.ShowCitySkyline);
                    if (_retryDownload != null)
                    {
                        _retryDownload.Visibility = st.CoreRunning && !string.IsNullOrEmpty(st.DownloadRecovery) ? Visibility.Visible : Visibility.Collapsed;
                        _retryDownload.ToolTip = st.DownloadRecovery;
                        _retryDownload.Content = "立即尝试切回  ·  " + st.DownloadRecovery;
                    }
                    if (_aiDriftAlertBar != null)
                    {
                        _aiDriftAlertBar.Visibility = st.AiIpDriftDetected ? Visibility.Visible : Visibility.Collapsed;
                        if (st.AiIpDriftDetected && _txtAiDriftMsg != null)
                        {
                            _txtAiDriftMsg.Text = string.IsNullOrEmpty(st.AiIpDriftMessage)
                                ? "检测到 AI 出口 IP 漂移，已自动熔断 CareyAI 为 REJECT！"
                                : st.AiIpDriftMessage;
                        }
                    }

                    if (!string.IsNullOrEmpty(st.AiExitIp) && st.AiExitIp != "--")
                    {
                        _lastKnownAiIp = st.AiExitIp;
                    }
                    if (st.KillSwitchActive != _settings.KillSwitchEnabled)
                    {
                        _settings.KillSwitchEnabled = st.KillSwitchActive;
                        SyncSettingsToggles();
                    }
                    UpdateAiIpLockVisuals();

                    if (_txtCurrentWifiLabel != null)
                    {
                        _txtCurrentWifiLabel.Text = string.IsNullOrEmpty(wifiSsid)
                            ? "当前 Wi-Fi：未连接（有线网）"
                            : ("当前 Wi-Fi：" + wifiSsid + (st.WifiBypassActive ? "（已自动直连）" : ""));
                    }

                    if (st.CoreRunning && conflict)
                    {
                        _txtOrbState.Text = "失效中";
                        _txtHeroNode.Text = "被 " + (string.IsNullOrEmpty(pipe.CompetingProxyName) ? "其他代理" : pipe.CompetingProxyName) + " 顶掉 · 点击接管";
                        _txtHomeAiNode.Text = string.IsNullOrEmpty(curAi) ? "已暂停" : curAi;
                        _txtHomeDlNode.Text = string.IsNullOrEmpty(cur) ? "已暂停" : cur;
                        _txtHomeAiIp.Text = "IP：已被接管";
                        _txtHomeDlIp.Text = "IP：已被接管";
                        if (_txtHomeAiDelay != null) { _txtHomeAiDelay.Text = "延迟 --"; _txtHomeAiDelay.Foreground = new SolidColorBrush(ColTextSub); }
                        if (_txtHomeDlDelay != null) { _txtHomeDlDelay.Text = "延迟 --"; _txtHomeDlDelay.Foreground = new SolidColorBrush(ColTextSub); }
                        _lastIpFetchKey = "";
                    }
                    else if (st.CoreRunning)
                    {
                        _txtOrbState.Text = st.WifiBypassActive ? "信任直连" : (st.HealthState == "healing" ? "巡检中" : (!pipe.CoreToProxyOk ? "链路异常" : "已连接"));
                        _txtHeroNode.Text = string.IsNullOrEmpty(curAi)
                            ? (string.IsNullOrEmpty(cur) ? "已连接节点" : cur)
                            : ("AI: " + curAi);

                        string aiDisplay = string.IsNullOrEmpty(curAi) ? "未同步" : curAi;
                        string dlDisplay = string.IsNullOrEmpty(cur) ? DefaultName(false) : cur;
                        _txtHomeAiNode.Text = aiDisplay;
                        _txtHomeDlNode.Text = dlDisplay;

                        if (curDelay > 0 && _txtHomeDlDelay != null)
                        {
                            _txtHomeDlDelay.Text = "延迟 " + curDelay + " ms";
                            _txtHomeDlDelay.Foreground = new SolidColorBrush(curDelay < 200 ? ColEmerald : ColAmber);
                        }

                        string ipKey = aiDisplay + "|" + dlDisplay + "|" + (pipe.CoreToProxyOk ? "1" : "0");
                        if (pipe.CoreToProxyOk && ipKey != _lastIpFetchKey && !_ipFetchInFlight)
                        {
                            _lastIpFetchKey = ipKey;
                            _ipFetchInFlight = true;
                            _txtHomeAiIp.Text = "IP：查询中...";
                            _txtHomeDlIp.Text = "IP：查询中...";
                            string capAi = curAi;
                            string capDl = cur;
                            RunBackground(delegate
                            {
                                string aiIp = "--", dlIp = "--";
                                int aiMs = -1, dlMs = -1;
                                try
                                {
                                    _client.FetchDualChannelIps(_settings, out aiIp, out dlIp);
                                    if (!string.IsNullOrEmpty(capAi)) aiMs = _client.TestNodeDelay(_settings, capAi);
                                    if (!string.IsNullOrEmpty(capDl)) dlMs = _client.TestNodeDelay(_settings, capDl);
                                }
                                finally
                                {
                                    _ipFetchInFlight = false;
                                    InvokeUi(delegate
                                    {
                                        if (_status.CoreRunning && (_pipeline == null || !_pipeline.CompetingProxyDetected))
                                        {
                                            if (!string.IsNullOrEmpty(aiIp) && aiIp != "--") _lastKnownAiIp = aiIp;
                                            _txtHomeAiIp.Text = "IP：" + aiIp;
                                            _txtHomeDlIp.Text = "IP：" + dlIp;
                                            if (_txtHomeAiDelay != null)
                                            {
                                                _txtHomeAiDelay.Text = aiMs > 0 ? ("延迟 " + aiMs + " ms") : "延迟 --";
                                                _txtHomeAiDelay.Foreground = new SolidColorBrush(aiMs > 0 ? (aiMs < 250 ? ColEmerald : ColAmber) : ColTextSub);
                                            }
                                            if (_txtHomeDlDelay != null)
                                            {
                                                _txtHomeDlDelay.Text = dlMs > 0 ? ("延迟 " + dlMs + " ms") : "延迟 --";
                                                _txtHomeDlDelay.Foreground = new SolidColorBrush(dlMs > 0 ? (dlMs < 200 ? ColEmerald : ColAmber) : ColTextSub);
                                            }
                                        }
                                    });
                                }
                            });
                        }
                    }
                    else
                    {
                        _txtOrbState.Text = "未连接";
                        _txtHeroNode.Text = File.Exists(AppPaths.CoreExePath) ? "点击按钮一键稳连" : "缺少 core\\mihomo.exe";
                        _txtHomeAiNode.Text = "未连接";
                        _txtHomeAiIp.Text = "IP：--";
                        if (_txtHomeAiDelay != null) { _txtHomeAiDelay.Text = "延迟 --"; _txtHomeAiDelay.Foreground = new SolidColorBrush(ColTextSub); }
                        _txtHomeDlNode.Text = "未连接";
                        _txtHomeDlIp.Text = "IP：--";
                        if (_txtHomeDlDelay != null) { _txtHomeDlDelay.Text = "延迟 --"; _txtHomeDlDelay.Foreground = new SolidColorBrush(ColTextSub); }
                        _lastIpFetchKey = "";
                    }

                    _currentDelay = curDelay;
                    if (_txtCardStatsValue != null)
                    {
                        _txtCardStatsValue.Text = TrafficStore.FormatBytes(TrafficStore.Load().TotalProxyBytes);
                    }

                    if (st.ServiceReachable)
                    {
                        _txtServiceBadge.Text = "运行中 ›";
                        _txtServiceBadge.Foreground = new SolidColorBrush(ColEmerald);
                    }
                    else
                    {
                        _txtServiceBadge.Text = "点击安装 ›";
                        _txtServiceBadge.Foreground = new SolidColorBrush(ColAmber);
                    }

                    if (_txtCardModeValue != null)
                    {
                        _txtCardModeValue.Text = st.WifiBypassActive ? "直连(Wi-Fi)" : FormatModeName(_settings.Mode);
                    }

                    if (aiNodes != null)
                    {
                        _aiNodes = aiNodes;
                        _currentAiNode = curAi;
                        if (nodes == null) RenderNodeList();
                    }

                    if (nodes != null)
                    {
                        _activeGroup = grp;
                        _currentNode = cur;
                        _nodes = nodes;
                        RenderNodeList();

                        if (!_startupAuditDone && st.CoreRunning)
                        {
                            _startupAuditDone = true;
                            RunClaudeAuditAsync();
                        }
                    }

                });
            });
        }

        private void SwitchNodeSubTab(int idx)
        {
            _nodeSubTab = idx;
            UpdateNodeSubTabVisuals();
            RenderNodeList();
        }

        private void UpdateNodeSubTabVisuals()
        {
            if (_btnSubTabGoogle == null || _btnSubTabAirport == null) return;
            bool isGoogle = (_nodeSubTab == 0);
            _btnSubTabGoogle.Background = isGoogle ? new SolidColorBrush(ColCard) : WpfBrushes.Transparent;
            _btnSubTabGoogle.Effect = isGoogle ? CreateCardShadow() : null;
            _txtSubTabGoogle.Foreground = new SolidColorBrush(isGoogle ? ColIosBlue : ColTextSub);
            _txtSubTabGoogle.FontWeight = isGoogle ? FontWeights.Bold : FontWeights.SemiBold;

            _btnSubTabAirport.Background = !isGoogle ? new SolidColorBrush(ColCard) : WpfBrushes.Transparent;
            _btnSubTabAirport.Effect = !isGoogle ? CreateCardShadow() : null;
            _txtSubTabAirport.Foreground = new SolidColorBrush(!isGoogle ? ColIosBlue : ColTextSub);
            _txtSubTabAirport.FontWeight = !isGoogle ? FontWeights.Bold : FontWeights.SemiBold;
        }

        private void RenderNodeList()
        {
            _nodesListStack.Children.Clear();
            var histDb = NodeHistoryStore.Load();

            AddDefaultHeader(_nodeSubTab == 0);
            if (_nodeSubTab == 0)
            {
                bool isSingleSubReuse = ConfigBuilder.IsSingleSubscriptionReuseMode(_settings);
                var aiCard = CreateIosGroupCard();
                aiCard.BorderBrush = new SolidColorBrush(WpfColor.FromArgb(80, 99, 102, 241));
                aiCard.BorderThickness = new Thickness(1);
                var aiStack = new StackPanel();
                aiCard.Child = aiStack;

                aiStack.Children.Add(new Border
                {
                    Background = new SolidColorBrush(_isDark ? WpfColor.FromArgb(45, 99, 102, 241) : WpfColor.FromRgb(238, 242, 255)),
                    CornerRadius = new CornerRadius(15, 15, 0, 0),
                    Padding = new Thickness(12, 7, 12, 7),
                    Child = new TextBlock
                    {
                        Text = isSingleSubReuse
                            ? "单订阅双通道复用模式 · 已自动关闭链式防自环，可独立锁定 AI 节点"
                            : "AI 代理通道 · 默认新加坡，缺少固定节点时阻断",
                        FontSize = 10.8,
                        FontWeight = FontWeights.SemiBold,
                        Foreground = new SolidColorBrush(_isDark ? WpfColor.FromRgb(199, 210, 254) : WpfColor.FromRgb(67, 56, 202))
                    }
                });

                var realAiNodes = ChannelNodes(true);
                if (realAiNodes.Count == 0)
                {
                    var emptyStack = new StackPanel { Margin = new Thickness(16, 22, 16, 22), HorizontalAlignment = HorizontalAlignment.Center };
                    emptyStack.Children.Add(new TextBlock
                    {
                        Text = "尚未加载 AI 代理通道节点",
                        FontSize = 13,
                        FontWeight = FontWeights.SemiBold,
                        Foreground = new SolidColorBrush(ColTextPrimary),
                        HorizontalAlignment = HorizontalAlignment.Center
                    });
                    emptyStack.Children.Add(new TextBlock
                    {
                        Text = "请先以管理员身份运行「一键编译并启动.bat」更新后台服务，再点下方同步双订阅。",
                        FontSize = 11.2,
                        Foreground = new SolidColorBrush(ColTextSub),
                        TextWrapping = TextWrapping.Wrap,
                        TextAlignment = TextAlignment.Center,
                        Margin = new Thickness(0, 6, 0, 12)
                    });
                    var btnSyncNow = CreatePillActionButton("立即同步双订阅", true, delegate { OnImportSubscriptionClicked(); }, new Thickness(0));
                    btnSyncNow.HorizontalAlignment = HorizontalAlignment.Center;
                    emptyStack.Children.Add(btnSyncNow);
                    aiStack.Children.Add(emptyStack);
                }
                else
                {
                    for (int i = 0; i < realAiNodes.Count; i++)
                    {
                        var n = realAiNodes[i];
                        string roleTag = n.Name == _settings.DefaultAiNode ? "★ 默认" : "AI";
                        var st = NodeHistoryStore.GetTenDayStats(histDb, n.Name);
                        aiStack.Children.Add(CreateAiNodeRow(n, roleTag, st.Label, i < realAiNodes.Count - 1));
                    }
                }
                _nodesListStack.Children.Add(aiCard);

                // Routing summary hint card
                var tipCard = CreateIosGroupCard();
                tipCard.Margin = new Thickness(0, 12, 0, 0);
                tipCard.Padding = new Thickness(14, 11, 14, 11);
                var tipStack = new StackPanel();
                tipStack.Children.Add(new TextBlock
                {
                    Text = isSingleSubReuse
                        ? "链路模式：单订阅自动复用双通道（已自动关闭链式代理防自环）"
                        : (_settings.EnableAiChainRelay
                            ? (_settings.EnableHighAvailRelay
                                ? "链路模式：CareyRelay 自动高可用中转 → AI 固定出口"
                                : "链路模式：下载通道中转 → AI 代理通道落地")
                            : "链路模式：直连 AI 代理通道"),
                    FontSize = 12,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = new SolidColorBrush(ColTextPrimary)
                });
                tipStack.Children.Add(new TextBlock
                {
                    Text = "外网和 YouTube 网页、视频共用固定出口。专用文件下载可自动避险。",
                    FontSize = 11,
                    Foreground = new SolidColorBrush(ColTextSub),
                    TextWrapping = TextWrapping.Wrap,
                    Margin = new Thickness(0, 4, 0, 0)
                });
                tipCard.Child = tipStack;
                _nodesListStack.Children.Add(tipCard);
                return;
            }

            string defaultTw = AvailableDownloadDefault();
            var downloads = ChannelNodes(false);
            // Top 5 Backup Recommendations: Hong Kong > Japan > Singapore + 10-day stability weight
            List<RecommendedNode> top5ToShow = (_pinnedTop5 != null && _pinnedTop5.Count > 0)
                ? _pinnedTop5
                : NodeScorer.BuildTop5FromNodes(_nodes, defaultTw);

            top5ToShow = top5ToShow.FindAll(r => r.Name != defaultTw && downloads.Exists(n => n.Name == r.Name));
            if (top5ToShow.Count > 0)
            {
                _nodesListStack.Children.Add(CreateGroupHeader("★ 备选推荐 Top 5（香港 › 日本 › 新加坡 · 10日加权）"));
                var recCard = CreateIosGroupCard();
                var recStack = new StackPanel();
                recCard.Child = recStack;
                for (int i = 0; i < top5ToShow.Count; i++)
                {
                    var r = top5ToShow[i];
                    var info = new ProxyNodeInfo { Name = r.Name, Delay = r.Delay };
                    var st = NodeHistoryStore.GetTenDayStats(histDb, r.Name);
                    string relSub = !string.IsNullOrEmpty(st.Label) ? st.Label : r.ReliabilityText;
                    recStack.Children.Add(CreateNodeRow(info, r.Tag, relSub, i < top5ToShow.Count - 1));
                }
                _nodesListStack.Children.Add(recCard);
            }

            // All Airport Nodes
            _nodesListStack.Children.Add(CreateGroupHeader("全部下载通道节点"));
            var allCard = CreateIosGroupCard();
            var allStack = new StackPanel();
            allCard.Child = allStack;
            _nodesListStack.Children.Add(allCard);

            if (downloads.Count == 0)
            {
                allStack.Children.Add(new TextBlock { Text = "暂无节点。请切到「设置」同步双订阅。", FontSize = 12.5, Foreground = new SolidColorBrush(ColTextSub), HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(16, 28, 16, 28) });
                return;
            }

            for (int i = 0; i < downloads.Count; i++)
            {
                var n = downloads[i];
                var st = NodeHistoryStore.GetTenDayStats(histDb, n.Name);
                allStack.Children.Add(CreateNodeRow(n, n.Name == defaultTw ? "★ 默认" : null, st.Label, i < downloads.Count - 1));
            }
        }

        private Grid CreateAiNodeRow(ProxyNodeInfo captured, string roleTag, string reliabilitySub, bool divider)
        {
            bool selected = string.Equals(captured.Name, _currentAiNode, StringComparison.Ordinal);
            WpfColor selAccent = _isDark ? WpfColor.FromRgb(165, 180, 252) : WpfColor.FromRgb(79, 70, 229);
            var row = new Grid
            {
                Height = 50,
                Background = selected ? new SolidColorBrush(_isDark ? WpfColor.FromArgb(48, 99, 102, 241) : WpfColor.FromRgb(238, 242, 255)) : WpfBrushes.Transparent,
                Cursor = Cursors.Hand
            };
            row.MouseLeftButtonUp += delegate { SelectAiNodeAsync(captured.Name); };
            AttachDefaultMenu(row, true, captured.Name);

            var inner = new Grid { Margin = new Thickness(14, 0, 14, 0) };
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(24) });
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(inner);

            var check = new TextBlock { Text = selected ? "✓" : "", FontSize = 14, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(selAccent), VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(check, 0);
            inner.Children.Add(check);

            var txtStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            txtStack.Children.Add(new TextBlock
            {
                Text = "[" + roleTag + "] " + captured.Name,
                FontSize = 12.5,
                FontWeight = selected ? FontWeights.SemiBold : FontWeights.Normal,
                Foreground = new SolidColorBrush(selected ? selAccent : ColTextPrimary),
                TextTrimming = TextTrimming.CharacterEllipsis
            });
            if (!string.IsNullOrEmpty(reliabilitySub))
            {
                txtStack.Children.Add(new TextBlock { Text = reliabilitySub, FontSize = 10, Foreground = new SolidColorBrush(ColTextSub) });
            }
            Grid.SetColumn(txtStack, 1);
            inner.Children.Add(txtStack);

            string delayStr = captured.Delay > 0 ? (captured.Delay + " ms") : (captured.Delay == 0 ? "超时" : "--");
            WpfColor delayCol = captured.Delay > 0 ? (captured.Delay < 250 ? ColEmerald : ColAmber) : (captured.Delay == 0 ? ColRose : ColTextSub);
            var delayBadge = new Border
            {
                Background = new SolidColorBrush(WpfColor.FromArgb(22, delayCol.R, delayCol.G, delayCol.B)),
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(7, 2, 7, 2),
                Margin = new Thickness(6, 0, 0, 0),
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock { Text = delayStr, FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(delayCol) }
            };
            Grid.SetColumn(delayBadge, 2);
            inner.Children.Add(delayBadge);

            if (divider) row.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ColDivider), VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(38, 0, 0, 0) });
            return row;
        }

        private Grid CreateNodeRow(ProxyNodeInfo captured, string tagPrefix, string reliabilitySub, bool divider)
        {
            bool selected = string.Equals(captured.Name, _currentNode, StringComparison.Ordinal);
            bool hasSub = !string.IsNullOrEmpty(reliabilitySub);
            var row = new Grid
            {
                Height = hasSub ? 52 : 46,
                Background = selected ? new SolidColorBrush(_isDark ? WpfColor.FromArgb(46, 0, 122, 255) : WpfColor.FromRgb(239, 246, 255)) : WpfBrushes.Transparent,
                Cursor = Cursors.Hand
            };
            row.MouseLeftButtonUp += delegate { SelectNodeAsync(captured.Name); };
            AttachDefaultMenu(row, false, captured.Name);

            var inner = new Grid { Margin = new Thickness(14, 0, 14, 0) };
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(24) });
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(inner);

            var check = new TextBlock { Text = selected ? "✓" : "", FontSize = 14, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColIosBlue), VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(check, 0);
            inner.Children.Add(check);

            var txtStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            string display = string.IsNullOrEmpty(tagPrefix) ? captured.Name : ("[" + tagPrefix + "] " + captured.Name);
            txtStack.Children.Add(new TextBlock
            {
                Text = display,
                FontSize = 12.6,
                FontWeight = selected ? FontWeights.SemiBold : FontWeights.Normal,
                Foreground = new SolidColorBrush(selected ? ColIosBlue : ColTextPrimary),
                TextTrimming = TextTrimming.CharacterEllipsis
            });
            if (hasSub)
            {
                bool demoted = reliabilitySub.Contains("降权");
                txtStack.Children.Add(new TextBlock
                {
                    Text = reliabilitySub,
                    FontSize = 10.2,
                    Foreground = new SolidColorBrush(demoted ? ColRose : ColTextSub),
                    Margin = new Thickness(0, 1, 0, 0),
                    TextTrimming = TextTrimming.CharacterEllipsis
                });
            }
            Grid.SetColumn(txtStack, 1);
            inner.Children.Add(txtStack);

            string delayStr = captured.Delay > 0 ? (captured.Delay + " ms") : (captured.Delay == 0 ? "超时" : "--");
            WpfColor delayCol = captured.Delay > 0 ? (captured.Delay < 150 ? ColEmerald : (captured.Delay < 350 ? ColAmber : ColRose)) : (captured.Delay == 0 ? ColRose : ColTextSub);

            var delayBadge = new Border
            {
                Background = new SolidColorBrush(WpfColor.FromArgb(22, delayCol.R, delayCol.G, delayCol.B)),
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(7, 2, 7, 2),
                Margin = new Thickness(6, 0, 0, 0),
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock { Text = delayStr, FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(delayCol) }
            };
            Grid.SetColumn(delayBadge, 2);
            inner.Children.Add(delayBadge);

            if (divider) row.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ColDivider), VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(38, 0, 0, 0) });
            return row;
        }

        private static void EnsureAutoStartRegistry(bool enable)
        {
            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true))
                {
                    if (key != null)
                    {
                        string exePath = Process.GetCurrentProcess().MainModule.FileName;
                        if (enable) key.SetValue("CareyClash", "\"" + exePath + "\" --silent");
                        else key.DeleteValue("CareyClash", false);
                    }
                }
            }
            catch { }
        }

        private void RunPowerShellScript(string scriptName, string args, string successMsg)
        {
            string scriptPath = System.IO.Path.Combine(AppPaths.ScriptsDir, scriptName);
            if (!File.Exists(scriptPath)) { ShowModalInfo("未找到脚本：" + scriptPath); return; }
            RunBackground(delegate
            {
                try
                {
                    var psi = new ProcessStartInfo
                    {
                        FileName = "powershell.exe",
                        Arguments = string.Format("-NoProfile -ExecutionPolicy Bypass -File \"{0}\" {1}", scriptPath, args),
                        UseShellExecute = true,
                        Verb = "runas"
                    };
                    var p = Process.Start(psi);
                    p.WaitForExit();
                    InvokeUi(delegate
                    {
                        if (p.ExitCode == 0) ShowModalInfo(successMsg);
                        RefreshStateAsync();
                        if (_activeTab == 2) RunClaudeAuditAsync();
                    });
                }
                catch (Exception ex) { InvokeUi(delegate { ShowModalInfo("操作已取消或失败：" + ex.Message); }); }
            });
        }

        private void OnSystemPowerModeChanged(object sender, PowerModeChangedEventArgs e)
        {
            if (e.Mode == PowerModes.Resume && _settings.AutoHealEnabled && _status.CoreRunning)
            {
                RunBackground(delegate
                {
                    Thread.Sleep(1500);
                    _client.TriggerHeal(_settings);
                    RefreshStateAsync();
                });
            }
        }

        private static void RunBackground(ThreadStart action)
        {
            ThreadPool.QueueUserWorkItem(delegate { try { action(); } catch { } });
        }

        private void InvokeUi(Action action)
        {
            if (_isExiting) return;
            try { Dispatcher.BeginInvoke(action); } catch { }
        }

        protected override void OnClosing(System.ComponentModel.CancelEventArgs e)
        {
            if (!_isExiting) { e.Cancel = true; CollapseToTray(false); return; }
            if (_glass != null) { _glass.Dispose(); _glass = null; }
            SystemEvents.PowerModeChanged -= OnSystemPowerModeChanged;
            if(featureClock!=null)featureClock.Stop();
            if (_pollTimer != null) _pollTimer.Stop();
            if (_trayIcon != null) _trayIcon.Visible = false;
            base.OnClosing(e);
        }
    }
}
