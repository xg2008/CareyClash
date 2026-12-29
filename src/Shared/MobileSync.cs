using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace CareyClash.Shared
{
    public static class MobileSyncExporter
    {
        public static string Filename(string format)
        {
            if(format=="shadowrocket")return "CareyClash.conf";
            if(format=="stash")return "CareyClash.yaml";
            throw new ArgumentException("invalid_format");
        }
        // Build an allowlisted policy only. Never serialize the desktop settings or provider groups.
        public static string Export(AppSettings s,string format)
        {
            Filename(format);
            var policy=new AppSettings{PrimaryGroupName="CareyDownload",AiGroupName="CareyAI",BlockQuic=false,
                ModuleAiGoogle=s.ModuleAiGoogle,ModuleVideoAirport=s.ModuleVideoAirport,
                ModuleCnDirect=s.ModuleCnDirect,ModulePrivacyBlock=s.ModulePrivacyBlock};
            foreach(string raw in s.CustomRules??new List<string>()){
                string[] f=(raw??"").Split(',').Select(x=>x.Trim()).ToArray();
                if(f.Length!=3 && !(f.Length==4 && f[3]=="no-resolve"))continue;
                var r=new CustomAgentRule{matchType=f[0],value=f[1],target=f[2]};
                if(r.target=="{PROXY}" || r.target=="CareyProxy" || r.target==s.PrimaryGroupName)r.target="DOWNLOAD";
                if(r.target=="{AI}")r.target="CareyAI";
                if(r.Validate()==null)policy.CustomAgentRules.Add(r);
            }
            policy.CustomAgentRules.AddRange(s.CustomAgentRules??new List<CustomAgentRule>());
            policy.CustomAgentRules.RemoveAll(x=>x==null || x.Validate()!=null || AgentJson.Safe(x.value)!=x.value ||
                Regex.IsMatch(x.value,@"[a-zA-Z0-9_-]{36,}") || x.value==s.ControllerSecret);
            var b=new StringBuilder();
            bool stash=format=="stash";
            const string bypass="127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, fd7a:115c:a1e0::/48";
            if(stash){
                b.AppendLine("dns:\n  enable: true\n  enhanced-mode: fake-ip\n  fake-ip-filter:");
                foreach(string range in bypass.Split(','))b.AppendLine("    - '"+range.Trim()+"'");
                foreach(var host in new[]{"local","ts.net","tailscale.com","tailscale.io","t3coderelay.com"})
                    b.AppendLine("    - '+."+host+"'");
                b.AppendLine("  nameserver: [223.5.5.5, 1.1.1.1]\nproxies: []\nproxy-groups:");
                b.AppendLine("  - {name: CareyAI, type: select, proxies: [REJECT], include-all: true}");
                b.AppendLine("  - {name: CareyDownload, type: fallback, proxies: [HK, JP, SG], interval: 300}");
                foreach(string region in new[]{"HK","JP","SG"})
                    b.AppendLine("  - {name: "+region+", type: select, include-all: true, filter: '(?i)"+region+"', proxies: [REJECT]}");
                b.AppendLine("rules:");
            }else{
                b.AppendLine("[General]\nbypass-system = true\nskip-proxy = "+bypass+", localhost, *.local, *.ts.net, ts.net, *.tailscale.com, *.tailscale.io, t3coderelay.com, *.t3coderelay.com\nbypass-tun = "+bypass);
                b.AppendLine("\n[Proxy Group]\nCareyAI = select, PROXY\nCareyDownload = fallback, HK, JP, SG, interval=300");
                foreach(string region in new[]{"HK","JP","SG"})b.AppendLine(region+" = select, PROXY, policy-regex-filter=(?i)"+region);
                b.AppendLine("\n[Rule]");
            }
            foreach(string line in ConfigBuilder.Policy(policy).Split('\n')){
                string r=line.TrimStart(' ','-').Trim();
                if(r=="" || r.StartsWith("PROCESS-NAME,")&&r.EndsWith(".exe,DIRECT"))continue;
                b.AppendLine(stash?"  - '"+r+"'":r.Replace("MATCH,","FINAL,"));
            }
            return b.ToString();
        }
    }
}
