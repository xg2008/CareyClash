using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using CareyClash.Shared;
using WpfBrush = System.Windows.Media.Brush;
using WpfColor = System.Windows.Media.Color;
using WpfBrushes = System.Windows.Media.Brushes;

namespace CareyClash.App
{
    internal static class ModalTheme
    {
        public static WpfColor Bg(bool dark) { if (MainWindow.Material != null) return MainWindow.Material.Surface; return dark ? WpfColor.FromRgb(24, 24, 28) : WpfColor.FromRgb(242, 245, 251); }
        public static WpfColor Card(bool dark) { if (MainWindow.Material != null) return MainWindow.Material.Card; return dark ? WpfColor.FromRgb(36, 36, 42) : WpfColor.FromRgb(255, 255, 255); }
        public static WpfColor TextPrimary(bool dark) { if (MainWindow.Material != null) return MainWindow.Material.Primary; return dark ? WpfColor.FromRgb(243, 244, 246) : WpfColor.FromRgb(17, 24, 39); }
        public static WpfColor TextSub(bool dark) { if (MainWindow.Material != null) return MainWindow.Material.Secondary; return dark ? WpfColor.FromRgb(156, 163, 175) : WpfColor.FromRgb(107, 114, 128); }
        public static WpfColor Divider(bool dark) { if (MainWindow.Material != null) return MainWindow.Material.Divider; return dark ? WpfColor.FromRgb(55, 55, 64) : WpfColor.FromRgb(229, 231, 235); }
        public static readonly WpfColor Blue = WpfColor.FromRgb(0, 122, 255);
        public static readonly WpfColor Indigo = WpfColor.FromRgb(99, 102, 241);
        public static readonly WpfColor Emerald = WpfColor.FromRgb(16, 185, 129);
        public static readonly WpfColor Rose = WpfColor.FromRgb(244, 63, 94);

        public static Window AnchorWindow = null;
        public static bool SuspendAutoClose = false;
        public static Action OnExternalClickMinimize = null;

        public static void ShowAppleAlert(string title, string message, bool dark, bool isError)
        {
            ShowAppleDialogInternal(title, message, dark, isError, false, "确定", null);
        }

        public static bool ShowAppleConfirm(string title, string message, bool dark, string okText, string cancelText)
        {
            return ShowAppleDialogInternal(title, message, dark, false, true, okText, cancelText);
        }

        private static bool ShowAppleDialogInternal(string title, string message, bool dark, bool isError, bool isConfirm, string okText, string cancelText)
        {
            bool result = false;
            double h = (message != null && message.Length > 68) ? 236 : 206;
            StackPanel body;
            var dlg = CreateSheetWindow(string.IsNullOrEmpty(title) ? "CareyClash" : title, 366, h, dark, out body);
            if (AnchorWindow == null) dlg.WindowStartupLocation = WindowStartupLocation.CenterScreen;

            var card = new Border
            {
                Background = new SolidColorBrush(Card(dark)),
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(14, 12, 14, 12),
                Margin = new Thickness(0, 2, 0, 12)
            };
            var row = new Grid();
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

            WpfColor badgeAccent = isError ? Rose : Blue;
            var iconPill = new Border
            {
                Width = 30,
                Height = 30,
                CornerRadius = new CornerRadius(15),
                Background = new SolidColorBrush(WpfColor.FromArgb(dark ? (byte)50 : (byte)24, badgeAccent.R, badgeAccent.G, badgeAccent.B)),
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(0, 1, 10, 0),
                Child = new TextBlock
                {
                    Text = isError ? "!" : (isConfirm ? "?" : "i"),
                    FontSize = 14,
                    FontWeight = FontWeights.Bold,
                    Foreground = new SolidColorBrush(badgeAccent),
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center
                }
            };
            var msgBlock = new TextBlock
            {
                Text = message ?? "",
                FontSize = 12.6,
                Foreground = new SolidColorBrush(TextPrimary(dark)),
                TextWrapping = TextWrapping.Wrap,
                LineHeight = 20,
                VerticalAlignment = VerticalAlignment.Center
            };
            Grid.SetColumn(iconPill, 0);
            Grid.SetColumn(msgBlock, 1);
            row.Children.Add(iconPill);
            row.Children.Add(msgBlock);
            card.Child = row;
            body.Children.Add(card);

            var footer = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
            if (isConfirm)
            {
                var btnCancel = new Border
                {
                    Background = new SolidColorBrush(Divider(dark)),
                    CornerRadius = new CornerRadius(10),
                    Padding = new Thickness(16, 7, 16, 7),
                    Cursor = Cursors.Hand,
                    Margin = new Thickness(0, 0, 8, 0),
                    Child = new TextBlock { Text = string.IsNullOrEmpty(cancelText) ? "取消" : cancelText, FontSize = 12.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(TextPrimary(dark)) }
                };
                btnCancel.MouseLeftButtonUp += delegate { result = false; dlg.Close(); };
                footer.Children.Add(btnCancel);
            }
            var btnOk = new Border
            {
                Background = new SolidColorBrush(isError ? Rose : Blue),
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(20, 7, 20, 7),
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = string.IsNullOrEmpty(okText) ? "确定" : okText, FontSize = 12.5, FontWeight = FontWeights.Bold, Foreground = WpfBrushes.White }
            };
            btnOk.MouseLeftButtonUp += delegate { result = true; dlg.Close(); };
            footer.Children.Add(btnOk);
            body.Children.Add(footer);

