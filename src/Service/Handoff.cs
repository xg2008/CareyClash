using System;
using System.Diagnostics;
using System.IO;
using CareyClash.Shared;

namespace CareyClash.Service
{
    public partial class CareyClashDaemon
    {
        object PrepareUpgrade()
        {
            if(pendingId!=null)return AgentJson.Fail("confirmation_pending");
            lock(_coreLock){
                var s=SettingsStore.Load();
                if(!IsCoreProcessAlive()||!ProbeController(s))return AgentJson.Fail("core_unavailable");
                var h=new UpgradeHandoff{preserveCore=true,mihomoPid=_coreProcess.Id,
                    processStartUtc=_coreProcess.StartTime.ToUniversalTime().ToString("o"),
                    controllerPort=s.ControllerPort,mihomoSha256=UpgradeHandoff.Hash(AppPaths.CoreExePath),
                    tunActive=s.TunEnabled,systemProxyActive=!s.DisableSystemProxy,
                    activeAiNode=Current(s,s.AiGroupName),activeDownloadNode=Current(s,s.PrimaryGroupName),
                    activeRelayNode=Current(s,"CareyRelay")};
                h.Save(AppPaths.DataDir);
                return new{ok=true,handoff=h};
            }
        }
        bool Preserve()
        {
            lock(_coreLock){
                var h=UpgradeHandoff.Read(AppPaths.DataDir);
                if(h==null||!h.Matches(_coreProcess,AppPaths.CoreExePath))return false;
                Log("Seamless upgrade handoff active: preserving live mihomo PID "+h.mihomoPid);
                return true;
            }
        }
        bool Adopt(AppSettings s,UpgradeHandoff h)
        {
            if(h==null || !h.preserveCore || h.controllerPort!=s.ControllerPort)return false;
            Process p;
            try{p=Process.GetProcessById(h.mihomoPid);}catch{return false;}
            if(!h.Matches(p,AppPaths.CoreExePath)){p.Dispose();return false;}
            lock(_coreLock){
                if(_stopping){p.Dispose();return true;}
                _coreProcess=p;_shouldRunCore=true;
                if(!ProbeController(s))return false;
                _activeAiNode=h.activeAiNode;_healthState="ok";
                Log("Adopted live mihomo PID "+p.Id);
                try{
                    File.Delete(Path.Combine(AppPaths.DataDir,"upgrade_handoff.json"));
                    string previous=File.Exists(AppPaths.RuntimeConfigPath)?UpgradeHandoff.Hash(AppPaths.RuntimeConfigPath):"";
                    ConfigBuilder.RebuildFromSaved(s);
                    if(previous!=UpgradeHandoff.Hash(AppPaths.RuntimeConfigPath)){
                        ReloadFile(s);
                        RestoreSelections(s,h.activeAiNode,h.activeDownloadNode,h.activeRelayNode);
                    }
                }catch{_lastError="Adopted core retained previous runtime";Log(_lastError);}
                return true;
            }
        }
    }
}
