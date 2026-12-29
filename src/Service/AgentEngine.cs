using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Service
{
    public partial class CareyClashDaemon
    {
        readonly object agentGate=new object();
        int revision;
        static string SnapDir {get{return Path.Combine(AppPaths.DataDir,"snapshots");}}
        static string AuditFile {get{return Path.Combine(AppPaths.DataDir,"agent_audit.jsonl");}}
        static string[] Snapshots()
        {
            return !Directory.Exists(SnapDir)?new string[0]:Directory.GetFiles(SnapDir,"*.json")
                .Select(Path.GetFileNameWithoutExtension).Where(ValidId).OrderByDescending(x=>x,StringComparer.Ordinal).ToArray();
        }
        static bool ValidId(string id){return Regex.IsMatch(id??"",@"\A\d{21}-[a-f0-9]{8}\z");}
        static string SnapPath(string id)
        {
            if(!ValidId(id))throw new ArgumentException();
            return Path.Combine(SnapDir,id+".json");
        }
        sealed class Backup
        {
            public string id,action,activeAi,activeDownload,activeRelay,raw,landing,runtime;
            public bool running;
            public AppSettings settings;
            public List<CustomAgentRule> customAgentRules;
        }
        static string Contents(string path){return File.Exists(path)?File.ReadAllText(path):null;}
        static void RestoreText(string path,string content)
        {
            if(content==null){File.Delete(path);return;}
            string tmp=path+Guid.NewGuid().ToString("N");
            File.WriteAllText(tmp,content,Encoding.UTF8);
            if(File.Exists(path))File.Replace(tmp,path,null);else File.Move(tmp,path);
        }
        // DPAPI is scoped to the service account. No snapshot contents are returned over RPC.
        static Backup LoadBackup(string id)
        {
            byte[] body=Convert.FromBase64String(AgentJson.Parse(File.ReadAllText(SnapPath(id))).Get("protectedData"));
            return AgentJson.Serializer.Deserialize<Backup>(Encoding.UTF8.GetString(
                ProtectedData.Unprotect(body,Encoding.ASCII.GetBytes(id),DataProtectionScope.CurrentUser)));
        }
        Backup Snapshot(AppSettings s,string action)
        {
            var b=new Backup{id=DateTime.UtcNow.ToString("yyyyMMddHHmmssfffffff")+"-"+Guid.NewGuid().ToString("N").Substring(0,8),
                action=action,settings=s,customAgentRules=s.CustomAgentRules,running=IsCoreProcessAlive(),
                activeAi=Current(s,s.AiGroupName),activeDownload=Current(s,s.PrimaryGroupName),activeRelay=Current(s,"CareyRelay"),
                runtime=Contents(AppPaths.RuntimeConfigPath),raw=Contents(AppPaths.RawSubscriptionPath),landing=Contents(AppPaths.GoogleSubPath)};
            Directory.CreateDirectory(SnapDir);
            byte[] data=Encoding.UTF8.GetBytes(AgentJson.Encode(b));
            var protectedData=Convert.ToBase64String(ProtectedData.Protect(data,Encoding.ASCII.GetBytes(b.id),DataProtectionScope.CurrentUser));
            RestoreText(SnapPath(b.id),AgentJson.Encode(new {b.id,action,settings=new {s.Mode},customAgentRules=s.CustomAgentRules.Select(r=>r.id).ToArray(),protectedData}));
            foreach(string old in Snapshots().Skip(20))File.Delete(SnapPath(old));
            return b;
        }
        void Audit(string source,string action,string id,string outcome)
        {
            File.AppendAllText(AuditFile,AgentJson.Encode(new {time=DateTime.UtcNow.ToString("o"),source,action,snapshotId=id,outcome})+"\n",new UTF8Encoding(false));
        }
        static string Current(AppSettings s,string group)
        {
            try{return AgentJson.Parse(LoopbackHttp("GET",s.ControllerPort,"/proxies/"+Uri.EscapeDataString(group),null,s.ControllerSecret,700)).Get("now");}
            catch{return "";}
        }
        void RestoreSelections(AppSettings s,string ai,string download,string relay)
        {
            foreach(var pair in new[]{new[]{s.AiGroupName,ai},new[]{s.PrimaryGroupName,download},new[]{"CareyRelay",relay}})
                if(!String.IsNullOrEmpty(pair[1]) && Current(s,pair[0])!=pair[1])
                    try{SelectProxyInMihomo(s,pair[0],pair[1]);}catch{Log("Selection unavailable after reload");}
            _activeAiNode=Current(s,s.AiGroupName);
        }
        void ReloadFile(AppSettings s)
        {
            string path=WarpConfig.ForCore(AppPaths.RuntimeConfigPath);
            try{LoopbackHttp("PUT",s.ControllerPort,"/configs?force=true",AgentJson.Encode(new {path}),s.ControllerSecret,3500);}
            finally{WarpConfig.Release(path,AppPaths.RuntimeConfigPath);}
        }
        void Restore(Backup b,bool recovery)
        {
            var s=SettingsStore.Load();
            var old=b.settings;
            s.Mode=old.Mode;s.CustomAgentRules=b.customAgentRules;
            if(b.action=="manual_apply"||b.action=="rollback-apply")CopyPolicy(old,s);
            if(b.action.StartsWith("warp_")||b.action=="rollback-apply"){
                s.WarpEmergencyEnabled=old.WarpEmergencyEnabled;s.WarpMode=old.WarpMode;
                s.WarpEndpoint=old.WarpEndpoint;s.PrimaryGroupName=old.PrimaryGroupName;
                warp.Sync(s);
            }
            s.DefaultAiNode=old.DefaultAiNode;s.AiSelectedNode=old.AiSelectedNode;
            s.DefaultDownloadNode=old.DefaultDownloadNode;s.DefaultTaiwanNode=old.DefaultTaiwanNode;s.LastSelectedNode=old.LastSelectedNode;
            if(b.action=="refresh-sub" || b.action=="rollback-apply"){
                RestoreText(AppPaths.RawSubscriptionPath,b.raw);RestoreText(AppPaths.GoogleSubPath,b.landing);
                s.LastUpdatedUtc=old.LastUpdatedUtc;s.PrimaryGroupName=old.PrimaryGroupName;
            }
            if(recovery){RestoreText(AppPaths.RuntimeConfigPath,b.runtime);RestoreText(AppPaths.RuntimeConfigPath+".last_good",b.runtime);}
            else ConfigBuilder.RebuildFromSaved(s);
            SettingsStore.Save(s);
            _shouldRunCore=b.running;
            if(!b.running){StopCoreInternal();return;}
            try{
                if(!IsCoreProcessAlive()){StartCoreInternal(s);WaitForControllerReady(s,4000);}
                else ReloadFile(s);
            }
            catch{
                if(!recovery)throw;
                StartCoreInternal(s);WaitForControllerReady(s,5000);
            }
            RestoreSelections(s,b.activeAi,b.activeDownload,b.activeRelay);
        }
        void Recover(string source,string id)
        {
            try{
                var backup=LoadBackup(id);
                Restore(backup,true);
                bool ok=!backup.running || (IsCoreProcessAlive() && ProbeController(SettingsStore.Load()));
                Audit(source,"auto_rollback",id,ok?"restored":"recovery_failed");
            }
            catch{try{Audit(source,"auto_rollback",id,"recovery_failed");}catch{}}
        }
        bool Healthy(AppSettings s,string tail)
        {
            try{
                var response=LoopbackHttp("GET",s.ControllerPort,"/version",null,s.ControllerSecret,600);
                return AgentJson.Parse(response).Get("version")!="" &&
                    NetworkInterface.GetAllNetworkInterfaces().Any(n=>n.NetworkInterfaceType==NetworkInterfaceType.Loopback && n.OperationalStatus==OperationalStatus.Up) &&
                    (tail=="" || tail==FindTailscaleIpv4());
            }catch{return false;}
        }
        void Watch(AppSettings s,string source,string id,string tail,int generation)
        {
            ThreadPool.QueueUserWorkItem(delegate{
                var timer=Stopwatch.StartNew();
                int ms=1000*Math.Max(1,Math.Min(120,s.AgentAutoRollbackSec));
                while(!_stopping && generation==Volatile.Read(ref revision)){
                    bool healthy=Healthy(s,tail);
                    if(timer.ElapsedMilliseconds>=ms){
                        if(!healthy)lock(agentGate)if(!_stopping && revision==generation)Recover(source,id);
                        break;
                    }
                    Thread.Sleep(350);
                }
            });
        }

        internal object AgentCall(string source,string tool,Map a)
        {
            string op=a.Get("action");
            if(!Mcp.Valid(tool,op))return AgentJson.Fail("invalid_action");
            if(a.Keys.Any(k=>k!="action" && !Mcp.Parameters(tool).Contains(k)))return AgentJson.Fail("invalid_arguments");
            if(a.ContainsKey("dryRun") && !(a["dryRun"] is bool))return AgentJson.Fail("invalid_preview");
            bool remote=source=="remote", desktop=source=="desktop";
            // Network reads can take seconds. Keep the write lock available for timed rollback.
            if(tool=="careyclash_diagnostics"&&op!="close-conn"&&op!="close-all-conns"&&op!="heal"){
                var config=SettingsStore.Load();
                if(!desktop&&!(remote?config.AgentRemoteEnabled:config.AgentLocalEnabled))return AgentJson.Fail("agent_disabled");
                try{return AgentRead(config,op,a);}catch{return AgentJson.Fail("diagnostic_failed");}
            }
            lock(agentGate)
            {
                var s=SettingsStore.Load();
                if(!desktop && !(remote?s.AgentRemoteEnabled:s.AgentLocalEnabled))return AgentJson.Fail("agent_disabled");
                bool read=tool=="careyclash_warp"&&op=="test"||"status list rule-list explain audit-list snapshot-list".Split(' ').Contains(op);
                if(!read && !desktop){
                    if(s.Expired(remote))return AgentJson.Fail("lease_expired");
                    string p=s.Permission(remote);
                    if(p=="read_only" || (p!="admin" && (op=="stop" || op=="refresh-sub")))return AgentJson.Fail("permission_denied");
                }
                bool dry=a.ContainsKey("dryRun") && (bool)a["dryRun"];
                string id=null;
                try{
                    if(op=="confirm-config"||op=="rollback-pending")
                        return FinishPending(source,op=="confirm-config"?"manual_confirm":"manual_rollback",dry);
                    if(!read&&pendingId!=null)return AgentJson.Fail("confirmation_pending");
                    if(tool=="careyclash_warp")return WarpCall(s,op,a,source,dry);
                    if(read)return AgentRead(s,op,a);
                    if(op=="close-conn"){
                        if(!ValidConnection(a.Get("id")))return AgentJson.Fail("invalid_connection");
                        if(!dry){
                            LoopbackHttp("DELETE",s.ControllerPort,"/connections/"+a.Get("id"),null,s.ControllerSecret,2500);
                            Audit(source,op,null,"ok");
                        }
                        return new{ok=true,dryRun=dry,wouldReload=false,diffSummary="close-conn"};
                    }
                    if(_stopping)return AgentJson.Fail("stopping");
                    if(!desktop && op=="select-ai" && _aiIpDriftDetected)return AgentJson.Fail("ai_node_locked");
                    if(!desktop && !s.AgentAllowAiNodeChange && (op=="select-ai" || op=="refresh-sub"))return AgentJson.Fail("ai_node_locked");
                    string node=a.Get("node"), group=op=="select-ai"?s.AiGroupName:op=="select-relay"?"CareyRelay":s.PrimaryGroupName;
                    if(op=="test")group=a.Get("group",group);
                    if(op.StartsWith("select-") || op=="test"){
                        if(group=="DOWNLOAD")group=s.PrimaryGroupName;
                        if(op=="select-download" && (group=="CareyAI"||group==s.AiGroupName||group=="GLOBAL"))return AgentJson.Fail("ai_node_locked");
                        if(!new[]{s.AiGroupName,s.PrimaryGroupName,"CareyRelay"}.Contains(group) ||
                            node=="" || AgentJson.Safe(node)!=node || !FetchGroupNodes(s,group).Contains(node))return AgentJson.Fail("invalid_node");
                    }
                    if(op=="mode-set" && !new[]{"direct","rule","global"}.Contains(a.Get("mode")))return AgentJson.Fail("invalid_mode");
                    if(op=="refresh-sub" && !Regex.IsMatch(s.SubscriptionUrl??"","^https?://"))return AgentJson.Fail("no_subscription");
                    Backup target=null;
                    if(op=="rollback-apply"){
                        if(!ValidId(a.Get("snapshot")) || !File.Exists(SnapPath(a.Get("snapshot"))))return AgentJson.Fail("snapshot_not_found");
                        target=LoadBackup(a.Get("snapshot"));
                        bool sub=target.raw!=Contents(AppPaths.RawSubscriptionPath)||target.landing!=Contents(AppPaths.GoogleSubPath);
                        if(!desktop && (sub || !target.running) && s.Permission(remote)!="admin")return AgentJson.Fail("permission_denied");
                        if(!desktop && !s.AgentAllowAiNodeChange && (sub || target.settings.DefaultAiNode!=s.DefaultAiNode ||
                            target.settings.AiSelectedNode!=s.AiSelectedNode || target.settings.AiIpGuardEnabled!=s.AiIpGuardEnabled ||
                            (target.activeAi!="" && target.activeAi!=Current(s,s.AiGroupName))))return AgentJson.Fail("ai_node_locked");
                    }
                    var rule=s.CustomAgentRules.Find(r=>r.id==a.Get("id"));
                    List<CustomAgentRule> reordered=null;
                    if(op=="rule-reorder"){
                        var seq=a.ContainsKey("ids")?a["ids"] as System.Collections.IEnumerable:null;
                        if(seq==null||a["ids"] is string)return AgentJson.Fail("invalid_order");
                        var ids=seq.Cast<object>().Select(x=>x as string).ToList();
                        if(ids.Count!=s.CustomAgentRules.Count||ids.Distinct().Count()!=ids.Count||
                            ids.Any(x=>x==null||!s.CustomAgentRules.Any(r=>r.id==x)))return AgentJson.Fail("invalid_order");
                        reordered=ids.Select(x=>s.CustomAgentRules.Single(r=>r.id==x)).ToList();
                    }
                    else if(op.StartsWith("rule-")){
                        if(a.ContainsKey("enabled") && !(a["enabled"] is bool))return AgentJson.Fail("invalid_rule");
                        if(op=="rule-add"){
                            rule=new CustomAgentRule{matchType=a.Get("type"),value=a.Get("value"),target=a.Get("target"),
                                note=AgentJson.Safe(a.Get("note")),enabled=!a.ContainsKey("enabled")||(bool)a["enabled"]};
                        }
                        if(rule==null)return AgentJson.Fail("rule_not_found");
                        if(op!="rule-remove" && rule.Validate()!=null)return AgentJson.Fail(rule.Validate());
                    }
                    bool reload=op.StartsWith("rule-")||op=="refresh-sub"||op=="mode-set"||op=="reload"||op=="rollback-apply" && target.running;
                    string diff=op+" "+(rule==null?node+a.Get("mode")+a.Get("snapshot"):rule.matchType+" "+rule.value+" → "+rule.target);
                    if(dry)return new {ok=true,dryRun=true,valid=true,warnings=op=="stop"?new[]{"disconnect"}:new string[0],
                        diffSummary=AgentJson.Safe(diff.Trim()),wouldReload=reload};
                    if(op=="test"||op=="heal"||op=="close-all-conns"){
                        int delay=0;
                        if(op=="test")delay=TestSingleDelay(s,node);
                        else if(op=="heal")TriggerHealAsync("Agent",100);
                        else LoopbackHttp("DELETE",s.ControllerPort,"/connections",null,s.ControllerSecret,2500);
                        Audit(source,op,null,"ok");return new{ok=true,delay};
                    }
                    string tail=FindTailscaleIpv4();
                    var before=Snapshot(s,op);
                    id=before.id;
                    Audit(source,op,id,"pending");
                    int generation=reload||op=="stop"||op=="start"||op=="rollback-apply" ?
                        Interlocked.Increment(ref revision) : Volatile.Read(ref revision);
                    switch(op){
                        case "start": _shouldRunCore=true;if(!IsCoreProcessAlive())StartCoreInternal(s);break;
                        case "stop": _shouldRunCore=false;StopCoreInternal();break;
                        case "rollback-apply": Restore(target,false);break;
                        case "select-download":case "select-relay":case "select-ai":
                            SelectProxyInMihomo(s,group,node);
                            if(Current(s,group)!=node)throw new IOException();
                            if(op!="select-relay")SettingsStore.SaveDefaultNode(s,op=="select-ai",node);
                            if(op=="select-ai")_activeAiNode=node;
                            break;
                        default:
                            if(reordered!=null)s.CustomAgentRules=reordered;
                            if(op=="rule-add")s.CustomAgentRules.Insert(0,rule);
                            if(op=="rule-remove")s.CustomAgentRules.Remove(rule);
                            if(op=="rule-toggle")rule.enabled=a.ContainsKey("enabled")?(bool)a["enabled"]:!rule.enabled;
                            if(op=="mode-set")s.Mode=a.Get("mode");
                            if(op=="refresh-sub"){string info;ConfigBuilder.ImportFromTextOrUrl(s.SubscriptionUrl,s,out info);}
                            else ConfigBuilder.RebuildFromSaved(s);
                            SettingsStore.Save(s);
                            _shouldRunCore=true;
                            if(!IsCoreProcessAlive())StartCoreInternal(s);
                            else {ReloadFile(s);RestoreSelections(s,before.activeAi,before.activeDownload,before.activeRelay);}
                            break;
                    }
                    Audit(source,op,id,"ok");
                    if(reload||op=="start")Watch(s,source,id,tail,generation);
                    return new {ok=true,snapshotId=id,canUndo=true,ruleId=rule==null?null:rule.id};
                }
                catch{
                    if(id!=null)Recover(source,id);
                    return AgentJson.Fail(id==null?"operation_failed":"write_failed");
                }
            }
        }
    }
}