            dlg.ShowDialog();
            return result;
        }

        public static Window CreateSheetWindow(string title, double w, double h, bool dark, out StackPanel bodyOut)
        {
            var wa = SystemParameters.WorkArea;
            double leftPos = wa.Right - w - 20;
            double topPos = wa.Bottom - h - 20;
            if (AnchorWindow != null)
            {
                double tryLeft = AnchorWindow.Left - w + 8;
                if (tryLeft >= wa.Left + 4) leftPos = tryLeft;
                else leftPos = Math.Min(wa.Right - w - 4, AnchorWindow.Left + AnchorWindow.Width - 8);
                topPos = AnchorWindow.Top + AnchorWindow.Height - h;
                if (topPos < wa.Top + 4) topPos = wa.Top + 4;
                if (topPos + h > wa.Bottom - 4) topPos = Math.Max(wa.Top + 4, wa.Bottom - h - 4);
            }

            var win = new Window
            {
                Title = title,
                Width = w,
                Height = h,
                Left = leftPos,
                Top = topPos,
                WindowStyle = WindowStyle.None,
                AllowsTransparency = true,
                Background = WpfBrushes.Transparent,
                WindowStartupLocation = WindowStartupLocation.Manual,
                Topmost = true,
                ShowInTaskbar = false,
                ResizeMode = ResizeMode.NoResize,
                FontFamily = new FontFamily("Segoe UI, Microsoft YaHei UI")
            };

            bool closingBySelf = false;
            win.Closed += delegate { closingBySelf = true; };
            win.Deactivated += delegate
            {
                if (closingBySelf || SuspendAutoClose) return;
                var t = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(90) };
                t.Tick += delegate
                {
                    t.Stop();
                    if (closingBySelf || SuspendAutoClose || win.IsActive) return;
                    bool backToMain = (AnchorWindow != null && AnchorWindow.IsActive);
                    try { win.Close(); } catch { }
                    if (!backToMain && OnExternalClickMinimize != null)
                    {
                        try { OnExternalClickMinimize(); } catch { }
                    }
                };
                t.Start();
            };

            var shell = new Border
            {
                CornerRadius = new CornerRadius(22),
                Margin = new Thickness(12),
                Background = new SolidColorBrush(Bg(dark)),
                BorderBrush = new SolidColorBrush(dark ? WpfColor.FromArgb(90, 255, 255, 255) : WpfColor.FromArgb(200, 255, 255, 255)),
                BorderThickness = new Thickness(1),
                Effect = new DropShadowEffect { Color = Colors.Black, BlurRadius = 26, ShadowDepth = 6, Opacity = dark ? 0.45 : 0.18 }
            };
            win.Content = shell;

