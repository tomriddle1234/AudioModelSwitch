using System;
using System.IO;
using System.Threading;
using System.Runtime.InteropServices;

class Mix : Route {
    public static int mode,frequency=85,frontDelay,sideDelay,centerDelay,testChannel=-1;
    public static bool reverse;
    public static RearBalance balance=new RearBalance();
    public static string balanceError="";
    static RearTrim rear;
    public static void ApplyBalance(RearBalance value){
        balance=value;
        SyncBalance(mode);
    }
    static void SyncBalance(int m){
        balanceError="";
        if(!active)return;
        if(rear==null)rear=new RearTrim(Get,Num,()=>{
            if(VBVMR_IsParametersDirty()<0)throw new Exception("Banana 连接中断");
        });
        try{rear.Apply(m,balance);}
        catch(Exception ex){balanceError=ex.Message;}
    }
    // Only the three modes with a dedicated sub feed have an adjustable crossover.
    static readonly bool[] crossovers={false,false,true};
    public static bool SplitEnabled(int m){return m>=1&&m<=3&&crossovers[m-1];}
    public static void SetSplit(int m,bool on){
        if(m>=1&&m<=3)crossovers[m-1]=on;
    }
    static int Setting(string[] lines,int i,int min,int max,int fallback){
        int v;
        return i<lines.Length&&int.TryParse(lines[i],out v)&&v>=min&&v<=max?v:fallback;
    }
    public static void LoadSettings(string path){
        var lines=File.Exists(path)?File.ReadAllLines(path):new string[0];
        // Older nine-line files had a second frequency and three trims before the delays.
        int d=lines.Length==9?5:1;
        frequency=Setting(lines,0,40,120,85);
        frontDelay=Setting(lines,d,0,250,0);
        centerDelay=Setting(lines,d+1,0,250,0);
        sideDelay=Setting(lines,d+2,0,250,0);
        reverse=lines.Length>d+3&&string.Equals(lines[d+3],"True",StringComparison.OrdinalIgnoreCase);
        for(int m=1;m<=3;m++){
            bool value;
            SetSplit(m,lines.Length==8&&bool.TryParse(lines[4+m],out value)?value:m==3);
        }
    }
    public static void SaveSettings(string path){
        File.WriteAllLines(path,new[]{frequency.ToString(),frontDelay.ToString(),centerDelay.ToString(),
            sideDelay.ToString(),reverse.ToString(),SplitEnabled(1).ToString(),SplitEnabled(2).ToString(),SplitEnabled(3).ToString()});
    }
    static Mutex session;
    static bool logged,owned,configured,fmt,hadTV,hadSP;
    public static bool trial480;
    public static bool TrialEnabled(string path){
        return File.Exists(path)&&File.ReadAllText(path).Trim()=="480";
    }
    public static int CurrentWdm {get;private set;}
    static int savedWdm;
    const string WdmKey="Option.buffer.wdm";
    public static int TargetWdm(int m,int original){
        return trial480&&(m==1||m==2)?480:original;
    }
    static bool WaitWdm(int expected){
        for(int i=0;i<50;i++){
            Thread.Sleep(80);
            if(VBVMR_IsParametersDirty()<0)continue;
            int actual=(int)Get(WdmKey);
            if(actual>=128&&actual<=2048&&(expected==0||actual==expected)){
                CurrentWdm=actual;return true;
            }
        }
        return false;
    }
    // Change the global WDM request only while sends are down and the output insert is detached.
    static void ConfigureWdm(int m){
        int target=TargetWdm(m,savedWdm);
        VBVMR_IsParametersDirty();
        if(CurrentWdm==target&&Get(WdmKey)==target)return;
        Native.Disconnect();
        Num(WdmKey,target);
        if(!WaitWdm(target))throw new Exception("无法确认 WDM 缓冲设置");
        Num("Command.Restart",1);
        Thread.Sleep(1800);
        WaitDevices();
        if(!WaitWdm(target))throw new Exception("音频引擎未采用请求的 WDM 缓冲");
    }
    static bool RestoreSession(){
        if(VBVMR_SetParameterStringW("Command.Load",backup)!=0)return false;
        Thread.Sleep(750);
        if(WaitWdm(savedWdm))return true;
        return VBVMR_SetParameterFloat(WdmKey,savedWdm)==0&&WaitWdm(savedWdm);
    }
    static string backup=Path.GetFullPath("Session.xml"),applied;
    public static bool active {get{return logged;}}
    public static bool Healthy {get{return (Audition.Active||Native.Healthy) && VBVMR_IsParametersDirty()>=0;}}
    // Poll already checked the Remote API for normal playback on the same UI tick.
    public static bool HealthyAfterPoll {get{return Audition.Active?Healthy:Native.Healthy;}}
    public static float[] peaks=new float[3];
    public static int flash;
    [DllImport(dll)]static extern int VBVMR_GetLevel(int type,int ch,out float value);
    public static bool Poll(){
        if(Audition.Active){
            if(Audition.Done||unchecked(Environment.TickCount-Audition.lastTick)>1500){TestPort(-1);return true;}
            return false;
        }
        if(!Native.Running || VBVMR_IsParametersDirty()<0)throw new Exception("音频客户端连接中断");
        bool update=flash==1;
        if(flash>0)flash--;
        for(int b=0;b<3;b++)if(Used(mode,b+1)){
            for(int c=0;c<8;c++){
                float level;
                if(VBVMR_GetLevel(3,b*8+c,out level)==0 && level>peaks[b]){
                    peaks[b]=level;
                    if(level>1){update=true;flash=16;}
                }
            }
        }
        return update;
    }
    public static void Clear(){peaks=new float[3];flash=0;}
    static void Save(){
        DateTime stamp=File.GetLastWriteTimeUtc(backup);Str("Command.Save",backup);
        for(int i=0;i<30;i++){
            Thread.Sleep(80);
            if(File.GetLastWriteTimeUtc(backup)!=stamp&&new FileInfo(backup).Length>1000)return;
        }
        throw new Exception("无法备份 Banana 配置");
    }
    static void Release(){if(session!=null){session.ReleaseMutex();session.Dispose();session=null;}}
    static void Start(int m){
        Native.Verify();
        if(System.Diagnostics.Process.GetProcessesByName("VoicemeeterClient").Length>0)
            throw new Exception("Equalizer APO 已在其他会话中使用，未更改音频设备。");
        if(!Active(vm)||!Active(l6))throw new Exception("请检查 L6 和虚拟声卡连接");
        bool first;
        session=new Mutex(true,@"Local\AudioModelSwitch.Native",out first);
        if(!first){session.Dispose();session=null;throw new Exception("其他程序正在检查 APO 配置。");}
        if(VBVMR_Login()<0){Release();throw new Exception("无法连接 Voicemeeter");}
        logged=true;
        int type;VBVMR_GetVoicemeeterType(out type);
        if(type==0){owned=true;VBVMR_RunVoicemeeter(5);}
        for(int i=0;i<70;i++){
            Thread.Sleep(100);
            if(VBVMR_GetVoicemeeterType(out type)==0&&type!=0&&VBVMR_IsParametersDirty()>=0)break;
        }
        if(type!=2)throw new Exception("请退出其他版本的 Voicemeeter 后再切换");
        Thread.Sleep(1500);VBVMR_IsParametersDirty();
        if(Get("Recorder.record")!=0 || Get("Recorder.play")!=0)throw new Exception("Banana 正在录音或播放，已保留原会话。");
        Save();
        if(!WaitWdm(0))throw new Exception("无法读取原 WDM 缓冲，未开始试用");
        savedWdm=CurrentWdm;
        File.WriteAllBytes("previous.d",Format(false));File.WriteAllBytes("previous.m",Format(true));fmt=true;
        FormatVM(6);
        configured=true;hadSP=Used(m,3);hadTV=Used(m,2);
        Setup(hadSP,hadTV);Thread.Sleep(900);
        if(owned)Num("Command.Show",0);
        WaitDevices();
    }
    // Add missing outputs with sends off. Keep them until session restore so stepping
    // back to surround never needs to tear down A1 or switch Windows back to L6.
    static void EnsureOutputs(int m){
        bool addTV=Used(m,2)&&!hadTV,addSP=Used(m,3)&&!hadSP;
        if(!addTV&&!addSP)return;
        Native.Disconnect();
        OpenOutputs(addSP,addTV);
        hadTV|=addTV;hadSP|=addSP;
        Thread.Sleep(900);
        WaitDevices();
    }
    static void WaitDevices(){
        VBVMR_IsParametersDirty();
        for(int i=0;i<40;i++){
            Thread.Sleep(100);VBVMR_IsParametersDirty();
            if(OutputMatches(0)&&(!hadTV||OutputMatches(1))&&(!hadSP||OutputMatches(2)))return;
        }
        throw new Exception("未连接 ZOOM L6 ASIO "+Read("Bus[0].device.name")+" | "+Read("Bus[1].device.name")+" | "+Read("Bus[2].device.name"));
    }
    public const int RearOnly=5;
    public static bool Used(int m,int bus){
        if(m==RearOnly)return bus==3;
        return m>=1&&m<=4&&(bus==1 || (bus==2&&m==1) || (bus==3&&m<=2));
    }
    public static string Snapshot(int m){
        if(m==0)return Native.Idle;
        return string.Join(",",m,SplitEnabled(m)?frequency:0,Used(m,3)&&reverse?1:0,
            Used(m,1)?frontDelay:0,Used(m,2)?centerDelay:0,Used(m,3)?sideDelay:0);
    }
    static void Unroute(){
        for(int i=1;i<=3;i++)Num("Strip[3].A"+i,0);
        Audition.Stop();
        for(int t=0;t<18;t++){
            Thread.Sleep(60);
            bool ok=VBVMR_IsParametersDirty()>=0;
            for(int i=1;i<=3;i++)if(Get("Strip[3].A"+i)!=0)ok=false;
            if(ok){testChannel=-1;return;}
        }
        throw new Exception("Banana 发送未断开");
    }
    static void Connect(int m){
        Unroute();
        EnsureOutputs(m);
        ConfigureWdm(m);
        SyncBalance(m);
        string value=Snapshot(m);
        Native.Connect(value,m);
        applied=value;mode=m;
        for(int i=1;i<=3;i++)if(Used(m,i))Num("Strip[3].A"+i,1);
        for(int t=0;t<32;t++){
            Thread.Sleep(70);int dirty=VBVMR_IsParametersDirty();
            bool ok=dirty>=0;
            for(int i=1;i<=3;i++)if(Get("Strip[3].A"+i)!=(Used(m,i)?1:0))ok=false;
            if(ok&&Native.Healthy)return;
        }
        throw new Exception("发送未确认 "+Get("Strip[3].A1")+" "+Get("Strip[3].A2")+" "+Get("Strip[3].A3")+" APO "+Native.Healthy);
    }
    static bool AlreadyConnected(int m){
        if(m!=mode||Audition.Active||Snapshot(m)!=applied||!Native.Healthy||
           CurrentWdm!=TargetWdm(m,savedWdm)||Get(WdmKey)!=CurrentWdm)return false;
        for(int i=1;i<=3;i++)if(Get("Strip[3].A"+i)!=(Used(m,i)?1:0))return false;
        return true;
    }
    public static void Select(int m,bool automatic){
        if(m==0){Stop();return;}
        if(m<1||m>RearOnly)throw new ArgumentOutOfRangeException("m");
        if(Used(m,2)&&!Active(tv))throw new Exception("请先打开 LG 电视，或选择 4.1");
        if(Used(m,3)&&!Active(sp))throw new Exception("光纤输出不可用");
        if(!active)Start(m);
        if(VBVMR_IsParametersDirty()<0||!OutputMatches(0)||
           (Used(m,2)&&hadTV&&!OutputMatches(1)) ||
           (Used(m,3)&&hadSP&&!OutputMatches(2)))throw new Exception("Banana 未连接指定的音频输出");
        if(!AlreadyConnected(m)){Connect(m);Clear();}
        if(automatic){
            Set(vm,0);Set(vm,1);
            if(Default(0)!=vm||Default(1)!=vm)throw new Exception("Windows 默认播放设备切换失败");
        }
    }
    public static void RefreshSettings(){
        if(active&&mode>0&&Snapshot(mode)!=applied){Connect(mode);Clear();}
    }
    public static void TestPort(int channel){
        if(!active||channel==testChannel)return;
        if(channel<0){Connect(mode);return;}
        if(!Audition.Allowed(mode,channel))return;
        if(!Audition.Active){Unroute();Native.Disconnect();}
        Audition.Start(mode,channel,reverse);
        testChannel=channel;
    }
    public static void Stop(){
        mode=0;testChannel=-1;applied=null;
        bool restored=true;
        try{
            if(configured)try{Unroute();}catch{VBVMR_SetParameterFloat("Strip[3].mute",1);}
            for(int j=0;j<2;j++)if(Default(j)==vm)Set(l6,j);
        }finally{
            try{Audition.Stop();Native.Disconnect();}
            finally{
                if(logged){
                    try{
                        if(configured){restored=RestoreSession();configured=false;}
                        if(owned){VBVMR_SetParameterFloat("Command.Shutdown",1);Thread.Sleep(400);owned=false;}
                    }finally{rear=null;balanceError="";VBVMR_Logout();logged=false;Release();}
                }
                if(fmt){Apply(File.ReadAllBytes("previous.d"),File.ReadAllBytes("previous.m"));fmt=false;}
                if(!restored)throw new Exception("未确认 Banana 会话恢复，原设置保存在 Session.xml");
            }
        }
    }
}
