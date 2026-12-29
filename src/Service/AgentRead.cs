using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.IO;
using System.Net;
using System.Text.RegularExpressions;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Service
{
    public partial class CareyClashDaemon
    {
        static IEnumerable<Map> Rows(Map root,string key)
        {
            var rows=root.ContainsKey(key)?root[key] as IEnumerable:null;
            return rows==null?Enumerable.Empty<Map>():rows.OfType<Map>();
        }
        static Map Controller(AppSettings s,string path)
        {
            return AgentJson.Parse(LoopbackHttp("GET",s.ControllerPort,path,null,s.ControllerSecret,2000));
        }
        static IEnumerable<string> Tail(string path,int count)
        {
            if(!File.Exists(path))return new string[0];
            using(var f=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite)){
                if(f.Length>262144)f.Seek(-262144,SeekOrigin.End);
                using(var reader=new StreamReader(f))return reader.ReadToEnd().Split(new[]{'\r','\n'},StringSplitOptions.RemoveEmptyEntries)
                    .Reverse().Take(count).Select(AgentJson.Safe).ToArray();
            }
        }
        static string[] Rules(AppSettings s,out bool live)
        {
            live=false;
            try{
                var active=Rows(Controller(s,"/rules"),"rules").Select(r=>r.Get("type")+","+r.Get("payload")+","+r.Get("proxy")).ToArray();
                if(active.Length>0){live=true;return active;}
            }catch{}
            return ConfigBuilder.Policy(s).Split(new[]{'\n','\r'},StringSplitOptions.RemoveEmptyEntries)
                .Select(x=>x.TrimStart(' ','-')).ToArray();
        }
        static object Explain(AppSettings s,Map a)
        {
            string host=a.Get("host").ToLowerInvariant().TrimEnd('.'),ip=a.Get("ip",host),proc=a.Get("process");
            if(host==""&&ip==""&&proc=="")return AgentJson.Fail("missing_host");
            bool live;
            var rules=Rules(s,out live);
            var warnings=new List<string>();
            if(!live)warnings.Add("controller_unavailable");
            if(live && a.Get("ip")!=""){
                try{
                    foreach(var conn in Rows(Controller(s,"/connections"),"connections")){
                        var meta=conn.Child("metadata");
                        if(meta.Get("destinationIP")!=ip || (host!=""&&meta.Get("host")!=host) ||
                            (proc!=""&&meta.Get("process")!=proc) || (a.Get("port")!=""&&a.Get("port")!=meta.Get("destinationPort")))continue;
                        if(!conn.ContainsKey("chains") || !(conn["chains"] is IEnumerable))continue;
                        var chain=((IEnumerable)conn["chains"]).OfType<string>().Select(AgentJson.Safe).ToArray();
                        if(chain.Length>0)return new{ok=true,matchedRule=AgentJson.Safe(conn.Get("rule")+","+conn.Get("rulePayload")),
                            outbound=chain.Last(),resolvedNode=chain.First(),warnings};
                    }
                }catch{warnings.Add("connection_metadata_unavailable");}
            }
            if(s.Mode!="rule")warnings.Add("mode_override_"+s.Mode);
            foreach(string rule in rules){
                string[] parts=rule.Split(',');
                if(parts.Length<2)continue;
                string kind=parts[0].Replace("-","").ToUpperInvariant(),v=parts[1].ToLowerInvariant();
                bool match=false;
                switch(kind){
                    case "DOMAIN":match=host==v;break;
                    case "DOMAINSUFFIX":match=host==v || host.EndsWith("."+v);break;
                    case "DOMAINKEYWORD":match=host.Contains(v);break;
                    case "PROCESSNAME":match=String.Equals(proc,v,StringComparison.OrdinalIgnoreCase);break;
                    case "DSTPORT":match=a.Get("port")==v;break;
                    case "IPCIDR":case "IPCIDR6":match=CustomAgentRule.Overlap(ip,v) ||
                        (v=="fd7a:115c:a1e0::/48"&&ip.StartsWith("fd7a:115c:a1e0:",StringComparison.OrdinalIgnoreCase));break;
                    case "GEOIP":warnings.Add("geoip_requires_live_connection");break;
                    case "MATCH":match=true;break;
                }
                if(!match)continue;
                string outbound=parts.Length==2?parts[1]:parts[2];
                string node=outbound=="DIRECT"||outbound=="REJECT"?outbound:Current(s,outbound);
                return new{ok=true,matchedRule=AgentJson.Safe(rule),outbound=AgentJson.Safe(outbound),resolvedNode=AgentJson.Safe(node),warnings};
            }
            return AgentJson.Fail("unmatched");
        }
        static object Probe(string url)
        {
            Uri u;
            // Only fixed public connectivity checks. No redirects, user info, arbitrary ports or private destinations.
            if(!Uri.TryCreate(url,UriKind.Absolute,out u)||u.Scheme!="https"||!u.IsDefaultPort||u.UserInfo!=""||u.Query!=""||
                !new[]{"www.google.com","www.gstatic.com","www.cloudflare.com","cp.cloudflare.com","example.com","www.microsoft.com","www.youtube.com","claude.ai","chatgpt.com"}.Contains(u.Host))
                return AgentJson.Fail("probe_destination_denied");
            var req=(HttpWebRequest)WebRequest.Create(u);
            req.Proxy=null;req.Method="HEAD";req.Timeout=4000;req.AllowAutoRedirect=false;
            var timer=System.Diagnostics.Stopwatch.StartNew();
            using(var resp=(HttpWebResponse)req.GetResponse())return new {ok=true,status=(int)resp.StatusCode,latencyMs=timer.ElapsedMilliseconds};
        }
        object AgentRead(AppSettings s,string op,Map a)
        {
            int limit;
            if(!int.TryParse(a.Get("limit"),out limit))limit=30;
            limit=Math.Min(Math.Max(1,limit),200);
            switch(op){
                case "netwatch-snapshot":return Netwatch(s);
                case "traceroute":return Trace(a.Get("host","1.1.1.1"));
                case "ai-health":case "full-diagnose":
                    return Diagnose(s,op=="full-diagnose",a.ContainsKey("includeTraceroute")&&(bool)a["includeTraceroute"]);
                case "status":
                    string ai=AgentJson.Safe(Current(s,s.AiGroupName));
                    bool live;
                    var rules=Rules(s,out live);
                    return new {ok=true,version=AppSettings.AppVersion,platform="windows",pendingConfirm=Pending(),warp=warp.Status(s),netwatchAnomalyCount=anomalyCount,coreRunning=IsCoreProcessAlive(),
                        tunEnabled=s.TunEnabled,systemProxyEnabled=!s.DisableSystemProxy,mode=AgentJson.Safe(s.Mode),
                        activeAiNode=ai,activeRelayNode=AgentJson.Safe(Current(s,"CareyRelay")),activeDownloadNode=AgentJson.Safe(Current(s,s.PrimaryGroupName)),
                        aiExitIp=AgentJson.Safe(_aiExitIp),aiHealthy=_aiHealthy,aiIpDriftDetected=_aiIpDriftDetected,skylineRegion=SkylineRegion.FromNode(ai),
                        tailscaleDirectOk=live && rules.Any(x=>x.Contains(",100.64.0.0/10,DIRECT")) && rules.Any(x=>x.Contains(",t3coderelay.com,DIRECT")),
                        agentLocalEnabled=s.AgentLocalEnabled,agentLocalPermission=s.Permission(false),agentLocalLeaseExpiresAt=AgentJson.Safe(s.AgentLocalLeaseExpiresAt),
                        agentRemoteEnabled=s.AgentRemoteEnabled,agentRemotePermission=s.Permission(true),agentRemoteLeaseExpiresAt=AgentJson.Safe(s.AgentRemoteLeaseExpiresAt),
                        agentAllowAiNodeChange=s.AgentAllowAiNodeChange};
                case "list":
                    string group=a.Get("group",s.PrimaryGroupName);
                    if(group=="DOWNLOAD")group=s.PrimaryGroupName;
                    if(!new[]{s.PrimaryGroupName,s.AiGroupName,"CareyRelay"}.Contains(group))return AgentJson.Fail("invalid_group");
                    return new{ok=true,group=AgentJson.Safe(group),nodes=FetchGroupNodes(s,group).Select(AgentJson.Safe).ToArray()};
                case "explain":return Explain(s,a);
                case "rule-list":return new{ok=true,rules=s.CustomAgentRules.Where(r=>r!=null && r.Validate()==null &&
                    Regex.IsMatch(r.id??"",@"\A[a-f0-9]{32}\z")).Select(r=>new{r.id,r.matchType,value=AgentJson.Safe(r.value),r.target,
                        r.enabled,note=AgentJson.Safe(r.note),createdAt=AgentJson.Safe(r.createdAt)}).ToArray()};
                case "snapshot-list":return new{ok=true,snapshots=Snapshots()};
                case "audit-list":return new{ok=true,events=Tail(AuditFile,limit).Where(x=>x.StartsWith("{")).Select(AgentJson.Parse).ToArray()};
                case "logs":case "recent-failures":
                    var lines=Tail(AppPaths.CoreLogPath,2000).Concat(Tail(AppPaths.ServiceLogPath,200));
                    if(op!="logs")lines=lines.Where(x=>Regex.IsMatch(x,"(?i)error|fail|timeout|warn|denied|失败"));
                    return new{ok=true,lines=lines.Take(limit).ToArray()};
                case "connections":
                    return new{ok=true,connections=Rows(Controller(s,"/connections"),"connections").Take(limit).Select(c=>new{
                        host=AgentJson.Safe(c.Child("metadata").Get("host")),process=AgentJson.Safe(c.Child("metadata").Get("process")),
                        port=AgentJson.Safe(c.Child("metadata").Get("destinationPort")),rule=AgentJson.Safe(c.Get("rule"))}).ToArray()};
                case "dns-lookup":
                    string domain=a.Get("domain");
                    if(Uri.CheckHostName(domain)!=UriHostNameType.Dns || AgentJson.Safe(domain)!=domain)return AgentJson.Fail("invalid_domain");
                    return new {ok=true,addresses=Dns.GetHostAddresses(domain).Select(x=>x.ToString()).ToArray()};
                case "http-probe":return Probe(a.Get("url","https://www.gstatic.com/generate_204"));
                case "egress":return new {ok=true,aiExitIp=AgentJson.Safe(ProbeClaudeTraceIpViaProxy(s.MixedPort)),aiHealthy=_aiHealthy};
                default:return AgentJson.Fail("unknown_action");
            }
        }
    }
}
