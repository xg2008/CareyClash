using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Numerics;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Service
{
    // RFC 7748, base point u=9. Used only for local device public key generation.
    internal sealed class WarpManager : IDisposable
    {
        static readonly BigInteger P=(BigInteger.One<<255)-19;
        static BigInteger Mod(BigInteger a){return (a%P+P)%P;}
        static void Swap(int bit,ref BigInteger a,ref BigInteger b)
        {
            BigInteger t=(a-b)*bit;a-=t;b+=t;
        }
        internal static byte[] PublicKey(byte[] secret)
        {
            if(secret.Length!=32)throw new ArgumentException();
            byte[] scalar=(byte[])secret.Clone();
            scalar[0]&=248;scalar[31]=(byte)((scalar[31]&127)|64);
            BigInteger x=1,z=0,u=9,v=1;
            int last=0;
            for(int i=254;i>=0;i--){
                int bit=(scalar[i/8]>>(i%8))&1;
                Swap(last^bit,ref x,ref u);Swap(last^bit,ref z,ref v);last=bit;
                BigInteger a=Mod(x+z),b=Mod(x-z),aa=Mod(a*a),bb=Mod(b*b),e=Mod(aa-bb);
                BigInteger da=Mod((u-v)*a),cb=Mod((u+v)*b);
                u=Mod((da+cb)*(da+cb));v=Mod(9*(da-cb)*(da-cb));
                x=Mod(aa*bb);z=Mod(e*(aa+121665*e));
            }
            Swap(last,ref x,ref u);Swap(last,ref z,ref v);
            byte[] result=Mod(x*BigInteger.ModPow(z,P-2,P)).ToByteArray();
            Array.Resize(ref result,32);Array.Clear(scalar,0,32);return result;
        }
        internal static WarpCredentials Registration(Map body,string key,string pub)
        {
            var cfg=body.Child("config");
            var peer=((System.Collections.IEnumerable)cfg["peers"]).OfType<Map>().First();
            var addr=cfg.Child("interface").Child("addresses");
            var c=new WarpCredentials{deviceId=body.Get("id"),privateKey=key,publicKey=pub,peerPublicKey=peer.Get("public_key"),
                ipv4=IPAddress.Parse(addr.Get("v4").Split('/')[0]).ToString(),ipv6=addr.Get("v6").Split('/')[0],
                reserved=Convert.FromBase64String(cfg.Get("client_id")),endpoint=peer.Child("endpoint").Get("host",WarpConfig.DefaultEndpoint),
                registeredAt=DateTime.UtcNow.ToString("o")};
            if(String.IsNullOrEmpty(c.deviceId))throw new InvalidDataException();
            WarpConfig.Outbound(new AppSettings(),c);
            return c;
        }
        internal static void Register()
        {
            if(File.Exists(WarpConfig.Credentials))return;
            byte[] key=new byte[32];using(var rng=RandomNumberGenerator.Create())rng.GetBytes(key);
            string pub=Convert.ToBase64String(PublicKey(key));
            var req=(HttpWebRequest)WebRequest.Create("https://api.cloudflareclient.com/v0a2158/reg");
            req.Proxy=null;req.Method="POST";req.Timeout=req.ReadWriteTimeout=10000;req.AllowAutoRedirect=false;
            req.ContentType="application/json";req.UserAgent="CareyClash/"+AppSettings.AppVersion;
            byte[] payload=Encoding.UTF8.GetBytes(AgentJson.Encode(new{key=pub,install_id="",fcm_token="",tos=DateTime.UtcNow.ToString("o"),
                type="Windows",model="PC",locale="zh_CN",warp_enabled=true}));
            req.ContentLength=payload.Length;
            using(var stream=req.GetRequestStream())stream.Write(payload,0,payload.Length);
            using(var response=req.GetResponse())
            using(var reader=new StreamReader(response.GetResponseStream())){
                var c=Registration(AgentJson.Parse(reader.ReadToEnd()),Convert.ToBase64String(key),pub);
                WarpConfig.WritePrivate(WarpConfig.Credentials,AgentJson.Encode(c));
            }
        }
        Process usque;
        static bool Configured {get{return File.Exists(Path.Combine(WarpConfig.MasqueDir,"config.json"));}}
        public object Status(AppSettings s)
        {
            return new{ok=true,enabled=s.WarpEmergencyEnabled,mode=s.WarpMode,endpoint=AgentJson.Safe(s.WarpEndpoint),
                registered=File.Exists(WarpConfig.Credentials),masqueBinaryPresent=File.Exists(WarpConfig.Binary),
                masqueConfigured=Configured,masqueRunning=usque!=null&&!usque.HasExited,aiIsolated=true,
                hint=File.Exists(WarpConfig.Binary)&&Configured?"":@"可用内置 WireGuard。MASQUE 需 core\usque.exe 和 security\usque\config.json"};
        }
        public static string Validate(AppSettings s)
        {
            if(s.WarpMode!="masque"&&s.WarpMode!="wireguard"||!WarpConfig.ValidEndpoint(s.WarpEndpoint))return "invalid_warp_options";
            if(!s.WarpEmergencyEnabled)return null;
            if(s.Mode!="rule")return "rule_mode_required";
            if(s.WarpMode=="wireguard")return File.Exists(WarpConfig.Credentials)?null:"registration_required";
            return !File.Exists(WarpConfig.Binary)?"masque_binary_missing":!Configured?"masque_config_missing":null;
        }
        public void Sync(AppSettings s)
        {
            if(!s.WarpEmergencyEnabled||s.WarpMode!="masque"){Dispose();return;}
            if(usque!=null&&!usque.HasExited)return;
            if(Validate(s)!=null)throw new InvalidOperationException();
            var acl=new DirectorySecurity();acl.SetAccessRuleProtection(true,false);
            foreach(string sid in WarpConfig.Allowed)acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid),FileSystemRights.FullControl,
                InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
            Directory.SetAccessControl(WarpConfig.MasqueDir,acl);
            File.SetAccessControl(Path.Combine(WarpConfig.MasqueDir,"config.json"),WarpConfig.PrivateAcl());
            // Refuse an occupied port, and require a SOCKS5 handshake before routing downloads.
            var check=new TcpListener(IPAddress.Loopback,29094);check.Start();check.Stop();
            usque=Process.Start(new ProcessStartInfo(WarpConfig.Binary,"socks -b 127.0.0.1 -p 29094"){
                WorkingDirectory=WarpConfig.MasqueDir,UseShellExecute=false,CreateNoWindow=true});
            for(int i=0;i<30&&!usque.HasExited;i++){
                Thread.Sleep(100);
                try{
                    using(var c=new TcpClient()){
                        var ar=c.BeginConnect(IPAddress.Loopback,29094,null,null);
                        if(!ar.AsyncWaitHandle.WaitOne(120))continue;
                        c.EndConnect(ar);c.ReceiveTimeout=500;
                        var stream=c.GetStream();stream.Write(new byte[]{5,1,0},0,3);
                        if(stream.ReadByte()==5&&stream.ReadByte()==0&&!usque.HasExited)return;
                    }
                }catch(SocketException){}
            }
            Dispose();throw new IOException();
        }
        public void Dispose()
        {
            if(usque==null)return;
            try{if(!usque.HasExited){usque.Kill();usque.WaitForExit(1500);}}catch{}
            usque.Dispose();usque=null;
        }
    }
    public partial class CareyClashDaemon
    {
        readonly WarpManager warp=new WarpManager();
        object WarpCall(AppSettings s,string op,Map a,string source,bool dry)
        {
            if(op=="status")return warp.Status(s);
            if(op=="test"){
                int delay=s.WarpEmergencyEnabled?TestSingleDelay(s,WarpConfig.Name,"https://www.cloudflare.com/cdn-cgi/trace"):-1;
                return new{ok=delay>0,enabled=s.WarpEmergencyEnabled,delayMs=delay,warp=warp.Status(s)};
            }
            if(op=="register"){
                if(dry)return new{ok=true,dryRun=true,diffSummary="register",wouldReload=false};
                WarpManager.Register();Audit(source,"warp_register",null,"ok");return warp.Status(s);
            }
            var next=SettingsStore.Load();
            next.WarpEmergencyEnabled=op=="enable";
            next.WarpMode=a.Get("mode",s.WarpMode);next.WarpEndpoint=a.Get("endpoint",s.WarpEndpoint);
            string error=WarpManager.Validate(next);
            if(error=="invalid_warp_options")return AgentJson.Fail(error);
            if(dry)return new{ok=true,dryRun=true,diffSummary="warp "+op,wouldReload=true,requires=error};
            if(error!=null)return AgentJson.Fail(error);
            var old=Snapshot(s,"warp_"+op);
            Interlocked.Increment(ref revision);
            try{
                if(next.WarpEmergencyEnabled&&next.WarpMode=="masque")warp.Sync(next);
                ConfigBuilder.RebuildFromSaved(next);
                SettingsStore.Save(next);
                if(old.running){
                    ReloadFile(next);
                    RestoreSelections(next,old.activeAi,next.WarpEmergencyEnabled?WarpConfig.Name:next.DefaultDownloadNode,old.activeRelay);
                    if(Current(next,next.AiGroupName)!=old.activeAi||FetchGroupNodes(next,next.AiGroupName).Contains(WarpConfig.Name)||
                        (next.WarpEmergencyEnabled&&Current(next,next.PrimaryGroupName)!=WarpConfig.Name))throw new InvalidDataException();
                }
                warp.Sync(next);Audit(source,"warp_"+op,old.id,"ok");
                return new{ok=true,snapshotId=old.id,canUndo=true,warp=warp.Status(next)};
            }catch{Recover(source,old.id);return AgentJson.Fail("warp_apply_failed");}
        }
    }
}
