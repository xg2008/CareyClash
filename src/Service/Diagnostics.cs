using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Service
{
    public partial class CareyClashDaemon
    {
        sealed class Connection
        {
            public string id,process,host,dstIp,dstPort,network,rule,channel;
            public long upBytes,downBytes,upRate,downRate,durationSec;
        }
        readonly Queue<object> bandwidth=new Queue<object>();
        Dictionary<string,Connection> previous=new Dictionary<string,Connection>();
        DateTime sampled;
        volatile int anomalyCount;
        object lastSample;
        static long Number(Map m,string key){long v;return long.TryParse(m.Get(key),out v)?Math.Max(0,v):0;}
        static readonly string[] Sensitive={"claude.ai","anthropic.com","openai.com","chatgpt.com","gemini.google.com","aistudio.google.com"};
        static bool SensitiveHost(string host)
        {
            string value=host.ToLowerInvariant().TrimEnd('.');
            return Sensitive.Any(d=>value==d||value.EndsWith("."+d,StringComparison.Ordinal));
        }
        object Aggregate(AppSettings s,Map source,Map traffic,DateTime now)
        {
            var flags=new HashSet<string>();
            double seconds=Math.Max(0.1,(now-sampled).TotalSeconds);
            var current=new Dictionary<string,Connection>();
            foreach(Map row in Rows(source,"connections")){
                var meta=row.Child("metadata");
                string id=row.Get("id");
                if(!ValidConnection(id)||id==s.ControllerSecret)continue;
                var chains=row.ContainsKey("chains")?row["chains"] as IEnumerable:null;
                string[] names=chains==null?new string[0]:chains.OfType<string>().ToArray();
                string channel=names.Contains("CareyAI")?"CareyAI":names.Contains(s.PrimaryGroupName)?"CareyProxy":names.LastOrDefault()??"";
                string process=meta.Get("process");
                if(String.IsNullOrWhiteSpace(process))process=meta.Get("processPath");
                process=process.Split('\\','/').Last();
                DateTimeOffset start;
                var c=new Connection{id=id,process=String.IsNullOrWhiteSpace(process)?"未知进程":AgentJson.Safe(process),
                    host=AgentJson.Safe(meta.Get("host")),dstIp=AgentJson.Safe(meta.Get("destinationIP")),dstPort=AgentJson.Safe(meta.Get("destinationPort")),
                    network=AgentJson.Safe(meta.Get("network")),rule=AgentJson.Safe(row.Get("rule")),channel=AgentJson.Safe(channel),
                    upBytes=Number(row,"upload"),downBytes=Number(row,"download"),
                    durationSec=DateTimeOffset.TryParse(row.Get("start"),out start)?Math.Max(0,(long)(now-start.UtcDateTime).TotalSeconds):0};
                Connection old;previous.TryGetValue(id,out old);
                if(seconds<=3){
                    c.upRate=(long)(Math.Max(0,c.upBytes-(old==null?0:old.upBytes))/seconds);
                    c.downRate=(long)(Math.Max(0,c.downBytes-(old==null?0:old.downBytes))/seconds);
                }
                if(SensitiveHost(c.host)&&(channel=="CareyProxy"||channel=="DIRECT"||channel==WarpConfig.Name))flags.Add("ai_domain_off_channel");
                current[id]=c;
            }
            if(s.AiIpGuardEnabled&&(_aiIpDriftDetected||!String.IsNullOrEmpty(s.LockedAiExitIp)&&!String.IsNullOrEmpty(_aiExitIp)&&_aiExitIp!="--"&&s.LockedAiExitIp!=_aiExitIp))
                flags.Add("exit_ip_mismatch");
            var list=current.Values.OrderByDescending(c=>c.upBytes+c.downBytes).ThenBy(c=>c.durationSec).ToArray();
            var processes=list.GroupBy(c=>c.process,StringComparer.OrdinalIgnoreCase).Select(g=>new{process=g.Key,connCount=g.Count(),
                upBps=g.Sum(x=>x.upRate),downBps=g.Sum(x=>x.downRate),totalBytes=g.Sum(x=>x.upBytes+x.downBytes),
                channels=g.Select(x=>x.channel).Distinct().ToArray(),topHosts=g.Select(x=>x.host).Where(x=>x!="").Distinct().Take(5).ToArray()})
                .OrderByDescending(g=>g.upBps+g.downBps).ThenByDescending(g=>g.totalBytes).ToArray();
            if(processes.Any(p=>p.connCount>80))flags.Add("high_conn_churn");
            long upBps=traffic.ContainsKey("up")?Number(traffic,"up"):list.Sum(c=>c.upRate);
            long downBps=traffic.ContainsKey("down")?Number(traffic,"down"):list.Sum(c=>c.downRate);
            if(seconds>3)bandwidth.Clear();
            bandwidth.Enqueue(new{ts=now.ToString("o"),upBps,downBps});
            while(bandwidth.Count>60)bandwidth.Dequeue();
            sampled=now;previous=current;anomalyCount=flags.Count;
            return lastSample=new{ok=true,traffic=new{upBps,downBps,history=bandwidth.ToArray()},processes,
                connections=list.Take(120).ToArray(),anomalies=flags.ToArray()};
        }
        DateTime watchUntil,trafficAt;
        bool readingTraffic;
        Map latestTraffic;
        void ReadTraffic(AppSettings s)
        {
            // One streaming connection while the view is active. Do not block the 1 s UI poll
            // on the controller's next frame or accumulate a stream for every client.
            try{
                var req=(HttpWebRequest)WebRequest.Create(BuildLoopbackUri(s.ControllerPort,"/traffic"));
                req.Proxy=null;req.AllowAutoRedirect=false;req.Timeout=req.ReadWriteTimeout=2500;
                req.ServicePoint.ConnectionLimit=Math.Max(8,req.ServicePoint.ConnectionLimit);
                req.Headers["Authorization"]="Bearer "+s.ControllerSecret;
                using(var resp=req.GetResponse())using(var reader=new StreamReader(resp.GetResponseStream())){
                    while(!_stopping){
                        var line=reader.ReadLine();if(line==null)return;
                        var point=AgentJson.Parse(line);
                        lock(bandwidth){
                            if(DateTime.UtcNow>watchUntil)return;
                            latestTraffic=point;trafficAt=DateTime.UtcNow;
                        }
                    }
                }
            }catch{}finally{lock(bandwidth)readingTraffic=false;}
        }
        object Netwatch(AppSettings s)
        {
            lock(bandwidth){
                var now=DateTime.UtcNow;
                watchUntil=now.AddSeconds(4);
                if(!readingTraffic){readingTraffic=true;ThreadPool.QueueUserWorkItem(delegate{ReadTraffic(s);});}
                if(lastSample!=null&&(now-sampled).TotalMilliseconds<850)return lastSample;
                var traffic=latestTraffic!=null&&(now-trafficAt).TotalSeconds<2?latestTraffic:new Map();
                return Aggregate(s,Controller(s,"/connections"),traffic,DateTime.UtcNow);
            }
        }
        static bool ValidConnection(string id){return Regex.IsMatch(id??"",@"\A[A-Za-z0-9_-]{1,128}\z");}
        static bool TraceHost(string host)
        {
            return Regex.IsMatch(host??"",@"\A[A-Za-z0-9.\-:]{1,128}\z")&&!host.StartsWith("-")&&
                Uri.CheckHostName(host)!=UriHostNameType.Unknown&&AgentJson.Safe(host)==host;
        }
        static object Trace(string host)
        {
            if(!TraceHost(host))return AgentJson.Fail("invalid_host");
            var hops=new List<object>();
            using(var proc=new Process()){
                proc.StartInfo=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"tracert.exe"),"-d -h 12 -w 1000 "+host){
                    UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true};
                proc.OutputDataReceived+=delegate(object sender,DataReceivedEventArgs e){
                    var m=Regex.Match(e.Data??"",@"^\s*(\d{1,2})\s+(.+)$");if(!m.Success)return;
                    var rtt=Regex.Match(m.Groups[2].Value,@"(\d+)\s*ms");
                    IPAddress ip;var parts=Regex.Split(m.Groups[2].Value.Trim(),@"\s+");
                    lock(hops)hops.Add(new{hop=int.Parse(m.Groups[1].Value),ip=IPAddress.TryParse(parts.Last(),out ip)?ip.ToString():"",
                        rttMs=rtt.Success?int.Parse(rtt.Groups[1].Value):-1,timedOut=!rtt.Success});
                };
                proc.Start();proc.BeginOutputReadLine();
                bool complete=proc.WaitForExit(8000);
                if(!complete)try{proc.Kill();}catch{}
                proc.WaitForExit();return new{ok=true,host,hops,complete};
            }
        }
        static readonly string[] Names={"Claude","Gemini","OpenAI","GitHub"};
        static readonly string[] Targets={"https://claude.ai/cdn-cgi/trace","https://gemini.google.com/robots.txt",
            "https://chatgpt.com/cdn-cgi/trace","https://api.github.com/zen"};
        static object HealthResult(int i,int code,long ms,string content,string channel,bool timeout)
        {
            string ip=Regex.Match(content,@"(?m)^ip=([a-fA-F0-9.:]+)\s*$").Groups[1].Value;
            IPAddress addr;
            string loc=Regex.Match(content,@"(?m)^loc=([A-Z]{2})\s*$").Groups[1].Value;
            string status=timeout?"timeout":Regex.IsMatch(content,@"(?i)cf-chl|challenge-platform|captcha|just a moment|cf-mitigated: challenge")?"captcha":
                code==403||code==451||code==429||code>=300&&code<400||Regex.IsMatch(content,"(?i)not available in your (country|region)|unsupported_country")?"blocked":
                code>=200&&code<300?"ok":"error";
            string summary=status=="ok"?"可达":status=="timeout"?"超时":status=="captcha"?"需要验证":status=="blocked"?"访问受限":"连接失败";
            return new{id=Names[i].ToLowerInvariant(),name=Names[i],status,httpStatus=code,ttfbMs=ms,
                exitIp=IPAddress.TryParse(ip,out addr)?addr.ToString():"",exitCountry=loc,channel,summary};
        }
        static HttpWebRequest Request(string url,int port,int timeout)
        {
            var req=(HttpWebRequest)WebRequest.Create(url);
            req.Proxy=port==0?null:new WebProxy("127.0.0.1",port);req.AllowAutoRedirect=false;
            req.Timeout=req.ReadWriteTimeout=timeout;req.UserAgent="CareyClash/"+AppSettings.AppVersion;
            req.KeepAlive=false;req.ServicePoint.ConnectionLimit=16;return req;
        }
        static object Health(AppSettings s,int i)
        {
            string channel=AgentJson.Parse(AgentJson.Encode(Explain(s,new Map{{"host",new Uri(Targets[i]).Host}}))).Get("outbound");
            if(s.Mode=="direct")channel="DIRECT";
            if(s.Mode=="global")channel="GLOBAL";
            var timer=Stopwatch.StartNew();
            var req=Request(Targets[i],s.MixedPort,6000);
            try{
                using(var cutoff=new Timer(delegate{req.Abort();},null,6000,Timeout.Infinite)){
                    HttpWebResponse response;
                    try{response=(HttpWebResponse)req.GetResponse();}
                    catch(WebException ex){response=ex.Response as HttpWebResponse;if(response==null)throw;}
                    long ms=timer.ElapsedMilliseconds;
                    using(response)using(var reader=new StreamReader(response.GetResponseStream())){
                        char[] buf=new char[16384];int size=reader.ReadBlock(buf,0,buf.Length);
                        string text=new string(buf,0,size)+"\ncf-mitigated: "+response.Headers["cf-mitigated"];
                        return HealthResult(i,(int)response.StatusCode,ms,text,channel,false);
                    }
                }
            }catch{return HealthResult(i,0,timer.ElapsedMilliseconds,"",channel,timer.ElapsedMilliseconds>=5900);}
        }
        static Map DnsCheck(AppSettings s,string host)
        {
            var clock=Stopwatch.StartNew();string[] ips=new string[0];IPAddress address;
            try{
                var response=Controller(s,"/dns/query?name="+host+"&type=A");
                ips=Rows(response,"Answer").Select(x=>x.Get("data")).Where(x=>IPAddress.TryParse(x,out address)).ToArray();
            }catch{}
            bool fake=ips.Any(ip=>CustomAgentRule.Overlap(ip,"198.18.0.0/15"));
            return new Map{{"host",host},{"latencyMs",clock.ElapsedMilliseconds},{"ok",ips.Length>0},{"fakeIp",fake},
                {"direct",ips.Length>0&&!fake},{"possibleLeak",(host=="t3coderelay.com"&&fake)||(host=="claude.ai"&&ips.Any(x=>CustomAgentRule.Overlap(x,"127.0.0.0/8")||CustomAgentRule.Overlap(x,"10.0.0.0/8")||CustomAgentRule.Overlap(x,"172.16.0.0/12")||CustomAgentRule.Overlap(x,"192.168.0.0/16")))},{"addresses",ips}};
        }
        static Map Jitter(int port)
        {
            var delays=new List<int>();
            for(int i=0;i<5;i++)try{
                var req=Request(port==0?"https://www.baidu.com/":"http://cp.cloudflare.com/generate_204",port,600);
                var t=Stopwatch.StartNew();
                using(var resp=(HttpWebResponse)req.GetResponse())if((int)resp.StatusCode<400)delays.Add((int)t.ElapsedMilliseconds);
            }catch{}
            var samples=delays.DefaultIfEmpty(0).ToArray();
            return new Map{{"minMs",samples.Min()},{"avgMs",Math.Round(samples.Average(),1)},{"maxMs",samples.Max()},
                {"jitterMs",Math.Round(samples.Zip(samples.Skip(1),(a,b)=>Math.Abs(a-b)).DefaultIfEmpty().Average(),1)},{"lossPct",100-20*delays.Count}};
        }
        static object Diagnose(AppSettings s,bool full,bool trace)
        {
            var health=Enumerable.Range(0,4).Select(i=>Task.Run(()=>Health(s,i))).ToArray();
            if(!full)return new{ok=true,aiHealth=health.Select(x=>x.Result).ToArray()};
            var directTask=Task.Run(()=>Jitter(0));var proxyTask=Task.Run(()=>Jitter(s.MixedPort));
            var route=trace?Task.Run(()=>Trace("1.1.1.1")):null;
            var dns=new[]{"baidu.com","claude.ai","t3coderelay.com"}.Select(h=>Task.Run(()=>DnsCheck(s,h))).ToArray();
            var checks=new[]{"t3coderelay.com","example.ts.net","100.64.0.1"}.Select(host=>new{host,
                outbound=AgentJson.Parse(AgentJson.Encode(Explain(s,new Map{{"host",host}}))).Get("outbound")}).ToArray();
            bool safe=checks.All(x=>x.outbound=="DIRECT")&&s.Mode=="rule";
            var aiHealth=health.Select(t=>AgentJson.Parse(AgentJson.Encode(t.Result))).ToArray();
            var dnsCheck=dns.Select(x=>x.Result).ToArray();
            var direct=directTask.Result;var proxy=proxyTask.Result;
            var suggestions=new List<string>();
            if(!safe)suggestions.Add("主权直连规则未生效，请恢复规则模式并检查置顶规则。");
            if(dnsCheck.Any(x=>!(bool)x["ok"]||(bool)x["possibleLeak"]))suggestions.Add("域名解析异常，请检查内核 DNS 和直连域名过滤。");
            if((int)direct["lossPct"]>0||Convert.ToDouble(direct["jitterMs"])>100)suggestions.Add("直连也不稳定，先检查本地 Wi-Fi 或宽带。");
            else if((int)proxy["lossPct"]>0||Convert.ToDouble(proxy["jitterMs"])>100)suggestions.Add("直连正常，代理有抖动或丢包，请检查中转与落地。");
            if(aiHealth.Any(x=>x.Get("status")!="ok"))suggestions.Add("部分平台访问受限，请核对出口地区和验证状态。");
            return new{ok=true,aiHealth,dnsCheck,sovereigntyCheck=new{ok=safe,checks,tailscalePresent=FindTailscaleIpv4()!=""},
                jitterCheck=new{direct,proxy},traceroute=trace?route.Result:null,verdict=suggestions.FirstOrDefault()??"本次未发现明显网络异常。",suggestions};
        }
    }
}
