using System;
using System.IO;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Web.Script.Serialization;
using System.Globalization;

namespace CareyClash.Shared
{
    public sealed class UpgradeHandoff
    {
        public string version = "1.05", createdAtUtc = DateTime.UtcNow.ToString("o");
        public int ttlSec = 120, mihomoPid, controllerPort;
        public bool preserveCore, tunActive, systemProxyActive;
        public string mihomoSha256, activeAiNode, activeDownloadNode, activeRelayNode, processStartUtc;

        public static string Hash(string path)
        {
            using (var file = File.OpenRead(path))
            using (var sha = SHA256.Create())
                return BitConverter.ToString(sha.ComputeHash(file)).Replace("-", "").ToLowerInvariant();
        }

        public void Save(string data)
        {
            string path = Path.Combine(data,"upgrade_handoff.json"), temp = path+"."+Guid.NewGuid().ToString("N");
            File.WriteAllText(temp,new JavaScriptSerializer().Serialize(this));
            if (File.Exists(path)) File.Replace(temp,path,null);
            else File.Move(temp,path);
        }

        public static UpgradeHandoff Read(string data)
        {
            try
            {
                string path=Path.Combine(data,"upgrade_handoff.json");
                if(!File.Exists(path))return null;
                var json=File.ReadAllText(path);
                if(!json.Contains("\"createdAtUtc\"") || !json.Contains("\"ttlSec\""))return null;
                var h = new JavaScriptSerializer().Deserialize<UpgradeHandoff>(json);
                var age = (DateTime.UtcNow-DateTime.Parse(h.createdAtUtc,CultureInfo.InvariantCulture,DateTimeStyles.RoundtripKind).ToUniversalTime()).TotalSeconds;
                if (age>=0 && age<=Math.Min(h.ttlSec,120) && h.mihomoPid>0) return h;
            }
            catch { }
            return null;
        }

        public bool Matches(Process p,string core)
        {
            try
            {
                return preserveCore && p!=null && p.Id==mihomoPid && !p.HasExited &&
                    String.Equals(Path.GetFullPath(core),p.MainModule.FileName,StringComparison.OrdinalIgnoreCase) &&
                    (String.IsNullOrEmpty(processStartUtc) || p.StartTime.ToUniversalTime().ToString("o")==processStartUtc) &&
                    Hash(core)==mihomoSha256;
            }
            catch { return false; }
        }
    }
}
