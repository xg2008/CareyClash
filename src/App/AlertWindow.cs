using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using CareyClash.Shared;
using WpfColor = System.Windows.Media.Color;
using WpfBrushes = System.Windows.Media.Brushes;

namespace CareyClash.App
{
    public class AlertWindow : Window
    {
        public string Choice { get; private set; } // "quick", "manual", "taiwan", "ignore"

        public AlertWindow(string message, string defaultTaiwanNode, int defaultTaiwanDelay, List<RecommendedNode> top5)
        {
            Choice = "ignore";
            Title = "CareyClash 网络提醒";
            Width = 376;
            SizeToContent = SizeToContent.Height;
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            Background = WpfBrushes.Transparent;
            ResizeMode = ResizeMode.NoResize;
            Topmost = true;
            ShowInTaskbar = false;
            FontFamily = new System.Windows.Media.FontFamily("Microsoft YaHei UI, Segoe UI");

            var wa = SystemParameters.WorkArea;
            Left = wa.Right - Width - 20;
            Top = wa.Bottom - 360;

            var wrap = new Grid { Margin = new Thickness(10) };
            Content = wrap;

            var card = new Border
            {
                CornerRadius = new CornerRadius(20),
                Background = new SolidColorBrush(WpfColor.FromArgb(250, 255, 255, 255)),
                BorderBrush = new SolidColorBrush(WpfColor.FromArgb(30, 15, 23, 42)),
                BorderThickness = new Thickness(1),
                Padding = new Thickness(18, 16, 18, 16),
                Effect = new DropShadowEffect { Color = WpfColor.FromRgb(15, 23, 42), BlurRadius = 22, ShadowDepth = 4, Opacity = 0.22 }
            };
            wrap.Children.Add(card);

            var sp = new StackPanel();
            card.Child = sp;

            // Header
            var hdr = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 8) };
            hdr.Children.Add(new Border
            {
                Width = 24, Height = 24, CornerRadius = new CornerRadius(7),
                Background = new SolidColorBrush(WpfColor.FromRgb(245, 158, 11)),
                Margin = new Thickness(0, 0, 8, 0),
                Child = new TextBlock { Text = "!", FontSize = 14, FontWeight = FontWeights.Bold, Foreground = WpfBrushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }
            });
            hdr.Children.Add(new TextBlock
            {
                Text = "当前节点不稳定 · 请选择切换方案",
                FontSize = 14.5, FontWeight = FontWeights.Bold,
                Foreground = new SolidColorBrush(WpfColor.FromRgb(23, 27, 38)),
                VerticalAlignment = VerticalAlignment.Center
            });
            sp.Children.Add(hdr);

            sp.Children.Add(new TextBlock
            {
                Text = string.IsNullOrEmpty(message) ? "检测到连接波动，未擅自切换。以下按自定义地区排序并结合近 10 日稳定性加权推荐：" : message,
                FontSize = 11.8,
                Foreground = new SolidColorBrush(WpfColor.FromRgb(100, 116, 139)),
                TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(0, 0, 0, 10)
            });

            // Dedicated Top Row: Default Taiwan Node (for quick return when temporarily on another node)
            if (!string.IsNullOrEmpty(defaultTaiwanNode))
            {
                var twCard = new Border
                {
                    Background = new SolidColorBrush(WpfColor.FromRgb(236, 253, 245)),
                    BorderBrush = new SolidColorBrush(WpfColor.FromRgb(167, 243, 208)),
                    BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(12),
                    Padding = new Thickness(12, 8, 10, 8),
                    Margin = new Thickness(0, 0, 0, 10)
                };
                var twGrid = new Grid();
                twGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                twGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                twCard.Child = twGrid;

                var twTxt = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                string twDelayStr = defaultTaiwanDelay > 0 ? (defaultTaiwanDelay + " ms") : "默认置顶";
                twTxt.Children.Add(new TextBlock
                {
                    Text = "★ 默认下载节点 · " + twDelayStr,
                    FontSize = 10.5,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = new SolidColorBrush(WpfColor.FromRgb(5, 150, 105))
                });
                twTxt.Children.Add(new TextBlock
                {
                    Text = defaultTaiwanNode,
                    FontSize = 12,
                    FontWeight = FontWeights.Bold,
                    Foreground = new SolidColorBrush(WpfColor.FromRgb(6, 78, 59)),
                    TextTrimming = TextTrimming.CharacterEllipsis
                });
                Grid.SetColumn(twTxt, 0);
                twGrid.Children.Add(twTxt);

                var btnTw = new Border
                {
                    Background = new SolidColorBrush(WpfColor.FromRgb(16, 185, 129)),
                    CornerRadius = new CornerRadius(9),
                    Padding = new Thickness(10, 6, 10, 6),
                    Margin = new Thickness(8, 0, 0, 0),
                    VerticalAlignment = VerticalAlignment.Center,
                    Cursor = Cursors.Hand,
                    Child = new TextBlock { Text = "切回默认", FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = WpfBrushes.White }
                };
                btnTw.MouseLeftButtonUp += delegate { Choice = "taiwan"; Close(); };
                Grid.SetColumn(btnTw, 1);
                twGrid.Children.Add(btnTw);

                sp.Children.Add(twCard);
            }

