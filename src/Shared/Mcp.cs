using System;
using System.Collections.Generic;
using System.Linq;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace CareyClash.Shared
{
    public static class Mcp
    {
        public static readonly Dictionary<string,string> Actions=new Dictionary<string,string>{
            {"careyclash_status","status"},
            {"careyclash_nodes","list test select-download select-relay select-ai refresh-sub"},
            {"careyclash_routing","explain rule-list rule-add rule-remove rule-toggle rule-reorder"},
            {"careyclash_diagnostics","connections recent-failures logs dns-lookup http-probe egress heal close-all-conns netwatch-snapshot ai-health full-diagnose traceroute close-conn"},
            {"careyclash_control","start stop reload mode-set confirm-config rollback-pending"},
            {"careyclash_audit","audit-list snapshot-list rollback-apply"},
            {"careyclash_warp","status test register enable disable"}};
        static readonly string[] Resources={"status","routing","audit"};
        public static bool Valid(string tool,string action)
        {
            return Actions.ContainsKey(tool) && Actions[tool].Split(' ').Contains(action);
        }
        public static string[] Parameters(string name)
        {
            string fields="";
            switch(name){
                case "careyclash_nodes": fields="group node dryRun";break;
                case "careyclash_routing": fields="host ip port process id ids type value target enabled note dryRun";break;
                case "careyclash_diagnostics": fields="domain url host id includeTraceroute limit dryRun";break;
                case "careyclash_warp": fields="mode endpoint dryRun";break;
                case "careyclash_control": fields="mode dryRun";break;
                case "careyclash_audit": fields="limit snapshot dryRun";break;
            }
            return fields.Split(new[]{' '},StringSplitOptions.RemoveEmptyEntries);
        }
        static object Schema(string name)
        {
            var props=new Map{{"action",new {type="string",@enum=Actions[name].Split(' ')}}};
            foreach(var key in Parameters(name))
                props[key]=new {type=key=="dryRun"||key=="enabled"||key=="includeTraceroute"?"boolean":key=="port"||key=="limit"?"integer":"string"};
            if(props.ContainsKey("ids"))props["ids"]=new{type="array",items=new{type="string"},uniqueItems=true};
            if(props.ContainsKey("type"))props["type"]=new{type="string",@enum="DOMAIN DOMAIN-SUFFIX DOMAIN-KEYWORD IP-CIDR PROCESS-NAME".Split(' ')};
            if(props.ContainsKey("target"))props["target"]=new{type="string",@enum="DIRECT CareyAI DOWNLOAD REJECT".Split(' ')};
            if(props.ContainsKey("mode"))props["mode"]=new{type="string",@enum=(name=="careyclash_warp"?"wireguard masque":"rule global direct").Split(' ')};
            return new {name,description=Actions[name]+". Preview writes with dryRun=true. Grants managed by desktop.",
                inputSchema=new {type="object",properties=props,required=new[]{"action"},additionalProperties=false}};
        }
        public static object Tools(string name)
        {
            if(String.IsNullOrEmpty(name))return new {tools=Actions.Keys.Select(Schema).ToArray()};
            return Actions.ContainsKey(name)?Schema(name):AgentJson.Fail("unknown_tool");
        }
        static string Error(object id,int code,string message)
        {
            return AgentJson.Encode(new {jsonrpc="2.0",id,error=new{code,message}});
        }
        public static string Dispatch(string line,Func<string,Map,object> invoke)
        {
            object id=null;
            Map msg;
            try{msg=AgentJson.Parse(line);}
            catch{return Error(null,-32700,"Parse error");}
            if(msg==null||msg.Get("jsonrpc")!="2.0" || msg.Get("method")=="") return Error(null,-32600,"Invalid Request");
            if(!msg.TryGetValue("id",out id))return null;
            if(id is string) id=AgentJson.Safe((string)id);
            else if(id!=null && !(id is int || id is long))return Error(null,-32600,"Invalid id");
            var p=msg.Child("params");
            object result;
            try{
                switch(msg.Get("method")){
                    case "initialize":
                        result=new {protocolVersion=p.Get("protocolVersion")=="2024-11-05"?"2024-11-05":"2025-03-26",
                            serverInfo=new{name="careyclash",version=AppSettings.AppVersion},capabilities=new{tools=new Map(),resources=new Map()}};
                        break;
                    case "ping": result=new Map();break;
                    case "tools/list":result=Tools("");break;
                    case "tools/call":
                        string tool=p.Get("name");
                        var a=p.Child("arguments");
                        if(tool=="careyclash_status"&&!a.ContainsKey("action"))a["action"]="status";
                        if(!Valid(tool,a.Get("action")))return Error(id,-32602,"Unknown tool or action");
                        var data=AgentJson.Encode(invoke(tool,a));
                        result=new {content=new[]{new {type="text",text=data}},isError=AgentJson.Parse(data).ContainsKey("error")};
                        break;
                    case "resources/list":
                        result=new {resources=Resources.Select(n=>new{name=n,uri="careyclash://"+n,mimeType="application/json"}).ToArray()};break;
                    case "resources/read":
                        string uri=p.Get("uri");
                        int index=Array.FindIndex(Resources,n=>uri=="careyclash://"+n);
                        if(index<0)return Error(id,-32602,"Unknown resource");
                        object resource=invoke("careyclash_"+Resources[index],new Map{{"action",new[]{"status","rule-list","audit-list"}[index]}});
                        result=new{contents=new[]{new{uri,mimeType="application/json",text=AgentJson.Encode(resource)}}};break;
                    default:return Error(id,-32601,"Method not found");
                }
                return AgentJson.Encode(new {jsonrpc="2.0",id,result});
            }catch{return Error(id,-32603,"Internal error");}
        }
    }
}
