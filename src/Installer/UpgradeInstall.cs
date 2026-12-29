using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Reflection;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.ServiceProcess;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Installer
{
    public partial class InstallerWindow
    {
        const string ServiceId="CareyClashService";
        static string Registered()
        {
            var path=Registry.GetValue(@"HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\"+ServiceId,"ImagePath",null) as string;
            return String.IsNullOrEmpty(path)?null:Path.GetDirectoryName(Environment.ExpandEnvironmentVariables(path.Trim('"')));
        }
        static bool Same(string a,string b)
        {
            return String.Equals(Path.GetFullPath(a).TrimEnd('\\'),Path.GetFullPath(b).TrimEnd('\\'),StringComparison.OrdinalIgnoreCase);
        }
        static string Field(Map d,string key,string fallback="")
        {
            return d.ContainsKey(key)?Convert.ToString(d[key]):fallback;
        }
        static Map ReadSettings(string dir)
        {
            string path=Path.Combine(dir,"data","settings.json");
            return File.Exists(path)?new JavaScriptSerializer().Deserialize<Map>(File.ReadAllText(path)):new Map();
        }
        static Map Request(string port,string path,string credential,bool post=false)
        {
            var req=(HttpWebRequest)WebRequest.Create("http://127.0.0.1:"+int.Parse(port)+path);
            req.Proxy=null;req.Timeout=req.ReadWriteTimeout=650;req.AllowAutoRedirect=false;
            if(post){req.Method="POST";req.ContentLength=0;}
            if(credential!="")req.Headers["Authorization"]="Bearer "+credential;
            using(var resp=req.GetResponse())
            using(var reader=new StreamReader(resp.GetResponseStream()))return new JavaScriptSerializer().Deserialize<Map>(reader.ReadToEnd());
        }
        static UpgradeHandoff Capture(string dir,bool preserve)
        {
            var s=ReadSettings(dir);
            string port=Field(s,"ServicePort","29091"),ctl=Field(s,"ControllerPort","29090"),secret=Field(s,"ControllerSecret");
            string data=Path.Combine(dir,"data"),core=Path.Combine(dir,"core","mihomo.exe");
            try{
                string key=Path.Combine(dir,"desktop-key");
                var res=Request(port,"/prepare_upgrade",File.Exists(key)?File.ReadAllText(key).Trim():"",true);
                var h=UpgradeHandoff.Read(data);
                if(Field(res,"ok")=="True" && h!=null){
                    h.preserveCore=preserve;h.Save(data);return h;
                }
            }catch{}
            // Older services always stop their child. Carry live selectors into the next startup.
            foreach(var p in Process.GetProcessesByName("mihomo")){
                try{
                    if(!Same(core,p.MainModule.FileName))continue;
                    Func<string,string> current=g=>{
                        try{return Field(Request(ctl,"/proxies/"+Uri.EscapeDataString(g),secret),"now");}catch{return "";}
                    };
                    var h=new UpgradeHandoff{preserveCore=false,mihomoPid=p.Id,mihomoSha256=UpgradeHandoff.Hash(core),
                        processStartUtc=p.StartTime.ToUniversalTime().ToString("o"),controllerPort=int.Parse(ctl),
                        tunActive=Field(s,"TunEnabled")=="True",systemProxyActive=Field(s,"DisableSystemProxy")=="False",
                        activeAiNode=current(Field(s,"AiGroupName","CareyAI")),activeDownloadNode=current(Field(s,"PrimaryGroupName","CareyProxy")),
                        activeRelayNode=current("CareyRelay")};
                    h.Save(data);return h;
                }catch(System.ComponentModel.Win32Exception){}
            }
            return null;
        }
        static bool Healthy(string dir)
        {
            var clock=Stopwatch.StartNew();
            while(clock.ElapsedMilliseconds<10000){
                try{
                    var s=ReadSettings(dir);
                    var status=Request(Field(s,"ServicePort","29091"),"/status","");
                    if(Field(status,"CoreRunning")=="True" &&
                        Field(Request(Field(s,"ControllerPort","29090"),"/version",Field(s,"ControllerSecret")),"version")!="")return true;
                }catch{}
                Thread.Sleep(125);
            }
            return false;
        }
        static void Stop(ServiceController svc)
        {
            svc.Refresh();
            if(svc.Status==ServiceControllerStatus.Stopped)return;
            if(svc.Status!=ServiceControllerStatus.StopPending)svc.Stop();
            svc.WaitForStatus(ServiceControllerStatus.Stopped,TimeSpan.FromSeconds(15));
        }
        static void DesktopKey(string dir)
        {
            string path=Path.Combine(dir,"desktop-key");
            if(File.Exists(path))return;
            var acl=new FileSecurity();acl.SetAccessRuleProtection(true,false);
            foreach(string sid in new[]{"S-1-5-18","S-1-5-32-544"})
                acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid),FileSystemRights.FullControl,AccessControlType.Allow));
            acl.AddAccessRule(new FileSystemAccessRule(WindowsIdentity.GetCurrent().User,FileSystemRights.Read,AccessControlType.Allow));
            var bytes=new byte[32];
            using(var random=RandomNumberGenerator.Create())random.GetBytes(bytes);
            using(var f=new FileStream(path,FileMode.CreateNew,FileSystemRights.Write,FileShare.None,4096,FileOptions.None,acl))
            using(var w=new StreamWriter(f))w.Write(BitConverter.ToString(bytes).Replace("-","").ToLowerInvariant());
        }
        static void RegisterPath(string dir)
        {
            string value=Environment.GetEnvironmentVariable("Path",EnvironmentVariableTarget.User)??"";
            if(!value.Split(';').Contains(dir,StringComparer.OrdinalIgnoreCase))
                Environment.SetEnvironmentVariable("Path",(value.TrimEnd(';')+";"+dir).TrimStart(';'),EnvironmentVariableTarget.User);
        }
        static void Swap(string stage,string dir,List<string> changes)
        {
            foreach(string source in Directory.GetFiles(stage,"*",SearchOption.AllDirectories)){
                string rel=source.Substring(stage.Length+1);
                string dest=Path.Combine(dir,rel);
                if(File.Exists(dest) && (rel.StartsWith(@"data\",StringComparison.OrdinalIgnoreCase) ||
                    UpgradeHandoff.Hash(source)==UpgradeHandoff.Hash(dest)))continue;
                Directory.CreateDirectory(Path.GetDirectoryName(dest));
                if(File.Exists(dest)){
                    File.Delete(dest+".old");
                    File.Replace(source,dest,dest+".old");
                }else{
                    if(File.Exists(dest+".old"))throw new IOException("Unresolved previous backup");
                    File.Move(source,dest);
                }
                changes.Add(dest);
            }
        }
        static void Revert(List<string> changes)
        {
            for(int i=changes.Count-1;i>=0;i--){
                string path=changes[i];
                if(File.Exists(path+".old"))File.Replace(path+".old",path,null);
                else File.Delete(path);
            }
        }
        static void Install(string dir,bool preserve,bool service,bool addPath)
        {
            dir=Path.GetFullPath(dir).TrimEnd('\\');
            string registered=Registered();
            if(registered!=null && !Same(dir,registered))throw new IOException("请使用当前服务的安装目录。");
            Directory.CreateDirectory(dir);
            string stage=Path.Combine(dir,".stage-"+Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(stage);
            var changes=new List<string>();
            var svc=new ServiceController(ServiceId);
            bool running=registered!=null && svc.Status==ServiceControllerStatus.Running;
            bool started=false,stopped=false;
            UpgradeHandoff handoff=null;
            try{
                ExtractPayloadZip(stage);
                foreach(string exe in new[]{"CareyClash.exe","CareyClashService.exe","careyclash-cli.exe"}){
                    if(AssemblyName.GetAssemblyName(Path.Combine(stage,exe)).Version.ToString()!="1.0.5.0")throw new IOException("安装包版本不一致");
                }
                string core=Path.Combine(dir,"core","mihomo.exe");
                string hash=UpgradeHandoff.Hash(Path.Combine(stage,"core","mihomo.exe"));
                bool identical=File.Exists(core)&&hash==UpgradeHandoff.Hash(core);
                DesktopKey(dir);
                string data=Path.Combine(dir,"data");
                Directory.CreateDirectory(data);
                GrantDataDirUserWriteAccess(data);
                foreach(var p in Process.GetProcessesByName("CareyClash")){
                    try{if(Same(p.MainModule.FileName,Path.Combine(dir,"CareyClash.exe"))){p.Kill();p.WaitForExit(2000);}}
                    catch(System.ComponentModel.Win32Exception){}
                }
                if(running)handoff=Capture(dir,preserve&&identical);
                if(registered!=null){Stop(svc);stopped=true;}
                Swap(stage,dir,changes);
                if(registered!=null && (running||service)){
                    svc.Start();started=true;
                }else if(registered==null && service){
                    var psi=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe"),
                        "-NoProfile -ExecutionPolicy Bypass -File \""+Path.Combine(dir,"scripts","install_service.ps1")+"\" -Action install")
                        {UseShellExecute=false,CreateNoWindow=true};
                    using(var p=Process.Start(psi))if(!p.WaitForExit(30000)||p.ExitCode!=0)throw new IOException("服务安装失败");
                    started=true;
                }
                if(started&&!Healthy(dir))throw new IOException("服务或内核未通过 10 秒健康检查。");
            }catch{
                if(started)Stop(svc);
                if(stopped && handoff!=null && handoff.preserveCore){
                    // A failed adoption can leave an orphan. Never start an older daemon beside it.
                    try{
                        var p=Process.GetProcessById(handoff.mihomoPid);
                        if(handoff.Matches(p,Path.Combine(dir,"core","mihomo.exe"))){p.Kill();p.WaitForExit(2000);}
                    }catch(ArgumentException){}
                }
                Revert(changes);
                if(running&&stopped){
                    if(handoff!=null){handoff.preserveCore=false;handoff.Save(Path.Combine(dir,"data"));}
                    svc.Refresh();if(svc.Status==ServiceControllerStatus.Stopped)svc.Start();
                }
                throw;
            }finally{
                svc.Dispose();
                if(Same(Path.GetDirectoryName(stage),dir)&&Directory.Exists(stage))try{Directory.Delete(stage,true);}catch{}
            }
            if(addPath)RegisterPath(dir);
        }
        internal static int Silent(string[] args)
        {
            string dir=Registered();
            if(dir==null)return 2;
            try{
                Install(dir,args.Contains("--preserve-core"),true,args.Contains("--add-path"));
                RegisterUninstallEntry(dir,Path.Combine(dir,"CareyClash.exe"),Path.Combine(dir,"assets","careyclash.ico"));
                return 0;
            }catch{return 1;}
            finally{
                string exe=Path.Combine(dir,"CareyClash.exe");
                if(File.Exists(exe))Process.Start(new ProcessStartInfo(exe,"--upgraded"){WorkingDirectory=dir});
            }
        }
    }
}
