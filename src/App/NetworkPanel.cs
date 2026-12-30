using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.App
{
    public partial class MainWindow
    {
        TextBlock healthNote,rateText,diagnosis,alerts,warpInfo,pendingText,notice;
        TextBlock[] lights;
        Button fixAnomaly;
        Border guard,shield;
        Canvas plot;
        StackPanel processes;
        bool sampling;
        readonly HashSet<string> expandedProcesses=new HashSet<string>();
        DispatcherTimer featureClock;
        static TextBlock Label106(string text,double size=12,bool strong=false)
        {
            return new TextBlock{Text=text,FontSize=size,FontWeight=strong?FontWeights.SemiBold:FontWeights.Normal,
                Foreground=new SolidColorBrush(strong?ColTextPrimary:ColTextSub),TextWrapping=TextWrapping.Wrap,
                VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(1,2,1,2)};
        }
        static StackPanel Section(StackPanel parent)
        {
            var card=CreateIosGroupCard();card.Padding=new Thickness(12,9,12,9);card.Margin=new Thickness(0,0,0,9);
            var stack=new StackPanel();card.Child=stack;parent.Children.Add(card);return stack;
        }
        static DockPanel Line(UIElement left,UIElement right)
        {
            var row=new DockPanel();DockPanel.SetDock(right,Dock.Right);row.Children.Add(right);row.Children.Add(left);return row;
        }
        Button Small(string text,Action action,bool accent=false)
        {
            var button=new Button{Content=text,Padding=new Thickness(9,5,9,5),Margin=new Thickness(2,3,2,3),FontSize=11.5,
                Cursor=Cursors.Hand,BorderThickness=new Thickness(0),Foreground=accent?AccentInk:new SolidColorBrush(ColIosBlue),
                Background=new SolidColorBrush(accent?ColActionBlue:Material != null ? Material.Well : Color.FromArgb(26,55,138,246))};
            var border=new FrameworkElementFactory(typeof(Border));
            border.SetValue(Border.CornerRadiusProperty,new CornerRadius(8));
            border.SetValue(Border.BackgroundProperty,new TemplateBindingExtension(Button.BackgroundProperty));
            border.SetValue(Border.PaddingProperty,new TemplateBindingExtension(Button.PaddingProperty));
            var cp=new FrameworkElementFactory(typeof(ContentPresenter));cp.SetValue(HorizontalAlignmentProperty,HorizontalAlignment.Center);
            border.AppendChild(cp);button.Template=new ControlTemplate(typeof(Button)){VisualTree=border};
            button.MouseEnter+=delegate{button.Opacity=.72;};button.MouseLeave+=delegate{button.Opacity=1;};
            button.Click+=delegate{try{action();}catch{Message106("操作失败，请检查服务状态。");}};
            return button;
        }
        void Message106(string message)
        {
            notice.Text=message;notice.Visibility=Visibility.Visible;
            var t=new DispatcherTimer{Interval=TimeSpan.FromSeconds(5)};
            t.Tick+=delegate{t.Stop();if(notice.Text==message)notice.Visibility=Visibility.Collapsed;};t.Start();
        }
        void Request106(string path,object payload,Action<Map> done)
        {
            RunBackground(delegate{
                Map response;
                try{response=DesktopRequest("/"+path,payload);}catch{response=new Map();}
                InvokeUi(delegate{
                    if(response.Get("ok")!="True"&&path!="diag/netwatch"&&path!="warp/test"){
                        string reason=response.Child("error").Get("code");
                        Message106(reason=="registration_required"?"请先注册 WARP。":reason=="confirmation_pending"?"请先确认或回滚当前配置。":
                            reason=="masque_binary_missing"||reason=="masque_config_missing"?"MASQUE 未就绪，可选择内置 WireGuard。":
                            "未完成，请检查服务与配置。 "+reason);
                    }
                    done(response);
                });
            });
        }
        void InstallBanners(DockPanel panel)
        {
            var box=new StackPanel{Margin=new Thickness(18,0,18,0)};
            DockPanel.SetDock(box,Dock.Top);panel.Children.Add(box);
            notice=Label106("",12,true);notice.Visibility=Visibility.Collapsed;box.Children.Add(notice);
            var amber=Color.FromRgb(255,234,177);
            Func<UIElement,Border> strip=child=>new Border{Background=new SolidColorBrush(amber),CornerRadius=new CornerRadius(10),
                Padding=new Thickness(10,6,10,6),Child=child,Margin=new Thickness(0,0,0,6),Visibility=Visibility.Collapsed};
            var badge=Label106("🛡  WARP 应急通道已开启  ·  AI 仍走固定出口",12,true);badge.Foreground=Brushes.SaddleBrown;
            shield=strip(badge);box.Children.Add(shield);
            var inner=new StackPanel();pendingText=Label106("",12,true);pendingText.Foreground=Brushes.SaddleBrown;
            inner.Children.Add(pendingText);
            var buttons=new StackPanel{Orientation=Orientation.Horizontal};
            buttons.Children.Add(Small("确认保留",()=>GuardAction("confirm"),true));
            var undo=Small("立即回滚",()=>GuardAction("rollback_pending"));undo.Foreground=Brushes.SaddleBrown;
            buttons.Children.Add(undo);inner.Children.Add(buttons);guard=strip(inner);box.Children.Add(guard);
            UpdateBanners();
        }
        void UpdateBanners()
        {
            shield.Visibility=_status.WarpEmergencyEnabled?Visibility.Visible:Visibility.Collapsed;
            var p=_status.pendingConfirm;
            bool was=guard.Visibility==Visibility.Visible;
            guard.Visibility=p!=null&&p.active?Visibility.Visible:Visibility.Collapsed;
            if(p!=null&&p.active){
                DateTimeOffset end;
                int remaining=DateTimeOffset.TryParse(p.expiresAt,out end)?Math.Max(0,(int)Math.Ceiling((end-DateTimeOffset.UtcNow).TotalSeconds)):p.remainingSec;
                pendingText.Text="配置已生效，请确认网络正常 · 剩余 "+remaining+" 秒未确认将自动回滚";
            }else if(was&&_status.ServiceReachable){_settings=SettingsStore.Load();RebuildUiPreservingTab(_activeTab);}
        }
        void GuardAction(string op)
        {
            Request106("config/"+op,new{},r=>{
                if(r.Get("ok")=="True"){_status.pendingConfirm=null;_settings=SettingsStore.Load();RebuildUiPreservingTab(_activeTab);}
            });
        }
        void GuardApply(object patch)
        {
            Request106("config/apply_guarded",new{settings=patch},r=>{
                if(r.Get("ok")!="True"){_settings=SettingsStore.Load();RebuildUiPreservingTab(_activeTab);Message106("配置未应用，请检查规则和服务状态。");return;}
                _status.pendingConfirm=AgentJson.Serializer.ConvertToType<PendingConfigConfirm>(r["pendingConfirm"]);
                _settings=SettingsStore.Load();UpdateBanners();
                if(_txtCardModeValue!=null)_txtCardModeValue.Text=FormatModeName(_settings.Mode);
            });
        }
        static IEnumerable<Map> Array106(Map map,string key)
        {
            var rows=map.ContainsKey(key)?map[key] as IEnumerable:null;
            return rows==null?Enumerable.Empty<Map>():rows.OfType<Map>();
        }
        static string[] Strings106(Map map,string key)
        {
            return map.ContainsKey(key)?((IEnumerable)map[key]).OfType<string>().ToArray():new string[0];
        }
        static long Bytes106(Map m,string key){long value;return long.TryParse(m.Get(key),out value)?value:0;}
        static string Speed106(Map m,string key){return TrafficStore.FormatBytes(Bytes106(m,key))+"/s";}
        void StartFeatureClock()
        {
            featureClock=new DispatcherTimer{Interval=TimeSpan.FromSeconds(1)};
            featureClock.Tick+=delegate{
                if(!IsVisible)return;
                UpdateBanners();
                if(_activeTab==2&&!sampling){
                    sampling=true;
                    Request106("diag/netwatch",null,r=>{sampling=false;RenderNetwork(r);});
                }
            };featureClock.Start();
        }
        void Network(StackPanel page)
        {
            page.Children.Add(Line(Label106("网络监测",22,true),Small("一键体检",()=>CheckHealth(false,false),true)));
            var bar=Section(page);var grid=new UniformGrid{Columns=4};bar.Children.Add(grid);
            lights=new TextBlock[4];
            string[] platforms={"Claude","Gemini","OpenAI","GitHub"};
            for(int i=0;i<4;i++){
                var cell=new StackPanel();grid.Children.Add(cell);
                var title=Label106(platforms[i],12,true);title.TextAlignment=TextAlignment.Center;cell.Children.Add(title);
                lights[i]=Label106("●  待测\n—",11);lights[i].TextAlignment=TextAlignment.Center;cell.Children.Add(lights[i]);
            }
            healthNote=Label106("",11);healthNote.Visibility=Visibility.Collapsed;bar.Children.Add(healthNote);
            var graph=Section(page);
            rateText=Label106("↓  0 B/s          ↑  0 B/s",13,true);
            graph.Children.Add(Line(rateText,Label106("近 60 秒",11)));
            plot=new Canvas{Height=88,Width=320,ClipToBounds=true};
            graph.Children.Add(new Viewbox{Child=plot,Stretch=Stretch.Fill,Height=88});
            alerts=Label106("等待内核采样",11);
            fixAnomaly=Small("检查规则",EditOrder);fixAnomaly.Visibility=Visibility.Collapsed;
            graph.Children.Add(Line(alerts,fixAnomaly));
            var deep=Section(page);var trace=new CheckBox{Content="路由追踪",FontSize=11,VerticalAlignment=VerticalAlignment.Center,
                Foreground=new SolidColorBrush(ColTextSub),Margin=new Thickness(4)};
            deep.Children.Add(Line(Label106("深度诊断",15,true),Line(trace,Small("开始诊断",()=>CheckHealth(true,trace.IsChecked==true)))));
            diagnosis=Label106("检查 DNS、主权直连及直连与代理的抖动和丢包。",11.5);deep.Children.Add(diagnosis);
            var group=Section(page);group.Children.Add(Line(Label106("进程与连接",15,true),Small("规则排序",EditOrder)));
            processes=new StackPanel();group.Children.Add(processes);
            processes.Children.Add(Label106("展开进程可调整通道或断开单条连接。",11.5));
        }
        void CheckHealth(bool full,bool trace)
        {
            healthNote.Visibility=Visibility.Visible;healthNote.Text="正在并发检测四个平台…";
            Request106(full?"diag/full_diagnose":"diag/ai_health",new{includeTraceroute=trace},RenderHealth);
        }
        void RenderHealth(Map result)
        {
            healthNote.Visibility=Visibility.Collapsed;
            int i=0;
            foreach(var h in Array106(result,"aiHealth").Take(4)){
                var item=lights[i++];string status=h.Get("status");
                item.Foreground=new SolidColorBrush(status=="ok"?(_isDark?Colors.MediumSpringGreen:Color.FromRgb(0,133,97)):
                    status=="captcha"?Colors.DarkOrange:Colors.OrangeRed);
                item.Text="●  "+h.Get("summary")+"\n"+h.Get("ttfbMs")+" ms  "+h.Get("exitCountry");item.ToolTip=h.Get("channel")+"  "+h.Get("exitIp");
            }
            if(!result.ContainsKey("verdict"))return;
            var text=new StringBuilder(result.Get("verdict"));
            text.Append("\nDNS "+Array106(result,"dnsCheck").Count(x=>x.Get("ok")=="True")+"/3  ·  主权直连 "+
                (result.Child("sovereigntyCheck").Get("ok")=="True"?"正常":"异常"));
            foreach(var k in new[]{"direct","proxy"}){
                var m=result.Child("jitterCheck").Child(k);
                text.Append("\n"+(k=="direct"?"直连":"代理")+"  均值 "+m.Get("avgMs")+" ms    抖动 "+m.Get("jitterMs")+" ms    丢包 "+m.Get("lossPct")+"%");
            }
            foreach(var hop in Array106(result.Child("traceroute"),"hops"))
                text.Append("\n"+hop.Get("hop")+"    "+hop.Get("ip")+"    "+(hop.Get("timedOut")=="True"?"超时":hop.Get("rttMs")+" ms"));
            diagnosis.Text=text.ToString();
        }
        void RenderNetwork(Map result)
        {
            if(result.Get("ok")!="True"){alerts.Text="暂时无法读取内核流量";return;}
            var t=result.Child("traffic");var points=Array106(t,"history").ToArray();
            rateText.Text="↓  "+Speed106(t,"downBps")+"        ↑  "+Speed106(t,"upBps");
            plot.Children.Clear();
            for(int y=4;y<=84;y+=20)plot.Children.Add(new Line{X1=0,X2=320,Y1=y,Y2=y,Stroke=new SolidColorBrush(ColDivider),StrokeThickness=y==44?1.5:.5});
            long max=Math.Max(1,points.Select(x=>Math.Max(Bytes106(x,"downBps"),Bytes106(x,"upBps"))).DefaultIfEmpty().Max());
            foreach(string k in new[]{"downBps","upBps"}){
                bool down=k=="downBps";Color color=down?ColIosBlue:ModalTheme.Emerald;
                var line=new Polyline{Stroke=new SolidColorBrush(color),StrokeThickness=1.8,StrokeLineJoin=PenLineJoin.Round};
                for(int i=0;i<points.Length;i++)line.Points.Add(new Point((60-points.Length+i)*320.0/59,44+(down?-39.0:39.0)*Bytes106(points[i],k)/max));
                var fill=new Polygon{Points=line.Points.Clone(),Fill=new SolidColorBrush(Color.FromArgb(38,color.R,color.G,color.B))};
                fill.Points.Add(new Point(320,44));fill.Points.Add(new Point((60-points.Length)*320.0/59,44));
                plot.Children.Add(fill);plot.Children.Add(line);
            }
            var flags=Strings106(result,"anomalies");
            fixAnomaly.Visibility=flags.Length>0?Visibility.Visible:Visibility.Collapsed;
            alerts.Foreground=new SolidColorBrush(flags.Length>0?Colors.OrangeRed:ColTextSub);
            alerts.Text=flags.Length==0?"●  通道正常    ·    下行蓝色， 上行绿色":"●  "+String.Join("  ·  ",flags.Select(f=>f=="high_conn_churn"?"进程连接过多":f=="exit_ip_mismatch"?"出口 IP 变更":"AI 域名偏离通道"));
            if(processes.IsMouseOver)return;
            processes.Children.Clear();
            foreach(var p in Array106(result,"processes")){
                string name=p.Get("process");
                var list=new StackPanel{Margin=new Thickness(7,0,0,3)};
                var expand=new Expander{IsExpanded=expandedProcesses.Contains(name),Foreground=new SolidColorBrush(ColTextPrimary),Content=list,
                    HorizontalContentAlignment=HorizontalAlignment.Stretch,Margin=new Thickness(0,5,0,4)};
                expand.Expanded+=delegate{expandedProcesses.Add(name);};expand.Collapsed+=delegate{expandedProcesses.Remove(name);};
                var heading=Label106(name+"   ·   "+p.Get("connCount"),12,true);heading.Margin=new Thickness(1,2,9,2);heading.MaxWidth=148;heading.TextTrimming=TextTrimming.CharacterEllipsis;heading.TextWrapping=TextWrapping.NoWrap;
                expand.Header=Line(heading,Label106("↓ "+Speed106(p,"downBps")+"    ↑ "+Speed106(p,"upBps"),10.5));
                foreach(var c in Array106(result,"connections").Where(c=>c.Get("process")==name)){
                    string host=c.Get("host");string id=c.Get("id");
                    list.Children.Add(Label106((host==""?c.Get("dstIp"):host)+"    ·    "+c.Get("channel"),11.5,true));
                    var tools=new WrapPanel();
                    if(host!="")foreach(string target in new[]{"{AI}","{PROXY}","DIRECT"})
                        tools.Children.Add(Small(target=="{AI}"?"改走 AI":target=="{PROXY}"?"改走下载":"走直连",delegate{
                            var rules=SettingsStore.Load().CustomRules;rules.RemoveAll(x=>x.StartsWith("DOMAIN,"+host+","));
                            rules.Insert(0,"DOMAIN,"+host+","+target);GuardApply(new{customRules=rules});
                        }));
                    tools.Children.Add(Small("断开",()=>Request106("diag/close_conn",new{id},r=>{})));list.Children.Add(tools);
                }
                if(list.Children.Count==0)list.Children.Add(Label106(String.Join("  ",Strings106(p,"topHosts"))));
                processes.Children.Add(expand);
            }
            if(processes.Children.Count==0)processes.Children.Add(Label106("当前没有活动连接"));
        }

        void SyncSettings(StackPanel page)
        {
            var card=Section(page);
            card.Children.Add(Line(Label106("扫码同步到 iPhone",15,true),Small("生成二维码",OpenMobile,true)));
            card.Children.Add(Label106("小火箭 / Stash   ·   只分享规则，链接 10 分钟后失效。",11.5));
            var warp=Section(page);
            warp.Children.Add(Label106("WARP 应急通道",16,true));
            warp.Children.Add(Label106("仅接管下载。CareyAI 始终保留原来的固定出口。",11.5));
            warpInfo=Label106(_settings.WarpEmergencyEnabled?"已开启":"默认关闭",12,true);warp.Children.Add(warpInfo);
            var mode=new ComboBox{ItemsSource=new[]{"WireGuard  ·  内置","MASQUE  ·  usque"},SelectedIndex=_settings.WarpMode=="masque"?1:0,
                Margin=new Thickness(1,4,1,4),Padding=new Thickness(6),FontSize=12};
            warp.Children.Add(mode);
            var endpoint=new TextBox{Text=_settings.WarpEndpoint,Padding=new Thickness(7,5,7,5),Background=new SolidColorBrush(ColBg),
                Foreground=new SolidColorBrush(ColTextPrimary),BorderThickness=new Thickness(0),Margin=new Thickness(1,3,1,4),FontSize=12};
            warp.Children.Add(endpoint);
            var buttons=new WrapPanel();warp.Children.Add(buttons);
            Action<Map> update=r=>{
                if(r.Get("ok")!="True")return;
                var info=r.ContainsKey("warp")?r.Child("warp"):r;
                bool enabled=info.Get("enabled")=="True";
                _status.WarpEmergencyEnabled=enabled;UpdateBanners();
                warpInfo.Text=(enabled?"已开启":"已关闭")+"    ·    "+(info.Get("registered")=="True"?"已注册":"未注册")+"    ·    "+
                    (info.Get("masqueBinaryPresent")=="True"?"已检测到 usque":"未安装 usque");
                warpInfo.ToolTip=info.Get("hint");
            };
            buttons.Children.Add(Small("注册",()=>Request106("warp/register",new{},update)));
            foreach(bool enabled in new[]{true,false})
                buttons.Children.Add(Small(enabled?"开启":"关闭",()=>Request106("warp/toggle",enabled?
                    (object)new{enabled,mode=mode.SelectedIndex==1?"masque":"wireguard",endpoint=endpoint.Text}:new{enabled},r=>{
                        if(r.Get("ok")=="True")_settings=SettingsStore.Load();update(r);
                    }),enabled));
            buttons.Children.Add(Small("测试",()=>Request106("warp/test",new{},r=>Message106(r.Get("ok")=="True"?"WARP 延迟 "+r.Get("delayMs")+" ms":"应急出口未开启或不可达"))));
            buttons.Children.Add(Small("刷新",()=>Request106("warp/status",null,update)));
            warp.Children.Add(Label106("MASQUE 需 core\\usque.exe 及受限配置文件。注册会向 Cloudflare 提交设备公钥并接受其服务条款。",11));
            warpInfo.IsVisibleChanged+=delegate(object sender,DependencyPropertyChangedEventArgs e){
                if((bool)e.NewValue)Request106("warp/status",null,update);
            };
            page.Children.Add(Line(Label106("分流规则",15,true),Small("排序与应用",EditOrder)));
        }
        void OpenMobile()
        {
            _modalOpen=true;
            try{MobileWindow(null).ShowDialog();}finally{_modalOpen=false;}
        }
        Window MobileWindow(Map preview)
        {
            StackPanel body;
            var win=ModalTheme.CreateSheetWindow("扫码同步到 iPhone",394,624,_isDark,out body);
            var box=Section(body);
            var formats=new UniformGrid{Columns=2};var networks=new UniformGrid{Columns=2};
            box.Children.Add(formats);box.Children.Add(networks);
            var img=new Image{Width=224,Height=224,SnapsToDevicePixels=true,Margin=new Thickness(0,10,0,6)};
            RenderOptions.SetBitmapScalingMode(img,BitmapScalingMode.NearestNeighbor);box.Children.Add(img);
            var status=Label106("",12,true);status.TextAlignment=TextAlignment.Center;box.Children.Add(status);
            var buttons=new WrapPanel{HorizontalAlignment=HorizontalAlignment.Center};box.Children.Add(buttons);
            var tips=Section(body);tips.Children.Add(Label106("如何导入",13,true));
            tips.Children.Add(Label106("1   手机连同一 Wi-Fi，或在两端开启 Tailscale。\n2   用小火箭或 Stash 扫码，导入规则配置。\n3   在手机上添加自己的节点，选择 AI 与下载出口。",11.5));
            bool tail=false,stopped=false,closed=false,busy=false;
            string format="shadowrocket",url="";
            Map share=preview;var timer=new DispatcherTimer{Interval=TimeSpan.FromSeconds(1)};
            Action draw=null,refresh=null;Action tick=delegate{
                if(stopped||url=="")return;
                DateTimeOffset expiry;
                if(!DateTimeOffset.TryParse(share.Get("expiresAt"),out expiry))return;
                int seconds=(int)Math.Ceiling((expiry-DateTimeOffset.UtcNow).TotalSeconds);
                if(seconds<=0){img.Source=null;url="";status.Text="已过期，选择格式可重新分享";return;}
                status.Text="分享中   ·   "+(seconds/60).ToString("00")+":"+(seconds%60).ToString("00")+" 后失效";
            };
            draw=delegate{
                formats.Children.Clear();networks.Children.Clear();
                foreach(string kind in new[]{"shadowrocket","stash"})
                    formats.Children.Add(Small(kind=="stash"?"Stash  .yaml":"小火箭  .conf",delegate{
                        if(busy)return;format=kind;refresh();
                    },format==kind));
                foreach(bool vpn in new[]{false,true})
                    networks.Children.Add(Small(vpn?"Tailscale":"局域网 Wi-Fi",delegate{tail=vpn;draw();},tail==vpn));
                if(share==null||stopped)return;
                url=share.Get(tail?"tailscaleUrl":"lanUrl");
                img.Source=url==""?null:new QrMatrix(url).Bitmap(6);
                if(url=="")status.Text=tail?"未检测到 Tailscale 地址":"未检测到局域网地址";
                tick();
            };
            refresh=delegate{
                stopped=false;share=null;url="";img.Source=null;busy=true;draw();status.Text="正在准备局域网分享…";
                Request106("mobile/share_start",new{format},r=>{
                    busy=false;
                    if(closed||stopped){Request106("mobile/share_stop",new{},x=>{});return;}
                    if(r.Get("ok")!="True"){status.Text="分享不可用，可导出文件。";return;}
                    share=r;tail=r.Get("lanUrl")=="";draw();
                });
            };
            buttons.Children.Add(Small("复制链接",delegate{if(url!="")Clipboard.SetText(url);}));
            buttons.Children.Add(Small("导出文件",delegate{
                ModalTheme.SuspendAutoClose=true;
                try{
                    var dialog=new Microsoft.Win32.SaveFileDialog{FileName=MobileSyncExporter.Filename(format),Filter=format=="stash"?"Stash|*.yaml":"Shadowrocket|*.conf"};
                    if(dialog.ShowDialog()==true)File.WriteAllText(dialog.FileName,MobileSyncExporter.Export(SettingsStore.Load(),format),new UTF8Encoding(false));
                }finally{ModalTheme.SuspendAutoClose=false;}
            }));
            Action stop=delegate{
                stopped=true;share=null;url="";img.Source=null;status.Text="正在关闭…";
                Request106("mobile/share_stop",new{},r=>status.Text=r.Get("ok")=="True"?"已关闭，选择格式可重新分享":"关闭失败，链接到期将自动失效");
            };
            buttons.Children.Add(Small("立即关闭分享",stop));
            timer.Tick+=delegate{tick();};
            if(preview==null){
                win.Loaded+=delegate{refresh();timer.Start();};
                win.Closed+=delegate{closed=true;timer.Stop();if(!stopped&&!busy)stop();};
            }else draw();
            return win;
        }
        void EditOrder()
        {
            var draft=SettingsStore.Load();
            StackPanel body;var win=ModalTheme.CreateSheetWindow("分流规则排序",454,626,_isDark,out body);
            body.Children.Add(Label106("🔒  置顶直连   Tailscale  /  LAN  /  t3coderelay.com",13,true));
            body.Children.Add(Label106("拖动规则调整优先级。应用后请在主面板确认。",11.5));
            var list=new StackPanel();body.Children.Add(list);
            Action rebuild=null;
            Action<bool,int,int> move=(agent,from,to)=>{
                if(agent){var rule=draft.CustomAgentRules[from];draft.CustomAgentRules.RemoveAt(from);draft.CustomAgentRules.Insert(to,rule);}
                else{string raw=draft.CustomRules[from];draft.CustomRules.RemoveAt(from);draft.CustomRules.Insert(to,raw);}
                rebuild();
            };
            rebuild=delegate{
                list.Children.Clear();
                foreach(bool agent in new[]{false,true}){
                    int count=agent?draft.CustomAgentRules.Count:draft.CustomRules.Count;
                    list.Children.Add(CreateGroupHeader((agent?"智能体规则":"自定义规则")+"   ·   "+count));
                    for(int k=0;k<count;k++){
                        int index=k;
                        var rule=agent?draft.CustomAgentRules[k]:null;
                        string text=agent?rule.matchType+","+rule.value+","+rule.target:draft.CustomRules[k];
                        bool enabled=agent?rule.enabled:!text.StartsWith("#");
                        var row=Section(list);
                        var title=Label106("⠿   "+(k+1)+"    "+text.TrimStart('#',' '),12,enabled);
                        title.Cursor=Cursors.SizeAll;row.Children.Add(title);row.AllowDrop=true;
                        string key=agent?"CareyAgentIndex":"CareyRuleIndex";
                        title.MouseMove+=delegate(object sender,MouseEventArgs e){
                            if(e.LeftButton==MouseButtonState.Pressed)DragDrop.DoDragDrop(title,new DataObject(key,index),DragDropEffects.Move);
                        };
                        row.Drop+=delegate(object sender,DragEventArgs e){
                            if(e.Data.GetDataPresent(key)&&e.Data.GetData(key) is int){
                                int from=(int)e.Data.GetData(key);if(from>=0&&from<count)move(agent,from,index);
                            }
                        };
                        var tools=new WrapPanel();row.Children.Add(tools);
                        tools.Children.Add(Small("上移",()=>move(agent,index,Math.Max(0,index-1))));
                        tools.Children.Add(Small("下移",()=>move(agent,index,Math.Min(count-1,index+1))));
                        tools.Children.Add(Small("置顶",()=>move(agent,index,0)));
                        tools.Children.Add(Small(enabled?"停用":"启用",delegate{
                            if(agent)rule.enabled=!rule.enabled;else draft.CustomRules[index]=enabled?"# "+text:text.TrimStart('#',' ');
                            rebuild();
                        }));
                        tools.Children.Add(Small("删除",delegate{
                            if(agent)draft.CustomAgentRules.RemoveAt(index);else draft.CustomRules.RemoveAt(index);rebuild();
                        }));
                    }
                }
            };
            body.Children.Add(Small("应用配置  ·  60 秒内可回滚",delegate{
                win.Close();GuardApply(new{draft.CustomRules,draft.CustomAgentRules});
            },true));
            rebuild();_modalOpen=true;try{win.ShowDialog();}finally{_modalOpen=false;}
        }
    }
}
