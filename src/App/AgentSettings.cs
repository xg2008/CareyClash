using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.App
{
    public partial class MainWindow
    {
        static Map DesktopRequest(string endpoint,object payload)
        {
            var req=(HttpWebRequest)WebRequest.Create("http://127.0.0.1:"+SettingsStore.Load().ServicePort+(endpoint.StartsWith("/")?endpoint:"/agent/"+endpoint));
            req.Proxy=null;req.AllowAutoRedirect=false;req.Method=payload==null?"GET":"POST";req.ContentType="application/json";req.Timeout=25000;
            req.Headers["Authorization"]="Bearer "+File.ReadAllText(Path.Combine(AppPaths.BaseDir,"desktop-key")).Trim();
            if(payload!=null){
                byte[] b=Encoding.UTF8.GetBytes(AgentJson.Encode(payload));req.ContentLength=b.Length;
                using(var stream=req.GetRequestStream())stream.Write(b,0,b.Length);
            }
            using(var resp=req.GetResponse())
            using(var r=new StreamReader(resp.GetResponseStream())){
                var result=AgentJson.Parse(r.ReadToEnd());
                if(!endpoint.StartsWith("/")&&result.Get("ok")!="True")throw new IOException();
                return result;
            }
        }

        Button AgentButton(string label,Action action)
        {
            var b=new Button{Content=label,Padding=new Thickness(7,5,7,5),Margin=new Thickness(2,3,2,3),FontSize=11.5,
                Foreground=new SolidColorBrush(ColIosBlue),Background=new SolidColorBrush(ColCard),
                BorderBrush=new SolidColorBrush(ColDivider),Cursor=System.Windows.Input.Cursors.Hand};
            b.Click+=delegate{
                try{action();}catch{ShowModalInfo("操作失败，请确认本机服务已升级并正在运行。");}
            };
            return b;
        }

        void ChangeGrant(bool remote,bool enabled,string permission,int minutes)
        {
            RunBackground(delegate{
                bool ok=false;
                try{DesktopRequest("lease",new{channel=remote?"remote":"local",enabled,permission,minutes});ok=true;}catch{}
                InvokeUi(delegate{
                    double offset=_pageSettings.VerticalOffset;
                    _settings=SettingsStore.Load();RebuildUiPreservingTab(3);
                    _pageSettings.ScrollToVerticalOffset(offset);
                    if(!ok)ShowModalInfo("无法更新授权，请检查服务和防火墙。");
                });
            });
        }
        void AddAgentSettings(StackPanel stack)
        {
            stack.Children.Add(CreateGroupHeader("AI 接管（CLI / MCP）"));
            var card=CreateIosGroupCard();
            var body=new StackPanel();card.Child=body;stack.Children.Add(card);
            body.Children.Add(CreateBaseSettingRow("景",ColIosBlue,"首页城市天际线",CreateIosToggle(_settings.ShowCitySkyline,delegate(bool v){
                _settings.ShowCitySkyline=v;SettingsStore.Save(_settings);_skyline.ShowNode(_currentAiNode,v);
            }),true));
            AddChannel(body,false);
            AddChannel(body,true);
            body.Children.Add(CreateBaseSettingRow("!",Colors.OrangeRed,"允许 AI 修改 CareyAI 固定出口",CreateIosToggle(_settings.AgentAllowAiNodeChange,delegate(bool v){
                _settings=SettingsStore.Load();_settings.AgentAllowAiNodeChange=v;SettingsStore.Save(_settings);
            }),true));
            var tools=new WrapPanel{Margin=new Thickness(8)};
            tools.Children.Add(AgentButton("复制本机 MCP JSON",delegate{
                Clipboard.SetText(AgentJson.Snippet(Path.Combine(AppPaths.BaseDir,"careyclash-cli.exe")));
            }));
            tools.Children.Add(AgentButton("审计与快照回滚",AuditDialog));body.Children.Add(tools);
        }
        void AddChannel(StackPanel body,bool remote)
        {
            string channel=remote?"remote":"local";
            bool on=remote?_settings.AgentRemoteEnabled:_settings.AgentLocalEnabled;
            string[] values={"read_only","proxy_control","admin"};
            body.Children.Add(CreateBaseSettingRow(remote?"云":"本",ColIosBlue,remote?"Tailscale 远程 HTTP MCP":"本机 CLI / stdio MCP",
                CreateIosToggle(on,v=>ChangeGrant(remote,v,"read_only",0)),true));
            var section=new StackPanel{Margin=new Thickness(12,5,12,8)};
            var tier=new ComboBox{ItemsSource=new[]{"只读排障","日常托管","管理员"},SelectedIndex=Array.IndexOf(values,_settings.Permission(remote)),FontSize=12,Padding=new Thickness(6,4,6,4)};
            section.Children.Add(tier);
            var until=remote?_settings.AgentRemoteLeaseExpiresAt:_settings.AgentLocalLeaseExpiresAt;
            DateTime date;
            section.Children.Add(new TextBlock{Text=!on?"已关闭 · 授权后开启":_settings.Expired(remote)?"授权已过期，当前只读":
                DateTime.TryParse(until,out date)?"到期时间  "+date.ToLocalTime().ToString("MM-dd HH:mm"):"当前常驻",FontSize=11,Margin=new Thickness(2,5,0,2),Foreground=new SolidColorBrush(ColTextSub)});
            var grants=new WrapPanel();
            foreach(int minutes in new[]{30,120,0,-1}){
                grants.Children.Add(AgentButton(minutes==30?"授权 30 分钟":minutes==120?"授权 2 小时":minutes==0?"常驻":"立即收回",
                    delegate{ChangeGrant(remote,minutes>=0,minutes<0?"read_only":values[tier.SelectedIndex],Math.Max(0,minutes));}));
            }
            section.Children.Add(grants);
            var mask=new TextBlock{Text=remote?"Tailscale · 29093/mcp    ••••••••":"本机凭据    ••••••••",TextWrapping=TextWrapping.Wrap,FontSize=11,Foreground=new SolidColorBrush(ColTextSub)};
            section.Children.Add(mask);
            Action<Map> update=d=>mask.Text=(remote?d.Get("endpoint"):"本机凭据")+"    ••••"+d.Get("value").Substring(60);
            if(on)section.Loaded+=delegate{
                RunBackground(delegate{try{var d=DesktopRequest("token",new{channel});InvokeUi(delegate{update(d);});}catch{}});
            };
            var keys=new WrapPanel();
            keys.Children.Add(AgentButton("复制令牌",delegate{var d=DesktopRequest("token",new{channel});update(d);Clipboard.SetText(d.Get("value"));}));
            keys.Children.Add(AgentButton("轮换令牌",delegate{update(DesktopRequest("rotate",new{channel}));}));
            if(remote)keys.Children.Add(AgentButton("复制远程 MCP JSON",delegate{
                var d=DesktopRequest("token",new{channel});
                Clipboard.SetText(AgentJson.Encode(new{mcpServers=new{careyclash=new{type="http",url=d.Get("endpoint"),headers=new{Authorization="Bearer "+d.Get("value")}}}}));
            }));
            section.Children.Add(keys);body.Children.Add(section);
        }
        void AuditDialog()
        {
            _modalOpen=true;
            try{
                var items=DesktopRequest("audit",new{action="snapshot-list"});
                var audit=DesktopRequest("audit",new{action="audit-list"});
                var dialog=new Window{Owner=this,Title="操作审计与快照",Width=560,Height=490,WindowStartupLocation=WindowStartupLocation.CenterOwner,
                    Background=new SolidColorBrush(ColBg),ShowInTaskbar=false};
                var panel=new DockPanel{Margin=new Thickness(16)};dialog.Content=panel;
                var row=new StackPanel{Orientation=Orientation.Horizontal,Margin=new Thickness(0,0,0,12)};
                var list=new ComboBox{ItemsSource=(System.Collections.IEnumerable)items["snapshots"],Width=305,SelectedIndex=0};
                row.Children.Add(list);row.Children.Add(AgentButton("恢复所选快照",delegate{
                    if(list.SelectedItem==null || MessageBox.Show(dialog,"恢复代理配置与节点选择？当前配置将另存为快照。","确认回滚",MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
                    DesktopRequest("audit",new{action="rollback-apply",snapshot=list.SelectedItem});_settings=SettingsStore.Load();dialog.Close();
                }));DockPanel.SetDock(row,Dock.Top);panel.Children.Add(row);
                var lines=((System.Collections.IEnumerable)audit["events"]).OfType<Map>().Select(e=>e.Get("time")+"   "+e.Get("source")+"   "+e.Get("action")+"   "+e.Get("outcome")+"\n"+e.Get("snapshotId"));
                panel.Children.Add(new TextBox{Text=String.Join("\n\n",lines),IsReadOnly=true,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,TextWrapping=TextWrapping.Wrap});
                dialog.ShowDialog();
            }finally{_modalOpen=false;}
        }
        void DownloadUpgrade(Map release,string repo,string version)
        {
            try{
                string edition=AppSettings.IsPrivateEdition?"Private":"OpenSource";
                string name="CareyClash_"+edition+"_v"+version+"_Setup.exe";
                var asset=((System.Collections.IEnumerable)release["assets"]).OfType<Map>().Single(x=>x.Get("name")==name);
                string digest=asset.Get("digest"),url=asset.Get("browser_download_url");
                if(!url.StartsWith("https://github.com/"+repo+"/releases/download/",StringComparison.OrdinalIgnoreCase) ||
                   !System.Text.RegularExpressions.Regex.IsMatch(digest,@"\Asha256:[a-fA-F0-9]{64}\z"))throw new IOException();
                string dir=Path.Combine(Path.GetTempPath(),"CareyClash-"+Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(dir);
                string path=Path.Combine(dir,name);
                using(var client=new WebClient())client.DownloadFile(url,path);
                using(var handle=File.Open(path,FileMode.Open,FileAccess.Read,FileShare.Read)){
                    if(!String.Equals("sha256:"+UpgradeHandoff.Hash(path),digest,StringComparison.OrdinalIgnoreCase))throw new IOException();
                    Process.Start(new ProcessStartInfo(path,"--silent-upgrade --preserve-core"){UseShellExecute=true,Verb="runas"});
                }
            }catch{
                InvokeUi(delegate{ShowModalInfo("无法校验或启动本次升级，已保留当前版本。请在发布页核对安装包。");Process.Start("https://github.com/"+repo+"/releases");});
            }
        }
    }
}
