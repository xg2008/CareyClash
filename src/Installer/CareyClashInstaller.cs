using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using System.Security.AccessControl;
using System.Security.Principal;

[assembly: System.Reflection.AssemblyVersion("1.0.5.0")]
[assembly: System.Reflection.AssemblyFileVersion("1.0.5.0")]
[assembly: System.Reflection.AssemblyInformationalVersion("1.05")]

namespace CareyClash.Installer
{
    public class InstallerApp : Application
    {
        [STAThread]
        public static void Main(string[] args)
        {
            if(Array.IndexOf(args,"--silent-upgrade")>=0){Environment.ExitCode=InstallerWindow.Silent(args);return;}
            var app = new InstallerApp();
            app.Run(new InstallerWindow());
        }
    }

    public partial class InstallerWindow : Window
    {
        private const string AppVersion = "1.05";
        private const string EditionTag = "公开版";
        private ToggleButton _preserve,_addPath;

        private TextBox _txtPath;
        private ToggleButton _tglDesktopShortcut;
        private ToggleButton _tglService;
        private ToggleButton _tglAutoStart;
        private Border _progressFill;
        private Border _progressTrack;
        private TextBlock _txtStatus;
        private TextBlock _txtPercent;
        private Border _btnMain;
        private TextBlock _txtBtnMain;
        private bool _upgrading;
        private bool _installing = false;
        private bool _installed = false;
        private string _installedExePath = "";

        private static readonly Color ColBg = Color.FromRgb(242, 245, 251);
        private static readonly Color ColCard = Color.FromRgb(255, 255, 255);
        private static readonly Color ColText = Color.FromRgb(23, 27, 38);
        private static readonly Color ColSub = Color.FromRgb(118, 128, 146);
        private static readonly Color ColBlue = Color.FromRgb(0, 122, 255);
        private static readonly Color ColEmerald = Color.FromRgb(16, 185, 129);
        private static readonly Color ColDivider = Color.FromRgb(235, 238, 245);

        public InstallerWindow()
        {
            Title = "CareyClash v" + AppVersion + " 安装程序";
            Width = 468;
            MinHeight = 610;
            SizeToContent = SizeToContent.Height;
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            ResizeMode = ResizeMode.NoResize;
            FontFamily = new FontFamily("Microsoft YaHei UI, Segoe UI");

            BuildUi();
        }

        private void BuildUi()
        {
            var outer = new Grid { Margin = new Thickness(14) };
            Content = outer;

            var shell = new Border
            {
                CornerRadius = new CornerRadius(24),
                Background = new SolidColorBrush(ColBg),
                BorderBrush = new SolidColorBrush(Color.FromArgb(40, 15, 23, 42)),
                BorderThickness = new Thickness(1),
                Effect = new DropShadowEffect { Color = Color.FromRgb(15, 23, 42), BlurRadius = 28, ShadowDepth = 6, Opacity = 0.22 }
            };
            outer.Children.Add(shell);

            var root = new Grid();
            shell.Child = root;

            // Apple-style subtle radial aura at top
            root.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(24, 24, 0, 0),
                IsHitTestVisible = false,
                Background = new RadialGradientBrush
                {
                    Center = new Point(0.5, 0.12),
                    GradientOrigin = new Point(0.5, 0.12),
                    RadiusX = 0.9,
                    RadiusY = 0.55,
                    GradientStops = new GradientStopCollection
                    {
                        new GradientStop(Color.FromArgb(52, 99, 102, 241), 0.0),
                        new GradientStop(Color.FromArgb(26, 56, 189, 248), 0.45),
                        new GradientStop(Color.FromArgb(0, 242, 245, 251), 1.0)
                    }
                }
            });

            var mainStack = new StackPanel { Margin = new Thickness(24, 16, 24, 22) };
            root.Children.Add(mainStack);

