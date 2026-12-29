using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using CareyClash.Shared;

namespace CareyClash.Service
{
    public partial class CareyClashDaemon
    {
        internal sealed class MobileShare : IDisposable
        {
            const string Rule="CareyClash-iPhone-Temporary";
            readonly object gate=new object();
            TcpListener listener;
            Timer timer;
            DateTime expiry;
            string path;
            byte[] data;
            bool firewall;
            readonly Semaphore available=new Semaphore(8,8);
            internal static bool Private(IPAddress ip)
            {
                if(ip==null||ip.AddressFamily!=AddressFamily.InterNetwork)return false;
                byte[] b=ip.GetAddressBytes();
                return b[0]==127||b[0]==10||b[0]==172&&b[1]>=16&&b[1]<=31||
                    b[0]==192&&b[1]==168||IsTailscaleIpv4(ip);
            }
            internal static int ResponseCode(IPAddress ip,string line,string path)
            {
                if(!Private(ip))return 403;
                if(line==null||!line.StartsWith("GET ",StringComparison.Ordinal))return 405;
                return ConstantTimeEquals(line,"GET "+path+" HTTP/1.1")||ConstantTimeEquals(line,"GET "+path+" HTTP/1.0")?200:404;
            }
            static void Scope(int port)
            {
                string args=port==0?"delete rule name="+Rule:"add rule name="+Rule+
                    " dir=in action=allow protocol=TCP localport="+port+
                    " remoteip=10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10";
                using(var p=Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"netsh.exe"),
                    "advfirewall firewall "+args){UseShellExecute=false,CreateNoWindow=true})){
                    if(!p.WaitForExit(5000)){p.Kill();throw new IOException();}
                    if(port!=0&&p.ExitCode!=0)throw new IOException();
                }
            }
            internal static void Cleanup()
            {
                if(WindowsIdentity.GetCurrent().IsSystem)try{Scope(0);}catch{}
            }
            public object Start(AppSettings s,string format,int lifetime=600)
            {
                byte[] profile=Encoding.UTF8.GetBytes(MobileSyncExporter.Export(s,format));
                string tail=FindTailscaleIpv4();
                string lan=NetworkInterface.GetAllNetworkInterfaces().Where(n=>n.OperationalStatus==OperationalStatus.Up)
                    .SelectMany(n=>n.GetIPProperties().UnicastAddresses).Select(x=>x.Address)
                    .Where(x=>Private(x)&&!IPAddress.IsLoopback(x)&&!IsTailscaleIpv4(x)).Select(x=>x.ToString()).FirstOrDefault();
                lock(gate){
                    Dispose();
                    var socket=new TcpListener(WindowsIdentity.GetCurrent().IsSystem?IPAddress.Any:IPAddress.Loopback,0);
                    listener=socket;
                    try{
                        PreventInheritance(socket.Server);socket.ExclusiveAddressUse=true;
                        socket.Start(12);
                        int port=((IPEndPoint)socket.LocalEndpoint).Port;
                        if(WindowsIdentity.GetCurrent().IsSystem){firewall=true;Scope(port);}
                        else{lan="127.0.0.1";tail="";}
                        byte[] token=new byte[16];using(var rng=RandomNumberGenerator.Create())rng.GetBytes(token);
                        string filename=MobileSyncExporter.Filename(format);
                        path="/"+BitConverter.ToString(token).Replace("-","").ToLowerInvariant()+"/"+filename;
                        data=profile;
                        expiry=DateTime.UtcNow.AddSeconds(lifetime);
                        timer=new Timer(delegate{lock(gate)if(listener==socket)Dispose();},null,lifetime*1000,Timeout.Infinite);
                        socket.BeginAcceptTcpClient(Accept,socket);
                        Func<string,string> url=ip=>String.IsNullOrEmpty(ip)?"":"http://"+ip+":"+port+path;
                        return new{ok=true,lanUrl=url(lan),tailscaleUrl=url(tail),expiresAt=expiry.ToString("o"),format,filename};
                    }catch{Dispose();throw;}
                }
            }
            void Accept(IAsyncResult ar)
            {
                var socket=(TcpListener)ar.AsyncState;
                try{
                    using(var client=socket.EndAcceptTcpClient(ar)){
                        socket.BeginAcceptTcpClient(Accept,socket);
                        PreventInheritance(client.Client);
                        if(!available.WaitOne(0))return;
                        try{
                            client.ReceiveTimeout=client.SendTimeout=2000;
                            using(var cutoff=new Timer(delegate{client.Close();},null,3000,Timeout.Infinite))
                            using(var stream=client.GetStream()){
                                var input=new StringBuilder();
                                while(input.Length<4096){
                                    int b=stream.ReadByte();if(b<0)return;
                                    input.Append((char)b);
                                    if(b==10&&input.ToString().EndsWith("\r\n\r\n"))break;
                                }
                                lock(gate){
                                    if(socket!=listener||DateTime.UtcNow>=expiry)return;
                                    int code=ResponseCode(((IPEndPoint)client.Client.RemoteEndPoint).Address,input.ToString().Split('\r')[0],path);
                                    byte[] head=Encoding.ASCII.GetBytes("HTTP/1.1 "+code+(code==200?" OK":" Denied")+
                                        "\r\nConnection: close\r\nCache-Control: no-store\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: "+
                                        (code==200?data.Length:0)+"\r\n\r\n");
                                    stream.Write(head,0,head.Length);if(code==200)stream.Write(data,0,data.Length);
                                }
                            }
                        }finally{available.Release();}
                    }
                }catch{}
            }
            public void Dispose()
            {
                lock(gate){
                    if(timer!=null)timer.Dispose();
                    if(listener!=null)listener.Stop();
                    timer=null;listener=null;path=null;data=null;
                    if(firewall){Cleanup();firewall=false;}
                }
            }
        }
        readonly MobileShare mobile=new MobileShare();
    }
}
