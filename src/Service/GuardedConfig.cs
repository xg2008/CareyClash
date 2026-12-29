using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Threading;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Service
{
    public partial class CareyClashDaemon
    {
        static string PendingFile {get{return Path.Combine(AppPaths.DataDir,"pending_confirm.json");}}
        volatile string pendingId;
        DateTime started,expires,nextHealth;
        Timer confirmTimer;
        PendingConfigConfirm Pending()
        {
            string id=pendingId;
            return new PendingConfigConfirm{active=id!=null,snapshotId=id,reason=id==null?"":"manual_apply",
                startedAt=id==null?"":started.ToString("o"),expiresAt=id==null?"":expires.ToString("o"),
                remainingSec=id==null?0:Math.Max(0,(int)Math.Ceiling((expires-DateTime.UtcNow).TotalSeconds))};
        }
        void ResumePending()
        {
            lock(agentGate){
                if(!File.Exists(PendingFile))return;
                var id=AgentJson.Parse(File.ReadAllText(PendingFile)).Get("snapshotId");
                if(!ValidId(id))throw new InvalidDataException();
                var old=LoadBackup(id);
                RestoreText(AppPaths.RuntimeConfigPath,old.runtime);RestoreText(AppPaths.RuntimeConfigPath+".last_good",old.runtime);
                var s=SettingsStore.Load();CopyPolicy(old.settings,s);SettingsStore.Save(s);
                Audit("desktop","manual_auto_rollback",id,"restored");File.Delete(PendingFile);
            }
        }
        static void CopyPolicy(AppSettings from,AppSettings to)
        {
            to.CustomRules=from.CustomRules;to.CustomAgentRules=from.CustomAgentRules;
            to.EnableAiChainRelay=from.EnableAiChainRelay;to.EnableHighAvailRelay=from.EnableHighAvailRelay;
            to.AllowLan=from.AllowLan;to.TunEnabled=from.TunEnabled;to.StrictRoute=from.StrictRoute;
            to.Mode=from.Mode;to.BlockQuic=from.BlockQuic;
            to.ModuleAiGoogle=from.ModuleAiGoogle;to.ModuleCnDirect=from.ModuleCnDirect;
            to.ModuleVideoAirport=from.ModuleVideoAirport;to.ModulePrivacyBlock=from.ModulePrivacyBlock;
        }
        object FinishPending(string source,string action,bool dry)
        {
            string id=pendingId;
            if(id==null)return AgentJson.Fail("no_pending_config");
            bool late=action=="manual_confirm"&&DateTime.UtcNow>=expires;
            if(late)action="manual_auto_rollback";
            if(dry)return new{ok=true,dryRun=true,snapshotId=id,diffSummary=action,wouldReload=action!="manual_confirm"};
            if(action!="manual_confirm")Restore(LoadBackup(id),true);
            Audit(source,action,id,action=="manual_confirm"?"ok":"restored");
            File.Delete(PendingFile);pendingId=null;
            if(confirmTimer!=null)confirmTimer.Dispose();
            if(late)return AgentJson.Fail("confirmation_expired");
            return new{ok=true,snapshotId=id,pendingConfirm=Pending()};
        }
        void GuardTick(object state)
        {
            lock(agentGate){
                if(pendingId==null||pendingId!=(string)state||_stopping)return;
                try{
                    var now=DateTime.UtcNow;
                    if(now>=expires)FinishPending("desktop","manual_auto_rollback",false);
                    else if(now>=nextHealth){
                        nextHealth=now.AddSeconds(5);
                        if(!IsCoreProcessAlive()||!Healthy(SettingsStore.Load(),""))
                            FinishPending("desktop","manual_auto_rollback",false);
                    }
                }catch{Log("Guarded recovery incomplete, retrying");}
            }
        }
        static bool ValidLine(string raw)
        {
            if(String.IsNullOrWhiteSpace(raw)||raw.Contains("\r")||raw.Contains("\n"))return false;
            string[] f=raw.TrimStart('#',' ').Split(',');
            if(f.Length!=3&&!(f.Length==4&&f[3]=="no-resolve"))return false;
            var r=new CustomAgentRule{matchType=f[0],value=f[1],target=f[2]=="{AI}"?"CareyAI":
                f[2]=="{PROXY}"||f[2]=="CareyProxy"?"DOWNLOAD":f[2]};
            return r.Validate()==null;
        }
        object ApplyGuarded(Map args)
        {
            if(pendingId!=null)return AgentJson.Fail("confirmation_pending");
            if(!File.Exists(AppPaths.CoreExePath)||!IsCoreProcessAlive())return AgentJson.Fail("core_unavailable");
            var current=SettingsStore.Load();
            var candidate=SettingsStore.Load();
            var fields=args.ContainsKey("settings")?args.Child("settings"):args;
            foreach(var item in fields){
                if(item.Key=="confirmTimeoutSec")continue;
                var key=Char.ToUpperInvariant(item.Key[0])+item.Key.Substring(1);
                if(!"CustomRules CustomAgentRules Mode EnableAiChainRelay EnableHighAvailRelay AllowLan TunEnabled StrictRoute BlockQuic ModuleAiGoogle ModuleCnDirect ModuleVideoAirport ModulePrivacyBlock".Split(' ').Contains(key))
                    return AgentJson.Fail("invalid_setting");
                var prop=typeof(AppSettings).GetProperty(key);
                prop.SetValue(candidate,AgentJson.Serializer.ConvertToType(item.Value,prop.PropertyType),null);
            }
            if(!new[]{"rule","global","direct"}.Contains(candidate.Mode)||candidate.CustomRules==null||
               candidate.CustomAgentRules==null||candidate.CustomRules.Any(x=>!ValidLine(x)&&!current.CustomRules.Contains(x))||
               candidate.CustomAgentRules.Any(x=>x==null||x.Validate()!=null||!System.Text.RegularExpressions.Regex.IsMatch(x.id??"",@"\A[a-f0-9]{32}\z"))||
               candidate.CustomAgentRules.Select(x=>x.id).Distinct().Count()!=candidate.CustomAgentRules.Count)
                return AgentJson.Fail("invalid_config");
            int timeout=Math.Max(3,Math.Min(120,int.Parse(args.Get("confirmTimeoutSec","60"))));
            var old=Snapshot(current,"manual_apply");
            bool built=false;
            try{
                RestoreText(PendingFile,AgentJson.Encode(new{snapshotId=old.id}));
                if(!File.Exists(AppPaths.GoogleSubPath)&&!String.IsNullOrEmpty(candidate.GoogleLandingSubUrl))
                    throw new InvalidOperationException("Missing local landing");
                ConfigBuilder.RebuildFromSaved(candidate);
                built=true;Interlocked.Increment(ref revision);
                ReloadFile(candidate);
                RestoreSelections(candidate,old.activeAi,old.activeDownload,old.activeRelay);
                SettingsStore.Save(candidate);
                started=DateTime.UtcNow;expires=started.AddSeconds(timeout);nextHealth=started.AddSeconds(5);pendingId=old.id;
                Audit("desktop","manual_apply",old.id,"pending");
                confirmTimer=new Timer(GuardTick,old.id,250,250);
                return new{ok=true,snapshotId=old.id,pendingConfirm=Pending()};
            }catch{
                if(built)Restore(old,true);
                File.Delete(PendingFile);pendingId=null;
                return AgentJson.Fail(built?"reload_failed":"validation_failed");
            }
        }
        bool FeatureRequest(HttpListenerContext ctx,string path)
        {
            bool diag=path.StartsWith("/diag/"),isWarp=path.StartsWith("/warp/");
            if(!diag&&!isWarp&&!path.StartsWith("/config/")&&!path.StartsWith("/mobile/"))return false;
            var req=ctx.Request;
            try{
                bool get=path=="/diag/netwatch"||path=="/warp/status";
                if(req.HttpMethod!=(get?"GET":"POST")||!IPAddress.Loopback.Equals(req.RemoteEndPoint.Address)||req.Headers["Origin"]!=null||
                    (!get&&req.ContentLength64<0)||req.ContentLength64>MaxBody){WriteJson(ctx.Response,403,"{}");return true;}
                var auth=req.Headers["Authorization"];
                bool desktop=File.Exists(Path.Combine(AppPaths.BaseDir,"desktop-key"))&&Authorized(auth,"desktop");
                if(!desktop&&(!diag&&!isWarp||!SettingsStore.Load().AgentLocalEnabled||!Authorized(auth,"local"))){
                    WriteJson(ctx.Response,401,"{}");return true;
                }
                var body=new Map();
                if(!get&&req.ContentLength64>0)using(var reader=new StreamReader(req.InputStream,Encoding.UTF8))body=AgentJson.Parse(reader.ReadToEnd());
                object result;
                string op=path.Split('/').Last().Replace('_','-');
                if(diag||isWarp){
                    if(!(new[]{"/diag/netwatch","/diag/ai_health","/diag/full_diagnose","/diag/traceroute","/diag/close_conn",
                        "/warp/status","/warp/toggle","/warp/test","/warp/register"}).Contains(path))throw new ArgumentException();
                    if(path=="/warp/toggle"){
                        op=(bool)body["enabled"]?"enable":"disable";body.Remove("enabled");
                    }
                    if(op=="netwatch")op="netwatch-snapshot";
                    body["action"]=op;
                    result=AgentCall(desktop?"desktop":"local",isWarp?"careyclash_warp":"careyclash_diagnostics",body);
                }else lock(agentGate){
                    switch(path){
                        case "/mobile/share_start":result=mobile.Start(SettingsStore.Load(),body.Get("format"));break;
                        case "/mobile/share_stop":mobile.Dispose();result=new{ok=true};break;
                        case "/config/apply_guarded":result=ApplyGuarded(body);break;
                        case "/config/confirm":result=FinishPending("desktop","manual_confirm",false);break;
                        case "/config/rollback_pending":result=FinishPending("desktop","manual_rollback",false);break;
                        default:result=AgentJson.Fail("unknown_endpoint");break;
                    }
                }
                ctx.Response.Headers["Cache-Control"]="no-store";
                WriteJson(ctx.Response,200,AgentJson.Encode(result));
            }catch{try{WriteJson(ctx.Response,400,AgentJson.Encode(AgentJson.Fail("invalid_request")));}catch{}}
            return true;
        }
    }
}
