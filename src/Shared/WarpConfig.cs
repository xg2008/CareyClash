using System;
using System.IO;
using System.Net;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;

namespace CareyClash.Shared
{
    public partial class AppSettings
    {
        public bool WarpEmergencyEnabled {get;set;}
        public string WarpMode {get;set;}
        public string WarpEndpoint {get;set;}
    }
    public sealed class PendingConfigConfirm
    {
        public bool active;
        public string snapshotId,startedAt,expiresAt,reason;
        public int remainingSec;
    }
    public sealed class WarpCredentials
    {
        public string deviceId,privateKey,publicKey,peerPublicKey,ipv4,ipv6,endpoint,registeredAt;
        public byte[] reserved;
    }
    public static class WarpConfig
    {
        public const string Name="CareyWarpEscape", DefaultEndpoint="engage.cloudflareclient.com:2408";
        public static string Credentials {get{return Path.Combine(AppPaths.BaseDir,"warp_credentials.json");}}
        public static string Binary {get{return Path.Combine(AppPaths.BaseDir,"core","usque.exe");}}
        public static string MasqueDir {get{return Path.Combine(AppPaths.BaseDir,"security","usque");}}
        public static readonly string[] Allowed={"S-1-5-18","S-1-5-32-544"};
        public static FileSecurity PrivateAcl()
        {
            var acl=new FileSecurity();acl.SetAccessRuleProtection(true,false);
            foreach(var sid in Allowed)acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid),FileSystemRights.FullControl,AccessControlType.Allow));
            return acl;
        }
        public static void WritePrivate(string path,string text)
        {
            using(var f=new FileStream(path,FileMode.CreateNew,FileSystemRights.Write,FileShare.None,4096,FileOptions.WriteThrough,PrivateAcl()))
            using(var writer=new StreamWriter(f,new UTF8Encoding(false)))writer.Write(text);
        }
        public static bool ValidEndpoint(string value)
        {
            var match=Regex.Match(value??"",@"\A([A-Za-z0-9][A-Za-z0-9.-]{0,252}):([1-9]\d{0,4})\z");
            return match.Success&&Uri.CheckHostName(match.Groups[1].Value)!=UriHostNameType.Unknown&&int.Parse(match.Groups[2].Value)<=65535;
        }
        public static string Outbound(AppSettings s,WarpCredentials c)
        {
            string header="  - name: \""+Name+"\"\n";
            if(s.WarpMode=="masque")return header+"    type: socks5\n    server: 127.0.0.1\n    port: 29094\n";
            if(s.WarpMode!="wireguard"||!ValidEndpoint(s.WarpEndpoint)||c==null||c.reserved==null||c.reserved.Length!=3||
                !Regex.IsMatch(c.privateKey??"",@"\A[A-Za-z0-9+/]{43}=\z")||!Regex.IsMatch(c.peerPublicKey??"",@"\A[A-Za-z0-9+/]{43}=\z"))
                throw new InvalidDataException("WARP credentials unavailable");
            var address=s.WarpEndpoint.Split(':');
            return header+"    type: wireguard\n    server: "+address[0]+"\n    port: "+address[1]+
                "\n    ip: "+IPAddress.Parse(c.ipv4)+"\n    private-key: "+c.privateKey+"\n    public-key: "+c.peerPublicKey+
                "\n    reserved: ["+String.Join(", ",c.reserved)+"]\n    mtu: 1280\n    udp: true\n";
        }
        public const string Marker="  # CareyClash: local WireGuard outbound";
        // Keep the key out of runtime_config, last_good, snapshots and desktop backups.
        public static string ForCore(string template)
        {
            string yaml=File.ReadAllText(template);
            if(!yaml.Contains(Marker))return template;
            if(yaml.IndexOf(Marker)!=yaml.LastIndexOf(Marker))throw new InvalidDataException();
            var c=AgentJson.Serializer.Deserialize<WarpCredentials>(File.ReadAllText(Credentials));
            var settings=new AppSettings{WarpEndpoint=Regex.Match(yaml,Regex.Escape(Marker)+@" (\S+)").Groups[1].Value};
            string target=Path.Combine(AppPaths.DataDir,"wg-"+Guid.NewGuid().ToString("N")+".yaml");
            WritePrivate(target,yaml.Replace(Marker+" "+settings.WarpEndpoint,Outbound(settings,c)));
            return target;
        }
        public static void Release(string used,string original)
        {
            if(used!=original)try{File.Delete(used);}catch{}
        }
    }
}
