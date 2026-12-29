using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Service
{
    public partial class CareyClashDaemon
    {
        const int RemotePort=29093, MaxBody=262144;
        readonly List<TcpListener> remoteSockets=new List<TcpListener>();
        readonly Dictionary<string,DateTime> sessions=new Dictionary<string,DateTime>();
        readonly Semaphore slots=new Semaphore(12,12);
        string boundTail=null;
        Timer agentTimer;
        static string Credential(string kind,bool rotate=false)
        {
            string path=kind=="remote"?Path.Combine(AppPaths.BaseDir,"security","mcp-token"):
                kind=="desktop"?Path.Combine(AppPaths.BaseDir,"desktop-key"):Path.Combine(AppPaths.DataDir,"agent-token");
            if(!rotate&&File.Exists(path)){
                string existing=File.ReadAllText(path).Trim();
                if(Regex.IsMatch(existing,@"\A[a-f0-9]{64}\z"))return existing;
                throw new IOException();
            }
            if(kind=="desktop")throw new IOException("Missing desktop key");
            var bytes=new byte[32];
            using(var rng=RandomNumberGenerator.Create())rng.GetBytes(bytes);
            string value=BitConverter.ToString(bytes).Replace("-","").ToLowerInvariant();
            string tmp=path+"."+Guid.NewGuid().ToString("N");
            if(kind=="remote"){
                var acl=new DirectorySecurity();acl.SetAccessRuleProtection(true,false);
                foreach(string sid in new[]{"S-1-5-18","S-1-5-32-544"})
                    acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid),FileSystemRights.FullControl,
                        InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
                string dir=Path.GetDirectoryName(path);
                Directory.CreateDirectory(dir,acl);
                Directory.SetAccessControl(dir,acl);
            }
            File.WriteAllText(tmp,value);
            if(File.Exists(path))File.Replace(tmp,path,null);else File.Move(tmp,path);
            return value;
        }
        static bool Authorized(string auth,string kind)
        {
            return auth!=null && auth.StartsWith("Bearer ",StringComparison.Ordinal) &&
                ConstantTimeEquals(auth.Substring(7),Credential(kind));
        }
        bool LocalAgent(HttpListenerContext ctx,string path)
        {
            var req=ctx.Request;
            if(!path.StartsWith("/agent/") && path!="/prepare_upgrade")return false;
            try{
                if(req.HttpMethod!="POST" || !req.RemoteEndPoint.Address.Equals(IPAddress.Loopback) ||
                    req.Headers["Origin"]!=null || req.ContentLength64<0 || req.ContentLength64>MaxBody){
                    WriteJson(ctx.Response,403,"{}");return true;
                }
                bool rpc=path=="/agent/rpc";
                string text;
                using(var reader=new StreamReader(req.InputStream,Encoding.UTF8))text=reader.ReadToEnd();
                object result;
                if(rpc && !SettingsStore.Load().AgentLocalEnabled){
                    WriteJson(ctx.Response,200,AgentJson.Encode(AgentJson.Fail("agent_disabled")));return true;
                }
                if(!Authorized(req.Headers["Authorization"],rpc?"local":"desktop")){
                    WriteJson(ctx.Response,401,"{}");return true;
                }
                var body=text==""?new Map():AgentJson.Parse(text);
                ctx.Response.Headers["Cache-Control"]="no-store";
                if(rpc)result=AgentCall("local",body.Get("tool"),body.Child("arguments"));
                else lock(agentGate){
                    if(path=="/prepare_upgrade")result=PrepareUpgrade();
                    else if(path=="/agent/audit")result=AgentCall("desktop","careyclash_audit",body);
                    else if(path=="/agent/lease"){
                        var s=SettingsStore.Load();
                        bool remote=body.Get("channel")=="remote";
                        string p=body.Get("permission");
                        if(p!="admin"&&p!="proxy_control"&&p!="read_only")throw new ArgumentException();
                        int minutes=int.Parse(body.Get("minutes","0"));
                        if(minutes!=0&&minutes!=30&&minutes!=120)throw new ArgumentException();
                        string until=minutes==0?"":DateTime.UtcNow.AddMinutes(minutes).ToString("o");
                        if(remote){s.AgentRemoteEnabled=(bool)body["enabled"];s.AgentRemotePermission=p;s.AgentRemoteLeaseExpiresAt=until;}
                        else{s.AgentLocalEnabled=(bool)body["enabled"];s.AgentLocalPermission=p;s.AgentLocalLeaseExpiresAt=until;}
                        if(body.ContainsKey("allowAi"))s.AgentAllowAiNodeChange=(bool)body["allowAi"];
                        SettingsStore.Save(s);
                        try{SyncAgent();}
                        catch{
                            if(remote)s.AgentRemoteEnabled=false;else s.AgentLocalEnabled=false;
                            SettingsStore.Save(s);
                            throw;
                        }
                        result=new{ok=true};
                    }
                    else if(path=="/agent/token"||path=="/agent/rotate"){
                        string kind=body.Get("channel")=="remote"?"remote":"local";
                        bool rotate=path=="/agent/rotate";
                        string key=Credential(kind,rotate);
                        if(rotate&&kind=="remote")sessions.Clear();
                        string ip=FindTailscaleIpv4();
                        result=new{ok=true,value=key,endpoint="http://"+(ip==""?"127.0.0.1":ip)+":"+RemotePort+"/mcp"};
                    }
                    else result=AgentJson.Fail("unknown_endpoint");
                }
                WriteJson(ctx.Response,200,AgentJson.Encode(result));
            }catch{try{WriteJson(ctx.Response,400,"{}");}catch{}}
            return true;
        }

        static void Firewall(bool enable)
        {
            string script=Path.Combine(AppPaths.ScriptsDir,"killswitch_fw.ps1");
            var psi=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe"),
                "-NoProfile -ExecutionPolicy Bypass -File \""+script+"\" -Action "+(enable?"mcp-enable":"mcp-disable"))
                {UseShellExecute=false,CreateNoWindow=true};
            using(var p=Process.Start(psi))if(!p.WaitForExit(15000)||p.ExitCode!=0)throw new IOException("Firewall update failed");
        }
        void SyncAgent()
        {
            lock(agentGate){
                if(_stopping)return;
                var s=SettingsStore.Load();
                if(s.AgentLocalEnabled)Credential("local");
                string tail=FindTailscaleIpv4();
                if(!s.AgentRemoteEnabled){
                    if(boundTail!=null){CloseRemote();Firewall(false);}
                    return;
                }
                if(boundTail==tail)return;
                CloseRemote();
                Credential("remote");Firewall(true);
                try{
                    BindRemote(IPAddress.Loopback);
                    if(tail!="")BindRemote(IPAddress.Parse(tail));
                    boundTail=tail;
                }catch{CloseRemote();throw;}
            }
        }
        void CloseRemote()
        {
            lock(agentGate){
                foreach(var server in remoteSockets)server.Stop();
                remoteSockets.Clear();sessions.Clear();boundTail=null;
            }
        }
        static bool Allowed(IPAddress host,IPAddress peer,string verified)
        {
            return host.Equals(IPAddress.Loopback)?peer.Equals(IPAddress.Loopback):
                IsTailscaleIpv4(host) && host.ToString()==verified && IsTailscaleIpv4(peer);
        }
        [System.Runtime.InteropServices.DllImport("kernel32.dll",SetLastError=true)]
        static extern bool SetHandleInformation(IntPtr handle,uint mask,uint flags);
        internal static void PreventInheritance(Socket socket)
        {
            // Framework Process.Start with redirected logs inherits Windows handles.
            // A preserved core must not keep the previous daemon's listening port open.
            if(!SetHandleInformation(socket.Handle,1,0))throw new System.ComponentModel.Win32Exception();
        }
        void BindRemote(IPAddress host)
        {
            if(!Allowed(host,host,FindTailscaleIpv4()))throw new ArgumentException();
            var server=new TcpListener(host,RemotePort);
            PreventInheritance(server.Server);
            server.ExclusiveAddressUse=true;server.Start(16);
            remoteSockets.Add(server);
            var thread=new Thread(delegate(){
                while(!_stopping){
                    TcpClient client;
                    try{client=server.AcceptTcpClient();}catch{break;}
                    try{PreventInheritance(client.Client);}catch{client.Close();continue;}
                    if(!slots.WaitOne(0)){client.Close();continue;}
                    ThreadPool.QueueUserWorkItem(delegate(object state){
                        using(var c=(TcpClient)state)try{
                            Serve(c);
                            // Let clients that received Content-Length close first. This avoids
                            // retaining the exclusive listener port in TIME_WAIT across upgrades.
                            c.ReceiveTimeout=400;
                            c.GetStream().ReadByte();
                        }catch{}finally{slots.Release();}
                    },client);
                }
            }){IsBackground=true};
            thread.Start();
        }
        static void Reply(Stream stream,int status,string body,string session="")
        {
            byte[] bytes=Encoding.UTF8.GetBytes(body);
            string headers="HTTP/1.1 "+status+" "+(status==200?"OK":status==202?"Accepted":"Error")+
                "\r\nConnection: close\r\nCache-Control: no-store\r\nContent-Type: application/json; charset=utf-8\r\n"+
                (session==""?"":"Mcp-Session-Id: "+session+"\r\n")+"Content-Length: "+bytes.Length+"\r\n\r\n";
            byte[] head=Encoding.ASCII.GetBytes(headers);
            stream.Write(head,0,head.Length);stream.Write(bytes,0,bytes.Length);
        }
        void Serve(TcpClient c)
        {
            c.ReceiveTimeout=c.SendTimeout=5000;
            var host=(IPEndPoint)c.Client.LocalEndPoint;
            var peer=(IPEndPoint)c.Client.RemoteEndPoint;
            var stream=c.GetStream();
            if(!Allowed(host.Address,peer.Address,FindTailscaleIpv4())){Reply(stream,403,"{}");return;}
            var header=new StringBuilder();
            var clock=Stopwatch.StartNew();
            while(true){
                int ch=stream.ReadByte();
                if(ch<0 || header.Length>=16384 || clock.ElapsedMilliseconds>7000)return;
                header.Append((char)ch);
                if(ch==10 && header.Length>=4 && header.ToString(header.Length-4,4)=="\r\n\r\n")break;
            }
            string[] lines=header.ToString().Split(new[]{"\r\n"},StringSplitOptions.RemoveEmptyEntries);
            var h=new Map(StringComparer.OrdinalIgnoreCase);
            for(int i=1;i<lines.Length;i++){
                int colon=lines[i].IndexOf(':');
                if(colon<1)return;
                h.Add(lines[i].Substring(0,colon).Trim(),lines[i].Substring(colon+1).Trim());
            }
            if(h.Get("Host")!=host.ToString() || h.ContainsKey("Origin") || h.ContainsKey("Transfer-Encoding")){Reply(stream,403,"{}");return;}
            bool health=lines[0]=="GET /health HTTP/1.1";
            if(!health && lines[0]!="POST /mcp HTTP/1.1"){Reply(stream,404,"{}");return;}
            int length=0;
            if(!health && (!Int32.TryParse(h.Get("Content-Length"),out length)||length<1||length>MaxBody||
                !h.Get("Content-Type").Split(';')[0].Trim().Equals("application/json",StringComparison.OrdinalIgnoreCase))){Reply(stream,400,"{}");return;}
            if(h.Get("Expect").ToLowerInvariant()=="100-continue"){
                byte[] ack=Encoding.ASCII.GetBytes("HTTP/1.1 100 Continue\r\n\r\n");stream.Write(ack,0,ack.Length);
            }
            byte[] body=new byte[length];
            for(int i=0;i<length;){
                int n=stream.Read(body,i,length-i);if(n==0||clock.ElapsedMilliseconds>12000)return;i+=n;
            }
            string json=Encoding.UTF8.GetString(body),session=h.Get("Mcp-Session-Id");
            lock(agentGate){
                var s=SettingsStore.Load();
                if(_stopping||!s.AgentRemoteEnabled||!Authorized(h.Get("Authorization"),"remote")){Reply(stream,401,"{}");return;}
                if(health){Reply(stream,200,AgentJson.Encode(new{ok=true,version=AppSettings.AppVersion,transport="streamable-http",permission=s.Permission(true),leaseExpiresAt=AgentJson.Safe(s.AgentRemoteLeaseExpiresAt)}));return;}
                Map msg;
                try{msg=AgentJson.Parse(json);}catch{Reply(stream,400,Mcp.Dispatch(json,null));return;}
                if(msg==null){Reply(stream,400,"{}");return;}
                if(msg.Get("method")=="initialize"){
                    if(sessions.Count>=128){
                        var expired=new List<string>();
                        foreach(var item in sessions)if(item.Value<DateTime.UtcNow)expired.Add(item.Key);
                        foreach(string key in expired)sessions.Remove(key);
                        if(sessions.Count>=128){Reply(stream,429,"{}");return;}
                    }
                    session=Guid.NewGuid().ToString("N");
                }
                else if(!sessions.ContainsKey(session) || sessions[session]<DateTime.UtcNow){Reply(stream,404,"{}");return;}
                sessions[session]=DateTime.UtcNow.AddMinutes(60);
            }
            string reply=Mcp.Dispatch(json,(name,args)=>AgentCall("remote",name,args));
            Reply(stream,reply==null?202:200,reply??"",session);
        }
    }
}