            var root = new Grid();
            root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(48) });
            root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            shell.Child = root;

            var top = new Grid { Background = WpfBrushes.Transparent, Margin = new Thickness(16, 0, 12, 0) };
            top.MouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) { if (e.LeftButton == MouseButtonState.Pressed) win.DragMove(); };
            Grid.SetRow(top, 0);
            root.Children.Add(top);

            top.Children.Add(new TextBlock
            {
                Text = title,
                FontSize = 16,
                FontWeight = FontWeights.Bold,
                Foreground = new SolidColorBrush(TextPrimary(dark)),
                VerticalAlignment = VerticalAlignment.Center
            });

            var btnClose = new Border
            {
                Width = 28, Height = 28, CornerRadius = new CornerRadius(14),
                Background = new SolidColorBrush(dark ? WpfColor.FromArgb(40, 255, 255, 255) : WpfColor.FromArgb(18, 0, 0, 0)),
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center,
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "✕", FontSize = 12, Foreground = new SolidColorBrush(TextSub(dark)), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }
            };
            btnClose.PreviewMouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; win.Close(); };
            top.Children.Add(btnClose);

            var sv = new ScrollViewer
            {
                VerticalScrollBarVisibility = ScrollBarVisibility.Hidden,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                Margin = new Thickness(16, 0, 16, 16)
            };
            Grid.SetRow(sv, 1);
            root.Children.Add(sv);

            bodyOut = new StackPanel();
            sv.Content = bodyOut;
            return win;
        }
    }

    // 1. Traffic Stats Window (Boot-to-now total, AI%, Download%, per-tab source breakdown in TB/GB/MB)
    public static class StatsDialog
    {
        public static void Show(bool dark)
        {
            StackPanel body;
            var win = ModalTheme.CreateSheetWindow("流量统计（开机至今）", 410, 560, dark, out body);
            var db = TrafficStore.Load();

            long totalProxy = db.TotalProxyBytes;
            double aiPct = totalProxy > 0 ? (db.AiProxyBytes * 100.0 / totalProxy) : 0.0;
            double dlPct = totalProxy > 0 ? (db.DownloadProxyBytes * 100.0 / totalProxy) : 0.0;

            var summaryCard = new Border
            {
                CornerRadius = new CornerRadius(16),
                Background = new SolidColorBrush(ModalTheme.Card(dark)),
                Padding = new Thickness(16, 14, 16, 14),
                Margin = new Thickness(0, 0, 0, 12)
            };
            var sStack = new StackPanel();
            summaryCard.Child = sStack;

            sStack.Children.Add(new TextBlock { Text = "自开机至今代理总流量", FontSize = 11.5, Foreground = new SolidColorBrush(ModalTheme.TextSub(dark)) });
            sStack.Children.Add(new TextBlock
            {
                Text = TrafficStore.FormatBytes(totalProxy),
                FontSize = 26,
                FontWeight = FontWeights.Bold,
                Foreground = new SolidColorBrush(ModalTheme.TextPrimary(dark)),
                Margin = new Thickness(0, 2, 0, 10)
            });

            // Split percentage bar
            var barGrid = new Grid { Height = 10, Margin = new Thickness(0, 0, 0, 10) };
            barGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(aiPct, 2), GridUnitType.Star) });
            barGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(dlPct, 2), GridUnitType.Star) });
            var aiBar = new Border { Background = new SolidColorBrush(ModalTheme.Indigo), CornerRadius = new CornerRadius(5, 0, 0, 5) };
            var dlBar = new Border { Background = new SolidColorBrush(ModalTheme.Emerald), CornerRadius = new CornerRadius(0, 5, 5, 0) };
            Grid.SetColumn(aiBar, 0); Grid.SetColumn(dlBar, 1);
            barGrid.Children.Add(aiBar); barGrid.Children.Add(dlBar);
            sStack.Children.Add(barGrid);

            var pctRow = new Grid();
            pctRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            pctRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var tAi = new TextBlock
            {
                Text = string.Format("● AI 代理：{0} ({1:F1}%)", TrafficStore.FormatBytes(db.AiProxyBytes), aiPct),
                FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ModalTheme.Indigo)
            };
            var tDl = new TextBlock
            {
                Text = string.Format("● 下载代理：{0} ({1:F1}%)", TrafficStore.FormatBytes(db.DownloadProxyBytes), dlPct),
                FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ModalTheme.Emerald),
                HorizontalAlignment = HorizontalAlignment.Right
            };
            Grid.SetColumn(tAi, 0); Grid.SetColumn(tDl, 1);
            pctRow.Children.Add(tAi); pctRow.Children.Add(tDl);
            sStack.Children.Add(pctRow);

            sStack.Children.Add(new TextBlock
            {
                Text = "本地直连流量（不占代理）：" + TrafficStore.FormatBytes(db.DirectBytes),
                FontSize = 11, Foreground = new SolidColorBrush(ModalTheme.TextSub(dark)), Margin = new Thickness(0, 6, 0, 0)
            });
            body.Children.Add(summaryCard);

            // Segmented tabs: 全部 | AI通道 | 下载通道 | 直连
            string[] tabKeys = new[] { "all", "ai", "download", "direct" };
            string[] tabTitles = new[] { "全部", "AI通道", "下载通道", "直连" };
            var tabBorders = new Border[4];
            var tabTexts = new TextBlock[4];
            var listStack = new StackPanel();

            var segTrack = new Border
            {
                Background = new SolidColorBrush(dark ? WpfColor.FromRgb(45, 45, 52) : WpfColor.FromRgb(226, 232, 240)),
                CornerRadius = new CornerRadius(12), Padding = new Thickness(3), Margin = new Thickness(0, 0, 0, 10)
            };
            var segGrid = new Grid();
            for (int i = 0; i < 4; i++) segGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            segTrack.Child = segGrid;
            body.Children.Add(segTrack);

            var listCard = new Border { CornerRadius = new CornerRadius(16), Background = new SolidColorBrush(ModalTheme.Card(dark)), Child = listStack };
            body.Children.Add(listCard);

            Action<int> renderTab = delegate(int idx)
            {
                for (int i = 0; i < 4; i++)
                {
                    bool act = (i == idx);
                    tabBorders[i].Background = act ? new SolidColorBrush(ModalTheme.Card(dark)) : WpfBrushes.Transparent;
                    tabTexts[i].Foreground = new SolidColorBrush(act ? ModalTheme.Blue : ModalTheme.TextSub(dark));
                    tabTexts[i].FontWeight = act ? FontWeights.Bold : FontWeights.SemiBold;
                }
                listStack.Children.Clear();
                string filter = tabKeys[idx];
                var items = new List<TrafficSourceStat>();
                foreach (var kv in db.Sources)
                {
                    if (filter == "all" || string.Equals(kv.Value.Channel, filter, StringComparison.OrdinalIgnoreCase)) items.Add(kv.Value);
                }
                items.Sort(delegate(TrafficSourceStat a, TrafficSourceStat b) { return b.Bytes.CompareTo(a.Bytes); });

                if (items.Count == 0)
                {
                    listStack.Children.Add(new TextBlock
                    {
                        Text = "该分类暂无流量记录（连接后自动累计）",
                        FontSize = 12, Foreground = new SolidColorBrush(ModalTheme.TextSub(dark)),
                        HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(16, 28, 16, 28)
                    });
                    return;
                }

                int maxShow = Math.Min(items.Count, 40);
                for (int i = 0; i < maxShow; i++)
                {
                    var it = items[i];
                    var row = new Grid { Height = 42, Margin = new Thickness(14, 0, 14, 0) };
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                    string tag = it.Channel == "ai" ? "[AI] " : (it.Channel == "direct" ? "[直连] " : "[下载] ");
                    var left = new TextBlock
                    {
                        Text = tag + it.Source, FontSize = 12, Foreground = new SolidColorBrush(ModalTheme.TextPrimary(dark)),
                        VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis
                    };
                    var right = new TextBlock
                    {
                        Text = TrafficStore.FormatBytes(it.Bytes), FontSize = 12, FontWeight = FontWeights.SemiBold,
                        Foreground = new SolidColorBrush(it.Channel == "ai" ? ModalTheme.Indigo : (it.Channel == "direct" ? ModalTheme.TextSub(dark) : ModalTheme.Emerald)),
                        VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 0, 0)
                    };
                    Grid.SetColumn(left, 0); Grid.SetColumn(right, 1);
                    row.Children.Add(left); row.Children.Add(right);
                    listStack.Children.Add(row);
                    if (i < maxShow - 1) listStack.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ModalTheme.Divider(dark)), Margin = new Thickness(14, 0, 0, 0) });
                }
            };

            for (int i = 0; i < 4; i++)
            {
                int cap = i;
                tabTexts[i] = new TextBlock { Text = tabTitles[i], FontSize = 11.5, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
                tabBorders[i] = new Border { CornerRadius = new CornerRadius(9), Padding = new Thickness(0, 6, 0, 6), Cursor = Cursors.Hand, Child = tabTexts[i] };
                tabBorders[i].MouseLeftButtonUp += delegate { renderTab(cap); };
                Grid.SetColumn(tabBorders[i], i);
                segGrid.Children.Add(tabBorders[i]);
            }

            renderTab(0);
            win.ShowDialog();
        }
    }

    // 2. Rules Manager Window (View & Edit all rules with real website/app icons)
    public static class RulesDialog
    {
        private class RuleRowItem
        {
            public string Domain { get; set; }
            public string Target { get; set; } // "{AI}", "{PROXY}", "DIRECT", "REJECT"
            public bool IsCustom { get; set; }
            public string RawLine { get; set; }
        }

        public static void Show(AppSettings settings, bool dark, Action onRulesChanged)
        {
            StackPanel body;
            var win = ModalTheme.CreateSheetWindow("分流规则管理", 430, 580, dark, out body);

            // Add new rule bar
            var addCard = new Border
            {
                CornerRadius = new CornerRadius(14), Background = new SolidColorBrush(ModalTheme.Card(dark)),
                Padding = new Thickness(10), Margin = new Thickness(0, 0, 0, 10)
            };
            var addGrid = new Grid();
            addGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            addGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            addGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            addCard.Child = addGrid;

            var txtNew = new TextBox
            {
                Text = "", Height = 30, FontSize = 12, Padding = new Thickness(8, 5, 8, 5),
                Background = new SolidColorBrush(ModalTheme.Bg(dark)), Foreground = new SolidColorBrush(ModalTheme.TextPrimary(dark)),
                BorderThickness = new Thickness(0), Margin = new Thickness(0, 0, 6, 0)
            };
            var cbTarget = new ComboBox { Width = 86, Height = 30, FontSize = 11.5, Margin = new Thickness(0, 0, 6, 0) };
            cbTarget.Items.Add("AI通道");
            cbTarget.Items.Add("下载通道");
            cbTarget.Items.Add("直连");
            cbTarget.Items.Add("屏蔽");
            cbTarget.SelectedIndex = 0;

            var btnAdd = new Border
            {
                Background = new SolidColorBrush(ModalTheme.Blue), CornerRadius = new CornerRadius(10),
                Padding = new Thickness(12, 6, 12, 6), Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "添加", FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = WpfBrushes.White }
            };
            Grid.SetColumn(txtNew, 0); Grid.SetColumn(cbTarget, 1); Grid.SetColumn(btnAdd, 2);
            addGrid.Children.Add(txtNew); addGrid.Children.Add(cbTarget); addGrid.Children.Add(btnAdd);
            body.Children.Add(addCard);

            var listCard = new Border { CornerRadius = new CornerRadius(16), Background = new SolidColorBrush(ModalTheme.Card(dark)) };
            var listStack = new StackPanel();
            listCard.Child = listStack;
            body.Children.Add(listCard);

            bool changed=false;
            Action rebuildList = null;
            Action<string, string> setDomainRule = delegate(string dom, string targetToken)
            {
                string clean = (dom ?? "").Trim().ToLowerInvariant();
                if (string.IsNullOrEmpty(clean)) return;
                if (settings.CustomRules == null) settings.CustomRules = new List<string>();
                settings.CustomRules.RemoveAll(delegate(string r) { return r.IndexOf("," + clean + ",", StringComparison.OrdinalIgnoreCase) >= 0; });
                settings.CustomRules.Insert(0, "DOMAIN-SUFFIX," + clean + "," + targetToken);
                changed=true;
                rebuildList();
            };

            btnAdd.MouseLeftButtonUp += delegate
            {
                string d = (txtNew.Text ?? "").Trim();
                if (string.IsNullOrEmpty(d)) return;
                string tok = cbTarget.SelectedIndex == 0 ? "{AI}" : (cbTarget.SelectedIndex == 1 ? "{PROXY}" : (cbTarget.SelectedIndex == 2 ? "DIRECT" : "REJECT"));
                setDomainRule(d, tok);
                txtNew.Text = "";
            };

            rebuildList = delegate
            {
                listStack.Children.Clear();
                var rows = new List<RuleRowItem>();
                var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

                if (settings.CustomRules != null)
                {
                    foreach (string r in settings.CustomRules)
                    {
                        string[] parts = (r ?? "").Split(',');
                        if (parts.Length >= 3)
                        {
                            string dom = parts[1].Trim();
                            seen.Add(dom);
                            rows.Add(new RuleRowItem { Domain = dom, Target = parts[2].Trim(), IsCustom = true, RawLine = r });
                        }
                    }
                }

                string[] builtInAi = new[] { "claude.ai", "gemini.google.com", "chatgpt.com", "openai.com", "antigravity.google", "cursor.com", "perplexity.ai", "grok.com", "github.com", "youtube.com", "googlevideo.com", "ytimg.com", "netflix.com", "tiktok.com", "docker.io" };
                var builtInDl = settings.ModuleVideoAirport ? ConfigBuilder.DownloadHosts : new string[0];
                string[] builtInCn = new[] { "baidu.com", "qq.com", "taobao.com", "bilibili.com", "jd.com", "feishu.cn" };

                foreach (string d in builtInAi) if (seen.Add(d)) rows.Add(new RuleRowItem { Domain = d, Target = "{AI}", IsCustom = false });
                foreach (string d in builtInDl) if (seen.Add(d)) rows.Add(new RuleRowItem { Domain = d, Target = "{PROXY}", IsCustom = false });
                foreach (string d in builtInCn) if (seen.Add(d)) rows.Add(new RuleRowItem { Domain = d, Target = "DIRECT", IsCustom = false });

                for (int i = 0; i < rows.Count; i++)
                {
                    var item = rows[i];
                    var row = new Grid { Height = 46, Margin = new Thickness(12, 0, 12, 0) };
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(30) });
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

                    // Site/App real icon container (auto-loads favicon with crisp brand badge fallback)
                    var iconBox = CreateBrandIconBadge(item.Domain, item.Target);
                    Grid.SetColumn(iconBox, 0);
                    row.Children.Add(iconBox);

                    var sp = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(4, 0, 6, 0) };
                    sp.Children.Add(new TextBlock { Text = item.Domain, FontSize = 12, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ModalTheme.TextPrimary(dark)), TextTrimming = TextTrimming.CharacterEllipsis });
                    string curLabel = item.Target == "{AI}" ? "AI代理通道" : (item.Target == "DIRECT" ? "直连" : (item.Target == "REJECT" ? "屏蔽" : "下载代理通道"));
                    sp.Children.Add(new TextBlock { Text = (item.IsCustom ? "自定义 · " : "内置 · ") + curLabel, FontSize = 10.2, Foreground = new SolidColorBrush(ModalTheme.TextSub(dark)) });
                    Grid.SetColumn(sp, 1);
                    row.Children.Add(sp);

                    var btns = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
                    btns.Children.Add(MakeMiniRoutePill("AI", item.Target == "{AI}", ModalTheme.Indigo, delegate { setDomainRule(item.Domain, "{AI}"); }));
                    btns.Children.Add(MakeMiniRoutePill("下载", item.Target == "{PROXY}", ModalTheme.Emerald, delegate { setDomainRule(item.Domain, "{PROXY}"); }));
                    btns.Children.Add(MakeMiniRoutePill("直连", item.Target == "DIRECT", ModalTheme.Blue, delegate { setDomainRule(item.Domain, "DIRECT"); }));
                    if (item.IsCustom)
                    {
                        btns.Children.Add(MakeMiniRoutePill("删", false, ModalTheme.Rose, delegate
                        {
                            settings.CustomRules.Remove(item.RawLine);
                            changed=true;
                            rebuildList();
                        }));
                    }
                    Grid.SetColumn(btns, 2);
                    row.Children.Add(btns);

                    listStack.Children.Add(row);
                    if (i < rows.Count - 1) listStack.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ModalTheme.Divider(dark)), Margin = new Thickness(42, 0, 0, 0) });
                }
            };

            rebuildList();
            win.ShowDialog();
            if(changed&&onRulesChanged!=null)onRulesChanged();
        }

        private static Border CreateBrandIconBadge(string domain, string target)
        {
            string letter = string.IsNullOrEmpty(domain) ? "?" : domain.Substring(0, 1).ToUpperInvariant();
            WpfColor bg = target == "{AI}" ? ModalTheme.Indigo : (target == "DIRECT" ? ModalTheme.Blue : ModalTheme.Emerald);
            var fallbackTxt = new TextBlock { Text = letter, FontSize = 11.5, FontWeight = FontWeights.Bold, Foreground = WpfBrushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            var box = new Border
            {
                Width = 24, Height = 24, CornerRadius = new CornerRadius(7),
                Background = new SolidColorBrush(bg), VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left,
                Child = fallbackTxt
            };

            // Async fetch & cache real site favicon
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    string favDir = Path.Combine(AppPaths.DataDir, "favicons");
                    if (!Directory.Exists(favDir)) Directory.CreateDirectory(favDir);
                    string safeName = domain.Replace(":", "_").Replace("/", "_") + ".png";
                    string localFile = Path.Combine(favDir, safeName);
                    if (!File.Exists(localFile))
                    {
                        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
                        var ub = new UriBuilder("https", "www.google.com", 443, "/s2/favicons", "sz=32&domain=" + Uri.EscapeDataString(domain));
                        using (var wc = new WebClient())
                        {
                            byte[] data = wc.DownloadData(ub.Uri);
                            if (data != null && data.Length > 60) File.WriteAllBytes(localFile, data);
                        }
                    }
                    if (File.Exists(localFile))
                    {
                        box.Dispatcher.BeginInvoke(new Action(delegate
                        {
                            try
                            {
                                var bi = new BitmapImage();
                                bi.BeginInit();
                                bi.CacheOption = BitmapCacheOption.OnLoad;
                                bi.UriSource = new Uri(localFile, UriKind.Absolute);
                                bi.EndInit();
                                box.Background = WpfBrushes.Transparent;
                                box.Child = new Image { Source = bi, Width = 20, Height = 20, Stretch = Stretch.Uniform };
                            }
                            catch { }
                        }));
                    }
                }
                catch { }
            });
            return box;
        }

        private static Border MakeMiniRoutePill(string text, bool active, WpfColor col, Action onClick)
        {
            var b = new Border
            {
                Background = new SolidColorBrush(active ? col : WpfColor.FromArgb(24, col.R, col.G, col.B)),
                CornerRadius = new CornerRadius(7), Padding = new Thickness(6, 3, 6, 3), Margin = new Thickness(3, 0, 0, 0),
                Cursor = Cursors.Hand,
                Child = new TextBlock { Text = text, FontSize = 10, FontWeight = FontWeights.SemiBold, Foreground = active ? WpfBrushes.White : new SolidColorBrush(col) }
            };
            b.MouseLeftButtonUp += delegate { onClick(); };
            return b;
        }
    }

    // 3. Proxy Mode Picker Window (规则 / 全局 / 直连)
    public static class ProxyModeDialog
    {
        public static string Show(string currentMode, bool dark)
        {
            string chosen = null;
            StackPanel body;
            var win = ModalTheme.CreateSheetWindow("选择代理模式", 340, 290, dark, out body);

            string[,] modes = new string[,]
            {
                { "rule", "规则模式（推荐）", "外网默认走固定出口，专用下载可临时切换" },
                { "global", "全局模式", "全部流量统一经由当前选定代理节点发出" },
                { "direct", "直连模式", "暂停分流，所有网站直接走本地宽带" }
            };

            var card = new Border { CornerRadius = new CornerRadius(16), Background = new SolidColorBrush(ModalTheme.Card(dark)) };
            var stack = new StackPanel();
            card.Child = stack;
            body.Children.Add(card);

            for (int i = 0; i < 3; i++)
            {
                string key = modes[i, 0];
                bool selected = string.Equals(currentMode, key, StringComparison.OrdinalIgnoreCase);
                var row = new Grid { Height = 62, Cursor = Cursors.Hand, Background = selected ? new SolidColorBrush(WpfColor.FromArgb(28, 0, 122, 255)) : WpfBrushes.Transparent };
                row.MouseLeftButtonUp += delegate { chosen = key; win.Close(); };

                var inner = new Grid { Margin = new Thickness(14, 0, 14, 0) };
                inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                inner.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.Children.Add(inner);

                var sp = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                sp.Children.Add(new TextBlock { Text = modes[i, 1], FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(selected ? ModalTheme.Blue : ModalTheme.TextPrimary(dark)) });
                sp.Children.Add(new TextBlock { Text = modes[i, 2], FontSize = 10.8, Foreground = new SolidColorBrush(ModalTheme.TextSub(dark)), Margin = new Thickness(0, 2, 0, 0) });
                Grid.SetColumn(sp, 0); inner.Children.Add(sp);

                var chk = new TextBlock { Text = selected ? "✓" : "", FontSize = 15, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ModalTheme.Blue), VerticalAlignment = VerticalAlignment.Center };
                Grid.SetColumn(chk, 1); inner.Children.Add(chk);

                stack.Children.Add(row);
                if (i < 2) stack.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ModalTheme.Divider(dark)), Margin = new Thickness(14, 0, 0, 0) });
            }

            win.ShowDialog();
            return chosen;
        }
    }

    // 4. Language Picker Window (All 32 World Languages)
    public static class LanguageDialog
    {
        public static string Show(string currentLang, bool dark)
        {
            string chosen = null;
            StackPanel body;
            var win = ModalTheme.CreateSheetWindow("选择界面语言（32 种全球语言）", 360, 500, dark, out body);

            var card = new Border { CornerRadius = new CornerRadius(16), Background = new SolidColorBrush(ModalTheme.Card(dark)) };
            var stack = new StackPanel();
            card.Child = stack;
            body.Children.Add(card);

            for (int i = 0; i < I18n.AllLanguages.Length; i++)
            {
                var lang = I18n.AllLanguages[i];
                bool sel = string.Equals(currentLang, lang.Code, StringComparison.OrdinalIgnoreCase);
                var row = new Grid { Height = 42, Cursor = Cursors.Hand, Background = sel ? new SolidColorBrush(WpfColor.FromArgb(24, 0, 122, 255)) : WpfBrushes.Transparent };
                row.MouseLeftButtonUp += delegate { chosen = lang.Code; win.Close(); };

                var inner = new Grid { Margin = new Thickness(14, 0, 14, 0) };
                inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                inner.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.Children.Add(inner);

                var t = new TextBlock { Text = lang.NativeName + "  (" + lang.ChineseName + ")", FontSize = 12.2, Foreground = new SolidColorBrush(sel ? ModalTheme.Blue : ModalTheme.TextPrimary(dark)), VerticalAlignment = VerticalAlignment.Center };
                var c = new TextBlock { Text = sel ? "✓" : "", FontSize = 14, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(ModalTheme.Blue), VerticalAlignment = VerticalAlignment.Center };
                Grid.SetColumn(t, 0); Grid.SetColumn(c, 1);
                inner.Children.Add(t); inner.Children.Add(c);

                stack.Children.Add(row);
                if (i < I18n.AllLanguages.Length - 1) stack.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ModalTheme.Divider(dark)), Margin = new Thickness(14, 0, 0, 0) });
            }

            win.ShowDialog();
            return chosen;
        }
    }

    // 5. Backup & Restore Window
    public static class BackupRestoreDialog
    {
        public static bool Show(bool dark)
        {
            bool restored = false;
            StackPanel body;
            var win = ModalTheme.CreateSheetWindow("备份与恢复", 350, 260, dark, out body);

            body.Children.Add(new TextBlock
            {
                Text = "一键导出将保存你的全部订阅配置、自定义分流规则、节点排序偏好与 10 日历史测速数据；更换电脑时可直接一键还原。",
                FontSize = 11.8, Foreground = new SolidColorBrush(ModalTheme.TextSub(dark)), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(2, 0, 2, 14)
            });

            var btnExport = new Border
            {
                Background = new SolidColorBrush(ModalTheme.Blue), CornerRadius = new CornerRadius(14), Padding = new Thickness(0, 11, 0, 11),
                Margin = new Thickness(0, 0, 0, 10), Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "一键导出配置备份 (.careybackup)", FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = WpfBrushes.White, HorizontalAlignment = HorizontalAlignment.Center }
            };
            btnExport.MouseLeftButtonUp += delegate
            {
                ModalTheme.SuspendAutoClose = true;
                try
                {
                    var dlg = new SaveFileDialog { Filter = "CareyClash 备份文件 (*.careybackup)|*.careybackup", FileName = "CareyClash_Backup_" + DateTime.Now.ToString("yyyyMMdd_HHmm") + ".careybackup" };
                    if (dlg.ShowDialog() == true)
                    {
                        var bundle = new Dictionary<string, string>();
                        string[] files = new[] { "settings.json", "node_history.json", "habit_stats.json", "traffic_stats.json" };
                        foreach (string f in files)
                        {
                            string p = Path.Combine(AppPaths.DataDir, f);
                            if (File.Exists(p)) bundle[f] = File.ReadAllText(p, Encoding.UTF8);
                        }
                        File.WriteAllText(dlg.FileName, new JavaScriptSerializer { MaxJsonLength = 16777216 }.Serialize(bundle), Encoding.UTF8);
                        ModalTheme.ShowAppleAlert("导出成功", "配置备份已导出：\n" + dlg.FileName, dark, false);
                    }
                }
                finally { ModalTheme.SuspendAutoClose = false; }
            };
            body.Children.Add(btnExport);

            var btnImport = new Border
            {
                Background = new SolidColorBrush(ModalTheme.Card(dark)), CornerRadius = new CornerRadius(14), Padding = new Thickness(0, 11, 0, 11),
                BorderBrush = new SolidColorBrush(ModalTheme.Divider(dark)), BorderThickness = new Thickness(1), Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "一键还原配置备份", FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(ModalTheme.TextPrimary(dark)), HorizontalAlignment = HorizontalAlignment.Center }
            };
            btnImport.MouseLeftButtonUp += delegate
            {
                ModalTheme.SuspendAutoClose = true;
                try
                {
                    var dlg = new OpenFileDialog { Filter = "CareyClash 备份文件 (*.careybackup)|*.careybackup|JSON 文件 (*.json)|*.json" };
                    if (dlg.ShowDialog() == true)
                    {
                        try
                        {
                            string json = File.ReadAllText(dlg.FileName, Encoding.UTF8);
                            var bundle = new JavaScriptSerializer { MaxJsonLength = 16777216 }.Deserialize<Dictionary<string, string>>(json);
                            if (bundle != null)
                            {
                                foreach (var kv in bundle)
                                {
                                    string file = kv.Key == "habits.json" ? "habit_stats.json" : kv.Key;
                                    if (file != "settings.json" && file != "node_history.json" &&
                                        file != "habit_stats.json" && file != "traffic_stats.json") continue;
                                    File.WriteAllText(Path.Combine(AppPaths.DataDir, file), kv.Value, Encoding.UTF8);
                                }
                                restored = true;
                                ModalTheme.ShowAppleAlert("还原成功", "备份已成功还原，正在重新加载配置。", dark, false);
                                win.Close();
                            }
                        }
                        catch (Exception ex) { ModalTheme.ShowAppleAlert("还原失败", "还原失败：" + ex.Message, dark, true); }
                    }
                }
                finally { ModalTheme.SuspendAutoClose = false; }
            };
            body.Children.Add(btnImport);

            win.ShowDialog();
            return restored;
        }
    }

    // 6. Disclaimer Window
    public static class DisclaimerDialog
    {
        public static void Show(bool dark)
        {
            StackPanel body;
            var win = ModalTheme.CreateSheetWindow("免责声明", 380, 340, dark, out body);
            var card = new Border { CornerRadius = new CornerRadius(16), Background = new SolidColorBrush(ModalTheme.Card(dark)), Padding = new Thickness(16) };
            card.Child = new TextBlock
            {
                Text = "CareyClash " + SettingsStore.Load().EditionLabel() + " v" + AppSettings.AppVersion + "\n\n" +
                       "1. 本软件为基于 MIT 协议发布的免费开源网络代理配置与分流管理工具，不包含也不提供任何网络节点服务。\n\n" +
                       "2. 本软件仅限用于合法的个人科研学习、跨境办公加速与网络稳定性测试。使用过程中请严格遵守所在国家或地区的法律法规，以及第三方平台的服务条款。\n\n" +
                       "3. 本软件按「现状」提供，作者不对任何因用户违规使用、第三方订阅失效或账号风控造成的损失承担责任。",
                FontSize = 12, LineHeight = 19, Foreground = new SolidColorBrush(ModalTheme.TextPrimary(dark)), TextWrapping = TextWrapping.Wrap
            };
            body.Children.Add(card);
            win.ShowDialog();
        }
    }

    // 7. Node Region Priority Reorder Window (For custom node recommendation order)
    public static class NodePriorityDialog
    {
        public static string Show(string currentOrder, bool dark)
        {
            string result = null;
            StackPanel body;
            var win = ModalTheme.CreateSheetWindow("自定义节点地区排序优先级", 360, 420, dark, out body);

            var list = new List<string>();
            foreach (string s in (currentOrder ?? "HK,JP,SG,TW,US,GB,DE,KR").Split(','))
            {
                string t = s.Trim().ToUpperInvariant();
                if (!string.IsNullOrEmpty(t) && !list.Contains(t)) list.Add(t);
            }

            var names = new Dictionary<string, string>
            {
                { "HK", "🇭🇰 香港 (HK)" }, { "JP", "🇯🇵 日本 (JP)" }, { "SG", "🇸🇬 新加坡 (SG)" }, { "US", "🇺🇸 美国 (US)" },
                { "TW", "🇹🇼 台湾 (TW)" }, { "GB", "🇬🇧 英国 (GB)" }, { "DE", "🇩🇪 德国 (DE)" }, { "KR", "🇰🇷 韩国 (KR)" }
            };

            var card = new Border { CornerRadius = new CornerRadius(16), Background = new SolidColorBrush(ModalTheme.Card(dark)), Margin = new Thickness(0, 0, 0, 12) };
            var stack = new StackPanel();
            card.Child = stack;
            body.Children.Add(card);

            Action render = null;
            render = delegate
            {
                stack.Children.Clear();
                for (int i = 0; i < list.Count; i++)
                {
                    int idx = i;
                    string code = list[i];
                    string label = names.ContainsKey(code) ? names[code] : code;
                    var row = new Grid { Height = 42, Margin = new Thickness(14, 0, 14, 0) };
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

                    var txt = new TextBlock { Text = (i + 1) + ". " + label, FontSize = 12.5, Foreground = new SolidColorBrush(ModalTheme.TextPrimary(dark)), VerticalAlignment = VerticalAlignment.Center };
                    var ops = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };

                    var btnUp = new Border { Background = new SolidColorBrush(ModalTheme.Bg(dark)), CornerRadius = new CornerRadius(7), Padding = new Thickness(8, 3, 8, 3), Margin = new Thickness(0, 0, 4, 0), Cursor = Cursors.Hand, Child = new TextBlock { Text = "↑", FontSize = 11, Foreground = new SolidColorBrush(ModalTheme.TextPrimary(dark)) } };
                    btnUp.MouseLeftButtonUp += delegate { if (idx > 0) { string tmp = list[idx - 1]; list[idx - 1] = list[idx]; list[idx] = tmp; render(); } };
                    var btnDn = new Border { Background = new SolidColorBrush(ModalTheme.Bg(dark)), CornerRadius = new CornerRadius(7), Padding = new Thickness(8, 3, 8, 3), Cursor = Cursors.Hand, Child = new TextBlock { Text = "↓", FontSize = 11, Foreground = new SolidColorBrush(ModalTheme.TextPrimary(dark)) } };
                    btnDn.MouseLeftButtonUp += delegate { if (idx < list.Count - 1) { string tmp = list[idx + 1]; list[idx + 1] = list[idx]; list[idx] = tmp; render(); } };
                    ops.Children.Add(btnUp); ops.Children.Add(btnDn);

                    Grid.SetColumn(txt, 0); Grid.SetColumn(ops, 1);
                    row.Children.Add(txt); row.Children.Add(ops);
                    stack.Children.Add(row);
                    if (i < list.Count - 1) stack.Children.Add(new Border { Height = 1, Background = new SolidColorBrush(ModalTheme.Divider(dark)), Margin = new Thickness(14, 0, 0, 0) });
                }
            };
            render();

            var btnSave = new Border
            {
                Background = new SolidColorBrush(ModalTheme.Blue), CornerRadius = new CornerRadius(14), Padding = new Thickness(0, 10, 0, 10), Cursor = Cursors.Hand,
                Child = new TextBlock { Text = "保存排序优先级", FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = WpfBrushes.White, HorizontalAlignment = HorizontalAlignment.Center }
            };
            btnSave.MouseLeftButtonUp += delegate { result = string.Join(",", list.ToArray()); win.Close(); };
            body.Children.Add(btnSave);

            win.ShowDialog();
            return result;
        }
    }
}