            // Top 5 Backup Recommendation Box (Japan > Singapore > US + 10-day history weight)
            var recBox = new Border
            {
                Background = new SolidColorBrush(WpfColor.FromRgb(239, 246, 255)),
                CornerRadius = new CornerRadius(12),
                Padding = new Thickness(12, 9, 12, 9),
                Margin = new Thickness(0, 0, 0, 14)
            };
            var recStack = new StackPanel();
            recBox.Child = recStack;

            if (top5 != null && top5.Count > 0)
            {
                var first = top5[0];
                string rel = string.IsNullOrEmpty(first.ReliabilityText) ? "" : (" · " + first.ReliabilityText);
                recStack.Children.Add(new TextBlock
                {
                    Text = string.Format("推荐首选：{0}", first.Name),
                    FontSize = 12.2,
                    FontWeight = FontWeights.Bold,
                    Foreground = new SolidColorBrush(WpfColor.FromRgb(0, 122, 255)),
                    TextTrimming = TextTrimming.CharacterEllipsis
                });
                recStack.Children.Add(new TextBlock
                {
                    Text = string.Format("{0} · {1} ms{2}（另有 {3} 个备选已置顶）", first.Tag, first.Delay, rel, Math.Max(0, top5.Count - 1)),
                    FontSize = 11,
                    Foreground = new SolidColorBrush(WpfColor.FromRgb(59, 130, 246)),
                    Margin = new Thickness(0, 3, 0, 0),
                    TextWrapping = TextWrapping.Wrap
                });
            }
            else
            {
                recStack.Children.Add(new TextBlock
                {
                    Text = "暂未测到可用备选节点，请点「手动切换」进入节点页排查。",
                    FontSize = 12,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = new SolidColorBrush(WpfColor.FromRgb(0, 122, 255)),
                    TextWrapping = TextWrapping.Wrap
                });
            }
            sp.Children.Add(recBox);

            // Action Buttons
            var btnRow = new Grid();
            btnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            btnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
            btnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            btnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
            btnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.75, GridUnitType.Star) });
            sp.Children.Add(btnRow);

            var btnQuick = MakeBtn("一键切换", true, delegate { Choice = "quick"; Close(); });
            Grid.SetColumn(btnQuick, 0);
            btnRow.Children.Add(btnQuick);

            var btnManual = MakeBtn("手动切换", false, delegate { Choice = "manual"; Close(); });
            Grid.SetColumn(btnManual, 2);
            btnRow.Children.Add(btnManual);

            var btnIgnore = MakeBtn("暂不", false, delegate { Choice = "ignore"; Close(); });
            Grid.SetColumn(btnIgnore, 4);
            btnRow.Children.Add(btnIgnore);
        }

        private static Border MakeBtn(string text, bool primary, Action onClick)
        {
            var b = new Border
            {
                CornerRadius = new CornerRadius(11),
                Background = new SolidColorBrush(primary ? WpfColor.FromRgb(0, 122, 255) : WpfColor.FromRgb(241, 245, 249)),
                Padding = new Thickness(0, 9, 0, 9),
                Cursor = Cursors.Hand,
                Child = new TextBlock
                {
                    Text = text,
                    FontSize = 12.5,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = primary ? WpfBrushes.White : new SolidColorBrush(WpfColor.FromRgb(51, 65, 85)),
                    HorizontalAlignment = HorizontalAlignment.Center
                }
            };
            b.MouseLeftButtonUp += delegate { onClick(); };
            return b;
        }
    }
}