            // Draggable top bar: version pill on left, Windows-style minimize & close buttons on right
            var topBar = new Grid { Height = 30, Background = Brushes.Transparent };
            topBar.MouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e)
            {
                if (e.ButtonState == MouseButtonState.Pressed) DragMove();
            };
            var verPill = new Border
            {
                Background = new SolidColorBrush(Color.FromArgb(24, 0, 122, 255)),
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(10, 3, 10, 3),
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock { Text = "v" + AppVersion + " · " + EditionTag, FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColBlue) }
            };
            topBar.Children.Add(verPill);

            var winBtns = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
            var btnMin = new Border
            {
                Width = 28,
                Height = 28,
                CornerRadius = new CornerRadius(14),
                Background = new SolidColorBrush(Color.FromArgb(14, 15, 23, 42)),
                Margin = new Thickness(0, 0, 6, 0),
                Cursor = Cursors.Hand,
                ToolTip = "最小化",
                Child = new TextBlock { Text = "—", FontSize = 10.5, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ColSub), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }
            };
            btnMin.PreviewMouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; WindowState = WindowState.Minimized; };
            var btnClose = new Border
            {
                Width = 28,
                Height = 28,
                CornerRadius = new CornerRadius(14),
                Background = new SolidColorBrush(Color.FromArgb(14, 15, 23, 42)),
                Cursor = Cursors.Hand,
                ToolTip = "关闭",
                Child = new TextBlock { Text = "✕", FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColSub), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }
            };
            btnClose.PreviewMouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; if (!_installing) Close(); };
            winBtns.Children.Add(btnMin);
            winBtns.Children.Add(btnClose);
            topBar.Children.Add(winBtns);
            mainStack.Children.Add(topBar);

            // Hero Icon + Title (loads exact 256x256 careyclash.ico from embedded payload for 1:1 visual match)
            ImageSource embeddedIcon = LoadEmbeddedAppIcon();
            if (embeddedIcon != null)
            {
                var heroImg = new Image
                {
                    Source = embeddedIcon,
                    Width = 76,
                    Height = 76,
                    HorizontalAlignment = HorizontalAlignment.Center,
                    Margin = new Thickness(0, 8, 0, 10),
                    Effect = new DropShadowEffect { Color = Color.FromRgb(79, 70, 229), BlurRadius = 22, ShadowDepth = 4, Opacity = 0.22 }
                };
                RenderOptions.SetBitmapScalingMode(heroImg, BitmapScalingMode.HighQuality);
                mainStack.Children.Add(heroImg);
            }
            else
            {
                var iconSquircle = new Border
                {
                    Width = 70,
                    Height = 70,
                    CornerRadius = new CornerRadius(18),
                    HorizontalAlignment = HorizontalAlignment.Center,
                    Margin = new Thickness(0, 10, 0, 12),
                    Background = new LinearGradientBrush
                    {
                        StartPoint = new Point(0, 0),
                        EndPoint = new Point(1, 1),
                        GradientStops = new GradientStopCollection
                        {
                            new GradientStop(Color.FromRgb(255, 59, 48), 0.0),
                            new GradientStop(Color.FromRgb(255, 149, 0), 0.166),
                            new GradientStop(Color.FromRgb(255, 204, 0), 0.333),
                            new GradientStop(Color.FromRgb(52, 199, 89), 0.5),
                            new GradientStop(Color.FromRgb(0, 199, 190), 0.666),
                            new GradientStop(Color.FromRgb(0, 122, 255), 0.833),
                            new GradientStop(Color.FromRgb(175, 82, 222), 1.0)
                        }
                    },
                    BorderBrush = new SolidColorBrush(Color.FromArgb(145, 255, 255, 255)),
                    BorderThickness = new Thickness(1.5),
                    Effect = new DropShadowEffect { Color = Color.FromRgb(79, 70, 229), BlurRadius = 22, ShadowDepth = 4, Opacity = 0.24 },
                    Child = new TextBlock
                    {
                        Text = "C",
                        FontFamily = new FontFamily("华文行楷, STXingkai, Brush Script MT, 方正舒体, 楷体, Georgia"),
                        FontSize = 44,
                        FontWeight = FontWeights.Bold,
                        HorizontalAlignment = HorizontalAlignment.Center,
                        VerticalAlignment = VerticalAlignment.Center,
                        Foreground = Brushes.White,
                        Effect = new DropShadowEffect { Color = Color.FromRgb(15, 23, 42), BlurRadius = 6, ShadowDepth = 1.5, Opacity = 0.28 }
                    }
                };
                mainStack.Children.Add(iconSquircle);
            }

            mainStack.Children.Add(new TextBlock
            {
                Text = "CareyClash",
                FontSize = 24,
                FontWeight = FontWeights.Bold,
                Foreground = new SolidColorBrush(ColText),
                HorizontalAlignment = HorizontalAlignment.Center
            });
            mainStack.Children.Add(new TextBlock
            {
                Text = "AI + 下载双代理通道 · Windows 桌面端安装向导",
                FontSize = 12,
                Foreground = new SolidColorBrush(ColSub),
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(0, 4, 0, 18)
            });

            // Install Path Card
            var pathCard = CreateCard();
            pathCard.Padding = new Thickness(14, 12, 14, 12);
            pathCard.Margin = new Thickness(0, 0, 0, 12);
            var pathStack = new StackPanel();
            pathCard.Child = pathStack;
            pathStack.Children.Add(new TextBlock { Text = "安装位置", FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColSub), Margin = new Thickness(0, 0, 0, 6) });

            var pathRow = new Grid();
            pathRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            pathRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
            pathRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            pathStack.Children.Add(pathRow);

            string defaultDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "CareyClash");
            _txtPath = new TextBox
            {
                Text = Registered() ?? defaultDir,
                Height = 32,
                FontSize = 12,
                Padding = new Thickness(8, 5, 8, 5),
                Background = new SolidColorBrush(ColBg),
                Foreground = new SolidColorBrush(ColText),
                BorderBrush = new SolidColorBrush(ColDivider),
                BorderThickness = new Thickness(1)
            };
            Grid.SetColumn(_txtPath, 0);
            pathRow.Children.Add(_txtPath);

            var btnBrowse = new Border
            {
                Background = new SolidColorBrush(ColBg),
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(12, 6, 12, 6),
                Cursor = Cursors.Hand,
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock { Text = "更改", FontSize = 12, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColBlue) }
            };
            btnBrowse.MouseLeftButtonUp += delegate
            {
                if (_installing) return;
                using (var fbd = new System.Windows.Forms.FolderBrowserDialog())
                {
                    fbd.Description = "选择 CareyClash 安装目录";
                    fbd.SelectedPath = _txtPath.Text;
                    if (fbd.ShowDialog() == System.Windows.Forms.DialogResult.OK)
                    {
                        string sel = fbd.SelectedPath;
                        if (!sel.EndsWith("CareyClash", StringComparison.OrdinalIgnoreCase))
                            sel = Path.Combine(sel, "CareyClash");
                        _txtPath.Text = sel;
                    }
                }
            };
            Grid.SetColumn(btnBrowse, 2);
            pathRow.Children.Add(btnBrowse);
            mainStack.Children.Add(pathCard);

            // Options Card
            var optCard = CreateCard();
            optCard.Margin = new Thickness(0, 0, 0, 16);
            var optStack = new StackPanel();
            optCard.Child = optStack;

            Style tglStyle = CreateIosToggleStyle();
            _tglDesktopShortcut = new ToggleButton { Style = tglStyle, IsChecked = true, VerticalAlignment = VerticalAlignment.Center };
            _tglService = new ToggleButton { Style = tglStyle, IsChecked = true, VerticalAlignment = VerticalAlignment.Center };
            _tglAutoStart = new ToggleButton { Style = tglStyle, IsChecked = true, VerticalAlignment = VerticalAlignment.Center };

            optStack.Children.Add(CreateOptionRow("创建桌面快捷方式", _tglDesktopShortcut, true));
            optStack.Children.Add(CreateOptionRow("安装 Windows 后台守护服务（开机优先防断流）", _tglService, true));
            optStack.Children.Add(CreateOptionRow("开机静默自启到系统托盘", _tglAutoStart, true));
            _preserve=new ToggleButton { Style=tglStyle, IsChecked=true };
            _addPath=new ToggleButton { Style=tglStyle, IsChecked=false };
            optStack.Children.Add(CreateOptionRow("无感热升级（保持外网与远程连接不断线）", _preserve,true));
            optStack.Children.Add(CreateOptionRow("将 careyclash-cli 添加到用户 PATH",_addPath,false));
            mainStack.Children.Add(optCard);

            // Progress Area
            var progHdr = new Grid { Margin = new Thickness(2, 0, 2, 6) };
            _txtStatus = new TextBlock { Text = "准备就绪，点击下方按钮一键安装", FontSize = 11.5, Foreground = new SolidColorBrush(ColSub), VerticalAlignment = VerticalAlignment.Center };
            _txtPercent = new TextBlock { Text = "0%", FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ColBlue), HorizontalAlignment = HorizontalAlignment.Right };
            progHdr.Children.Add(_txtStatus);
            progHdr.Children.Add(_txtPercent);
            mainStack.Children.Add(progHdr);

            _progressTrack = new Border
            {
                Height = 7,
                CornerRadius = new CornerRadius(3.5),
                Background = new SolidColorBrush(Color.FromRgb(226, 232, 240)),
                Margin = new Thickness(0, 0, 0, 18)
            };
            _progressFill = new Border
            {
                Width = 0,
                HorizontalAlignment = HorizontalAlignment.Left,
                CornerRadius = new CornerRadius(3.5),
                Background = new LinearGradientBrush(ColBlue, ColEmerald, 0)
            };
            _progressTrack.Child = _progressFill;
            mainStack.Children.Add(_progressTrack);

            // Primary Action Button
            _txtBtnMain = new TextBlock { Text = "一键安装 CareyClash", FontSize = 14, FontWeight = FontWeights.Bold, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center };
            _btnMain = new Border
            {
                Background = new SolidColorBrush(ColBlue),
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(0, 12, 0, 12),
                Cursor = Cursors.Hand,
                Effect = new DropShadowEffect { Color = ColBlue, BlurRadius = 16, ShadowDepth = 3, Opacity = 0.28 },
                Child = _txtBtnMain
            };
            _btnMain.MouseLeftButtonUp += delegate { OnPrimaryButtonClicked(); };
            mainStack.Children.Add(_btnMain);
        }

        private void OnPrimaryButtonClicked()
        {
            if (_installing) return;
            if (_installed)
            {
                try
                {
                    if (File.Exists(_installedExePath))
                    {
                        Process.Start(new ProcessStartInfo
                        {
                            FileName = _installedExePath,
                            Arguments = _upgrading ? "--upgraded" : "",
                            WorkingDirectory = Path.GetDirectoryName(_installedExePath),
                            UseShellExecute = true
                        });
                    }
                }
                catch { }
                Close();
                return;
            }

            string targetDir = (_txtPath.Text ?? "").Trim();
            if (string.IsNullOrEmpty(targetDir))
            {
                MessageBox.Show("请选择有效的安装目录。", "CareyClash 安装程序", MessageBoxButton.OK, MessageBoxImage.Warning);
                return;
            }

            _upgrading=Registered()!=null;
            bool makeShortcut = _tglDesktopShortcut.IsChecked == true;
            bool installSvc = _tglService.IsChecked == true;
            bool preserve=_preserve.IsChecked==true,addPath=_addPath.IsChecked==true;
            bool autoStart = _tglAutoStart.IsChecked == true;

            _installing = true;
            _txtBtnMain.Text = "正在安装...";
            _btnMain.Opacity = 0.75;

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    SetProgress(10,"正在校验程序并准备升级...");
                    Install(targetDir,preserve,installSvc,addPath);

                    string exePath = Path.Combine(targetDir, "CareyClash.exe");
                    string icoPath = Path.Combine(targetDir, "assets", "careyclash.ico");

                    SetProgress(62, "正在配置快捷方式与系统集成...");
                    if (makeShortcut)
                    {
                        CreateShortcut(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "CareyClash.lnk"), exePath, targetDir, icoPath);
                    }
                    string startMenuDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms), "CareyClash");
                    Directory.CreateDirectory(startMenuDir);
                    CreateShortcut(Path.Combine(startMenuDir, "CareyClash.lnk"), exePath, targetDir, icoPath);

                    if (autoStart)
                    {
                        try
                        {
                            using (var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true))
                            {
                                if (key != null) key.SetValue("CareyClash", "\"" + exePath + "\" --silent");
                            }
                        }
                        catch { }
                    }

                    RegisterUninstallEntry(targetDir, exePath, icoPath);

                    _installedExePath = exePath;
                    _installed = true;
                    _installing = false;
                    SetProgress(100, "安装完成！CareyClash v" + AppVersion + " 已准备就绪");

                    Dispatcher.Invoke(new Action(delegate
                    {
                        _btnMain.Background = new SolidColorBrush(ColEmerald);
                        _btnMain.Opacity = 1.0;
                        _txtBtnMain.Text = "立即启动 CareyClash";
                        if(_upgrading)OnPrimaryButtonClicked();
                    }));
                }
                catch (Exception ex)
                {
                    _installing = false;
                    Dispatcher.Invoke(new Action(delegate
                    {
                        _btnMain.Opacity = 1.0;
                        _txtBtnMain.Text = "重试安装";
                        _txtStatus.Text = "安装出错：" + ex.Message;
                        MessageBox.Show("安装过程中出现错误：\n" + ex.Message, "CareyClash 安装程序", MessageBoxButton.OK, MessageBoxImage.Error);
                    }));
                }
            });
        }

        private void SetProgress(int pct, string msg)
        {
            Dispatcher.Invoke(new Action(delegate
            {
                _txtStatus.Text = msg;
                _txtPercent.Text = pct + "%";
                double maxW = _progressTrack.ActualWidth > 10 ? _progressTrack.ActualWidth : 392;
                _progressFill.Width = maxW * (pct / 100.0);
            }));
        }

        private static void GrantDataDirUserWriteAccess(string dataDir)
        {
            // v1.04 explicitly granted Users modify on all descendants. Remove those grants
            // before issuing the per-install CLI credential or writing any snapshots.
            var acl=new DirectorySecurity();
            acl.SetAccessRuleProtection(true,false);
            foreach(var sid in new[]{new SecurityIdentifier("S-1-5-18"),new SecurityIdentifier("S-1-5-32-544"),WindowsIdentity.GetCurrent().User})
                acl.AddAccessRule(new FileSystemAccessRule(sid,sid.Equals(WindowsIdentity.GetCurrent().User)?FileSystemRights.Modify:FileSystemRights.FullControl,
                    InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
            Directory.SetAccessControl(dataDir,acl);
            var psi=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"icacls.exe"),
                "\""+dataDir+"\" /remove:g *S-1-5-32-545 /T /C /Q"){UseShellExecute=false,CreateNoWindow=true};
            using(var p=Process.Start(psi))if(!p.WaitForExit(15000)||p.ExitCode!=0)throw new IOException("无法保护本地数据目录。");
        }

        private static ImageSource LoadEmbeddedAppIcon()
        {
            try
            {
                using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("CareyClashPayload.zip"))
                {
                    if (s == null) return null;
                    using (var archive = new ZipArchive(s, ZipArchiveMode.Read))
                    {
                        foreach (var entry in archive.Entries)
                        {
                            string norm = entry.FullName.Replace('\\', '/').TrimStart('/');
                            if (string.Equals(norm, "assets/careyclash.ico", StringComparison.OrdinalIgnoreCase))
                            {
                                using (var es = entry.Open())
                                using (var ms = new MemoryStream())
                                {
                                    es.CopyTo(ms);
                                    ms.Position = 0;
                                    var dec = new IconBitmapDecoder(ms, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
                                    BitmapFrame best = null;
                                    foreach (var fr in dec.Frames)
                                    {
                                        if (best == null || fr.PixelWidth > best.PixelWidth) best = fr;
                                    }
                                    if (best != null) { best.Freeze(); return best; }
                                }
                            }
                        }
                    }
                }
            }
            catch { }
            return null;
        }

        private static void ExtractPayloadZip(string targetDir)
        {
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("CareyClashPayload.zip"))
            {
                if (s == null) throw new Exception("安装包缺少内嵌程序资源 CareyClashPayload.zip");
                using (var archive = new ZipArchive(s, ZipArchiveMode.Read))
                {
                    foreach (var entry in archive.Entries)
                    {
                        if (string.IsNullOrEmpty(entry.Name)) continue;
                        string destPath = Path.Combine(targetDir, entry.FullName.Replace('/', '\\'));
                        if(!Path.GetFullPath(destPath).StartsWith(Path.GetFullPath(targetDir)+"\\",StringComparison.OrdinalIgnoreCase))throw new IOException("Invalid payload path");
                        if (string.Equals(Path.GetFullPath(destPath), Path.GetFullPath(Path.Combine(targetDir, "data", "settings.json")), StringComparison.OrdinalIgnoreCase))
                            continue;
                        string dir = Path.GetDirectoryName(destPath);
                        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                        entry.ExtractToFile(destPath, true);
                    }
                }
            }
        }

        private static void RunPowerShellQuiet(string args)
        {
            var psi=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe"),args)
                {UseShellExecute=false,CreateNoWindow=true};
            using(var p=Process.Start(psi))p.WaitForExit(15000);
        }

        private static void CreateShortcut(string lnkPath, string targetExe, string workDir, string iconPath)
        {
            string iconLine = File.Exists(iconPath) ? ("$s.IconLocation='" + iconPath.Replace("'", "''") + "';") : "";
            string cmd = "$ws=New-Object -ComObject WScript.Shell;$s=$ws.CreateShortcut('" + lnkPath.Replace("'", "''") + "');" +
                         "$s.TargetPath='" + targetExe.Replace("'", "''") + "';" +
                         "$s.WorkingDirectory='" + workDir.Replace("'", "''") + "';" +
                         iconLine + "$s.Save()";
            RunPowerShellQuiet("-NoProfile -Command \"" + cmd + "\"");
        }

        private static void RegisterUninstallEntry(string installDir, string exePath, string icoPath)
        {
            try
            {
                using (var key = Registry.LocalMachine.CreateSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\CareyClash"))
                {
                    if (key != null)
                    {
                        key.SetValue("DisplayName", "CareyClash v" + AppVersion + " (" + EditionTag + ")");
                        key.SetValue("DisplayVersion", AppVersion);
                        key.SetValue("Publisher", "CareyClash");
                        key.SetValue("InstallLocation", installDir);
                        key.SetValue("DisplayIcon", File.Exists(icoPath) ? icoPath : exePath);
                        key.SetValue("UninstallString", "powershell -NoProfile -ExecutionPolicy Bypass -Command \"Stop-Service CareyClashService -Force -EA SilentlyContinue; sc.exe delete CareyClashService; Remove-Item '" + installDir.Replace("'", "''") + "' -Recurse -Force\"");
                    }
                }
            }
            catch { }
        }

        private static Border CreateCard()
        {
            return new Border
            {
                Background = new SolidColorBrush(ColCard),
                CornerRadius = new CornerRadius(16),
                Effect = new DropShadowEffect { Color = Color.FromRgb(15, 23, 42), BlurRadius = 16, ShadowDepth = 2, Opacity = 0.06 }
            };
        }

        private static Border CreateTrafficDot(Color col, Action onClick)
        {
            var b = new Border
            {
                Width = 12, Height = 12, CornerRadius = new CornerRadius(6),
                Background = new SolidColorBrush(col),
                Margin = new Thickness(0, 0, 7, 0),
                Cursor = onClick != null ? Cursors.Hand : Cursors.Arrow
            };
            if (onClick != null)
            {
                b.PreviewMouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; onClick(); };
            }
            return b;
        }

        private static Grid CreateOptionRow(string title, ToggleButton tgl, bool divider)
        {
            var g = new Grid { Height = 44 };
            var inner = new Grid { Margin = new Thickness(14, 0, 14, 0) };
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            inner.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            g.Children.Add(inner);

            var lbl = new TextBlock { Text = title, FontSize = 12.2, Foreground = new SolidColorBrush(ColText), VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(lbl, 0);
            Grid.SetColumn(tgl, 1);
            inner.Children.Add(lbl);
            inner.Children.Add(tgl);

            if (divider) g.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ColDivider), VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(14, 0, 0, 0) });
            return g;
        }

        private static Style CreateIosToggleStyle()
        {
            string xaml =
                "<Style xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' " +
                "xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' TargetType='ToggleButton'>" +
                "<Setter Property='Width' Value='42'/><Setter Property='Height' Value='24'/><Setter Property='Cursor' Value='Hand'/>" +
                "<Setter Property='Template'><Setter.Value><ControlTemplate TargetType='ToggleButton'>" +
                "<Border x:Name='Track' CornerRadius='12' Background='#E2E8F0'>" +
                "<Ellipse x:Name='Thumb' Width='20' Height='20' Fill='White' HorizontalAlignment='Left' Margin='2,0,0,0'>" +
                "<Ellipse.Effect><DropShadowEffect BlurRadius='4' ShadowDepth='1' Opacity='0.18'/></Ellipse.Effect></Ellipse></Border>" +
                "<ControlTemplate.Triggers><Trigger Property='IsChecked' Value='True'>" +
                "<Setter TargetName='Track' Property='Background' Value='#34C759'/>" +
                "<Setter TargetName='Thumb' Property='HorizontalAlignment' Value='Right'/>" +
                "<Setter TargetName='Thumb' Property='Margin' Value='0,0,2,0'/></Trigger></ControlTemplate.Triggers>" +
                "</ControlTemplate></Setter.Value></Setter></Style>";
            return (Style)XamlReader.Parse(xaml);
        }
    }
}
