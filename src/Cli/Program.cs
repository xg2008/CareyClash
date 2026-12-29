using System;
using System.Net;
using System.IO;
using System.Text;
using System.Linq;
using CareyClash.Shared;
using Map=System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Cli
{
    internal static class Program
    {
        static object Invoke(string tool,Map args)
        {
            if(!Mcp.Valid(tool,args.Get("action"))) return AgentJson.Fail("invalid_action");
            try
            {
                var file=Path.Combine(AppPaths.DataDir,"agent-token");
                if(!File.Exists(file))return AgentJson.Fail("agent_disabled");
                int port=29091;
                if(File.Exists(AppPaths.SettingsPath))port=AgentJson.Serializer.Deserialize<AppSettings>(File.ReadAllText(AppPaths.SettingsPath)).ServicePort;
                var req=(HttpWebRequest)WebRequest.Create("http://127.0.0.1:"+port+"/agent/rpc");
                req.Proxy=null;req.AllowAutoRedirect=false;req.Method="POST";req.Timeout=60000;
                req.ContentType="application/json";
                req.Headers["Authorization"]="Bearer "+File.ReadAllText(file).Trim();
                var body=Encoding.UTF8.GetBytes(AgentJson.Encode(new {tool,arguments=args}));
                req.ContentLength=body.Length;
                using(var s=req.GetRequestStream())s.Write(body,0,body.Length);
                using(var response=req.GetResponse())
                using(var reader=new StreamReader(response.GetResponseStream()))return AgentJson.Parse(reader.ReadToEnd());
            }
            catch(WebException ex){return AgentJson.Fail(ex.Response==null?"service_unavailable":"access_denied");}
            catch{return AgentJson.Fail("rpc_failed");}
        }
        static int Print(object obj)
        {
            string s=AgentJson.Encode(obj);Console.WriteLine(s);
            return AgentJson.Parse(s).ContainsKey("error")?1:0;
        }
        static int Skill(string[] a)
        {
            string snippet=AgentJson.Snippet(System.Reflection.Assembly.GetExecutingAssembly().Location);
            string skill;
            using(var resource=typeof(Program).Assembly.GetManifestResourceStream("careyclash.skill")){
                if(resource==null)skill="CareyClash "+AppSettings.AppVersion+"\n"+String.Join("\n",Mcp.Actions.Select(x=>x.Key+"  "+x.Value));
                else using(var reader=new StreamReader(resource))skill=reader.ReadToEnd();
            }
            skill+="\n\n"+snippet+"\n";
            if(a.Length==2 && a[1]=="print"){Console.Write(skill);return 0;}
            int i=a.Length<3?-1:Array.IndexOf("codex claude cursor antigravity t3 generic".Split(' '),a[2]);
            if(i<0||a[1]!="install"||a.Length>4||(a.Length==4&&a[3]!="--dry-run"))return Print(AgentJson.Fail("invalid_arguments"));
            string folder=new[]{".codex",".claude",".cursor",@".gemini\antigravity",".t3",".agents"}[i];
            string dir=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),folder,"skills","careyclash");
            string path=Path.Combine(dir,"SKILL.md");
            if(a.Length==3){
                Directory.CreateDirectory(dir);
                if(File.Exists(path)&&File.ReadAllText(path)!=skill)return Print(AgentJson.Fail("skill_exists"));
                File.WriteAllText(path,skill,new UTF8Encoding(false));
            }
            Console.WriteLine(path); Console.WriteLine(snippet);return 0;
        }
        public static int Main(string[] a)
        {
            Console.InputEncoding=Console.OutputEncoding=new UTF8Encoding(false);
            try{
                string cmd=a.Length==0?"schema":a[0];
                if(cmd=="--version"){Console.WriteLine("CareyClash CLI v"+AppSettings.AppVersion);return 0;}
                if(cmd=="schema")return Print(Mcp.Tools(a.Length>1?a[1]:""));
                if(cmd=="skill")return Skill(a);
                if(cmd=="mcp"){
                    string line;
                    while((line=Console.ReadLine())!=null){
                        string res=Mcp.Dispatch(line,Invoke);
                        if(res!=null){Console.WriteLine(res);Console.Out.Flush();}
                    }return 0;
                }
                int start=cmd=="status"?1:2;
                string action=start==1?"status":a[1], tool=cmd;
                switch(cmd){
                    case "route":tool="routing";break;
                    case "rule":tool="routing"; action="rule-"+action;break;
                    case "diag":tool="diagnostics"; if(action=="dns")action="dns-lookup"; if(action=="close-all")action="close-all-conns";break;
                    case "audit":if(action=="list")action="audit-list";break;
                    case "rollback":tool="audit";action=action=="list"?"snapshot-list":action=="apply"?"rollback-apply":"";break;
                }
                var args=new Map{{"action",action}};
                for(int i=start;i<a.Length;i++){
                    if(a[i]=="--json")continue;
                    if(a[i]=="--include-traceroute"){args.Add("includeTraceroute",true);continue;}
                    if(a[i]=="--dry-run"){args.Add("dryRun",true);continue;}
                    string k=a[i].Substring(2);
                    if(!a[i].StartsWith("--")||!"node group host ip process port type value target note enabled id domain url limit mode snapshot format out ids endpoint".Split(' ').Contains(k)||a[i+1].StartsWith("--"))throw new ArgumentException();
                    string v=a[++i];args.Add(k,k=="ids"?(object)v.Split(','):k=="enabled"?(object)bool.Parse(v):k=="port"||k=="limit"?(object)int.Parse(v):v);
                }
                if(cmd=="mobile"&&action=="export"){
                    string format=args.Get("format");
                    string profile=MobileSyncExporter.Export(SettingsStore.Load(),format);
                    string dest=args.Get("out");
                    if(dest=="")return Print(new{ok=true,format,content=profile});
                    using(var f=new FileStream(dest,FileMode.CreateNew,FileAccess.Write))
                    using(var writer=new StreamWriter(f,new UTF8Encoding(false)))writer.Write(profile);
                    return Print(new{ok=true,format,filename=MobileSyncExporter.Filename(format)});
                }
                return Print(Invoke("careyclash_"+tool,args));
            }catch{return Print(AgentJson.Fail("invalid_arguments"));}
        }
    }
}
