using System;
using System.Collections.Generic;
using System.Globalization;
using System.Net;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Linq;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Shared
{
    public partial class AppSettings
    {
        public bool AgentLocalEnabled {get;set;}
        public string AgentLocalPermission {get;set;}
        public string AgentLocalLeaseExpiresAt {get;set;}
        public bool AgentRemoteEnabled {get;set;}
        public string AgentRemotePermission {get;set;}
        public string AgentRemoteLeaseExpiresAt {get;set;}
        public bool AgentAllowAiNodeChange {get;set;}
        public int AgentAutoRollbackSec {get;set;}
        public bool ShowCitySkyline {get;set;}
        public List<CustomAgentRule> CustomAgentRules {get;set;}

        void AgentDefaults()
        {
            AgentLocalPermission=AgentRemotePermission="read_only";
            AgentLocalLeaseExpiresAt=AgentRemoteLeaseExpiresAt="";
            AgentAutoRollbackSec=10;
            ShowCitySkyline=true;
            CustomAgentRules=new List<CustomAgentRule>();
        }

        public bool Expired(bool remote)
        {
            string lease=remote?AgentRemoteLeaseExpiresAt:AgentLocalLeaseExpiresAt;
            DateTimeOffset dt;
            return !String.IsNullOrEmpty(lease) && (!DateTimeOffset.TryParse(lease,CultureInfo.InvariantCulture,
                DateTimeStyles.AssumeUniversal,out dt) || dt<=DateTimeOffset.UtcNow);
        }

        public string Permission(bool remote)
        {
            string p=remote?AgentRemotePermission:AgentLocalPermission;
            return Expired(remote) || (p!="admin" && p!="proxy_control") ? "read_only" : p;
        }
    }

    public static class SkylineRegion
    {
        static readonly string[] Regions={
            "SG|新加坡|狮城|Singapore|🇸🇬","JP|日本|东京|大阪|Japan|Tokyo|Osaka|🇯🇵",
            "HK|香港|Hong *Kong|🇭🇰","TW|台湾|台北|臺灣|Taiwan|Taipei|🇹🇼",
            "US|美国|洛杉矶|圣何塞|纽约|Silicon|USA|United States|Los Angeles|New York|San Jose|🇺🇸",
            "GB|英国|伦敦|United Kingdom|London|🇬🇧|(?<![a-z])UK(?![a-z])",
            "DE|德国|法兰克福|欧洲|Germany|Frankfurt|Europe|🇩🇪","KR|韩国|首尔|Korea|Seoul|🇰🇷"};
        public static string FromNode(string name)
        {
            foreach(string r in Regions)
                if(Regex.IsMatch(name??"", "(?<![a-z])"+r.Substring(0,2)+"(?![a-z])"+r.Substring(2),
                    RegexOptions.IgnoreCase|RegexOptions.CultureInvariant)) return r.Substring(0,2);
            return "DIRECT";
        }
    }

    public sealed class CustomAgentRule
    {
        public string id=Guid.NewGuid().ToString("N"),matchType,value,target,note="",createdAt=DateTime.UtcNow.ToString("o");
        public bool enabled=true;
        static readonly string[] Reserved={"100.64.0.0/10","127.0.0.0/8","10.0.0.0/8","172.16.0.0/12","192.168.0.0/16"};
        static bool Network(string text,out uint addr,out int bits)
        {
            addr=0; bits=32;
            string[] parts=(text??"").Split('/');
            IPAddress ip;
            if(parts.Length>2 || !IPAddress.TryParse(parts[0],out ip) || ip.GetAddressBytes().Length!=4 ||
               ip.ToString()!=parts[0] || (parts.Length==2 && (!Int32.TryParse(parts[1],out bits)||bits<0||bits>32))) return false;
            foreach(byte b in ip.GetAddressBytes()) addr=(addr<<8)|b;
            return true;
        }
        public static bool Overlap(string a,string b)
        {
            uint x,y; int m,n;
            return Network(a,out x,out m) && Network(b,out y,out n) &&
                (Math.Min(m,n)==0 || ((x^y)>>(32-Math.Min(m,n)))==0);
        }
        public string Validate()
        {
            if(!new[]{"DIRECT","CareyAI","DOWNLOAD","REJECT"}.Contains(target) ||
               !new[]{"DOMAIN","DOMAIN-SUFFIX","DOMAIN-KEYWORD","PROCESS-NAME","IP-CIDR"}.Contains(matchType) ||
               String.IsNullOrEmpty(value) || value.Length>253 || !Regex.IsMatch(value,@"\A[\p{L}0-9_][\p{L}0-9._/-]*\z")) return "invalid_rule";
            uint addr; int bits;
            if(matchType=="IP-CIDR" ? !value.Contains("/") || !Network(value,out addr,out bits) : value.Contains("/"))return "invalid_rule";
            string v=value.ToLowerInvariant().TrimEnd('.');
            if(target!="DIRECT" && (Reserved.Any(c=>Overlap(c,v)) || v.Contains("tailscale") || v.Contains("t3coderelay.com") ||
                new[]{"local","localhost","ts.net","tailscale.com","tailscale.io","t3coderelay.com"}.Any(d=>
                    v==d || v.EndsWith("."+d) || (matchType=="DOMAIN-KEYWORD" && d.Contains(v)) ||
                    (matchType=="DOMAIN-SUFFIX" && d.EndsWith("."+v)))))return "sovereignty_protected";
            return null;
        }
    }

    public static class AgentJson
    {
        public static JavaScriptSerializer Serializer {get{return new JavaScriptSerializer{MaxJsonLength=16777216,RecursionLimit=48};}}
        public static string Encode(object value){return Serializer.Serialize(value);}
        public static Map Parse(string text){return Serializer.Deserialize<Map>(text);}
        public static string Get(this Map d,string key,string fallback="")
        {
            object value;
            return d!=null && d.TryGetValue(key,out value) && value!=null ? value.ToString():fallback;
        }
        public static Map Child(this Map d,string key)
        {
            object v;
            return (d!=null && d.TryGetValue(key,out v)? v as Map:null)??new Map();
        }
        public static object Fail(string code){return new {ok=false,error=new {code}};}
        // Apply to individual untrusted strings before serialization, never to JSON syntax.
        public static string Safe(string text)
        {
            if(String.IsNullOrEmpty(text))return "";
            if(Regex.IsMatch(text,@"(?i)(?:[a-z][a-z0-9+.-]{0,20}://|private[-_ ]?key|[A-Za-z0-9+/]{43}=|bearer|secret|password|passwd|uuid|token|authorization|[?&]\w+=|[0-9a-f]{32,}|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}|[\r\n])"))return "[redacted]";
            return text;
        }
        public static string Snippet(string exe)
        {
            return Encode(new {mcpServers=new {careyclash=new {command=exe,args=new[]{"mcp"}}}});
        }
    }
}
