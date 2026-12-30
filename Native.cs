using System;
using System.IO;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32;

static class Native {
    public const string Folder=@"C:\Program Files\EqualizerAPO\";
    const string Settings=@"HKEY_CURRENT_USER\Software\AudioModelSwitch";
    const string ClientKey=@"SOFTWARE\EqualizerAPO\Voicemeeter Client";
    public const string Idle="0,0,0,0,0,0";
    static Process client;
    static int mainThread;
    static string current;
    public static bool Running { get { return client!=null&&!client.HasExited; } }
    public static string State { get { return (string)Registry.GetValue(Settings,"Routing",Idle); } }
    public static void Publish(string value){Registry.SetValue(Settings,"Routing",value,RegistryValueKind.String);}
    public static void Verify(){
        string expected=File.ReadAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"AudioModelSwitch.txt"));
        string cfg=File.ReadAllText(Folder+@"config\config.txt");
        if(!string.Equals((string)Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\EqualizerAPO","ConfigPath",""),Folder+"config",StringComparison.OrdinalIgnoreCase) ||
           !File.Exists(Folder+"VoicemeeterClient.exe") ||
           expected!=File.ReadAllText(Folder+@"config\AudioModelSwitch.txt") ||
           !cfg.Replace("\r","").EndsWith("Device: Voicemeeter Output A1; Voicemeeter Output A2; Voicemeeter Output A3\nInclude: AudioModelSwitch.txt\nDevice: all\n",StringComparison.Ordinal))
            throw new Exception("APO 配置有变动，已暂停连接以避免声道错接。");
    }
    [DllImport("user32.dll", SetLastError=true)]
    static extern bool PostThreadMessage(int thread,uint msg,IntPtr w,IntPtr l);
    // Equalizer APO reports its rate after its output insert has initialized.
    static int Rate(){return (int)Registry.GetValue(@"HKEY_CURRENT_USER\"+ClientKey,"sampleRate",0);}
    public static bool Healthy {get{return Running && State==current && Rate()==48000;}}
    internal static string OutputArgs(int m){
        string args="";
        for(int b=1;b<=3;b++)if(Mix.Used(m,b))args+=(args==""?"":" ")+"\"Output A"+b+"\"";
        if(args=="")throw new ArgumentOutOfRangeException("m");
        return args;
    }
    // Caller disconnects all sends before replacing the insert. Fresh initialization also
    // prevents a previous idle bus from briefly processing the new source with stale filters.
    public static void Connect(string value,int m){
        Disconnect();
        Verify();
        if(Process.GetProcessesByName("VoicemeeterClient").Length>0)
            throw new Exception("另一个 Equalizer APO 客户端正在使用总线，已保留原会话。");
        current=value;
        Publish(value);
        string args=OutputArgs(m);
        object previous;
        using(var k=Registry.CurrentUser.CreateSubKey(ClientKey)){
            previous=k.GetValue("sampleRate");
            k.SetValue("sampleRate",0);
        }
        try{
            var start=new ProcessStartInfo(Folder+"VoicemeeterClient.exe",args){
                UseShellExecute=false,WorkingDirectory=Folder,WindowStyle=ProcessWindowStyle.Hidden};
            client=Process.Start(start);
            mainThread=client.Threads[0].Id;
            for(int i=0;i<180&&Running;i++){
                Thread.Sleep(30);
                int hz=Rate();
                if(hz>0){
                    if(hz!=48000)throw new Exception("APO 当前采样率 "+hz+" Hz，需要 L6 使用 48 kHz。");
                    Thread.Sleep(65);
                    if(Healthy)return;
                }
            }
        }finally{
            using(var k=Registry.CurrentUser.CreateSubKey(ClientKey)){
                if((int)k.GetValue("sampleRate",0)==0){
                    if(previous==null)k.DeleteValue("sampleRate",false);
                    else k.SetValue("sampleRate",previous);
                }
            }
        }
        throw new Exception("未收到 Equalizer APO 的 48 kHz 启动确认，已断开总线。");
    }
    public static void Disconnect(){
        if(client!=null){
            if(!client.HasExited){
                PostThreadMessage(mainThread,0x12,IntPtr.Zero,IntPtr.Zero);
                if(!client.WaitForExit(1200)){
                    if(!client.HasExited)client.Kill();
                    client.WaitForExit(1000);
                }
            }
            client.Dispose();client=null;
        }
        if(current!=null){Publish(Idle);current=null;}
    }
}
