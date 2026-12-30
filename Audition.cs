using System;
using System.IO;
using System.Text;
using System.Threading;
using System.Runtime.InteropServices;

// Only registered for the user's six-second channel check. No program audio enters this code.
static class Audition {
 const int count=6*48000;
 // Only the UI thread prepares samples, before registering the audio callback.
 static readonly Lazy<float[]> reference=new Lazy<float[]>(LoadReference);
 static readonly Lazy<float[]> bassReference=new Lazy<float[]>(LoadBass);
 static float[] LoadReference(){
 float[] data=new float[count];
 using(var r=new BinaryReader(typeof(Audition).Assembly.GetManifestResourceStream("reference.pcm"))){
 for(int i=0;i<count;i++)data[i]=(float)(r.ReadInt16()/32768.0*Math.Min(1.0,i/12000.0));
 }
 return data;
 }
 static float[] LoadBass(){
 var data=new float[count];var main=reference.Value;double target=0,power=0;
 for(int i=0;i<count;i++){
 double env=Math.Min(1.0,Math.Min(i,count-1-i)/12000.0);
 data[i]=(float)(env*Math.Sin(2*Math.PI*60*i/48000));
 target+=main[i]*main[i];power+=data[i]*data[i];
 }
 float factor=(float)Math.Sqrt(target/power);
 for(int i=0;i<count;i++)data[i]*=factor;
 return data;
 }

    delegate int Callback(IntPtr user,int command,IntPtr data,int arg);
    static readonly Callback output=Render;
    [DllImport(Audio.dll)]static extern int VBVMR_AudioCallbackRegister(int m,Callback cb,IntPtr user,byte[] name);
    [DllImport(Audio.dll)]static extern int VBVMR_AudioCallbackStart();
    [DllImport(Audio.dll)]static extern int VBVMR_AudioCallbackStop();
    [DllImport(Audio.dll)]static extern int VBVMR_AudioCallbackUnregister();
    static volatile int port=-1;
    static volatile bool stopping;
    static int position,fade;
    static bool registered;
    public static bool Active {get{return registered;}}
    public static bool Done {get{return port<0;}}
    public static int lastTick;
    public static bool Allowed(int m,int ch){
        if(m==Mix.RearOnly)return ch==4||ch==5;
        return m>=1&&m<=4&&ch>=0&&ch<=5&&!(m==4&&ch==3);
    }
    public static int Destination(int m,int ch,bool reversed){
        if(!Allowed(m,ch))throw new ArgumentOutOfRangeException("ch");
        if(ch<2)return ch;
        if(ch==2)return m==1?8:0;
        if(ch==3)return 2;
        return Mix.Used(m,3)?16+((ch-4)^(reversed?1:0)):ch-4;
    }
    public static float[] Samples(int ch){return ch==3?bassReference.Value:reference.Value;}
    internal static bool MainLoaded {get{return reference.IsValueCreated;}}
    internal static bool BassLoaded {get{return bassReference.IsValueCreated;}}
    static bool pair;
    static float[] source;
    public static void Start(int m,int ch,bool reversed){
        Stop();
        source=Samples(ch);pair=ch==2||ch==3;position=fade=0;stopping=false;
        port=Destination(m,ch,reversed);lastTick=Environment.TickCount;
        byte[] name=new byte[64];Encoding.ASCII.GetBytes("Audio Model Switch - Test").CopyTo(name,0);
        if(VBVMR_AudioCallbackRegister(2,output,IntPtr.Zero,name)!=0)
            throw new Exception("试听接口正忙");
        registered=true;
        if(VBVMR_AudioCallbackStart()!=0)throw new Exception("无法启动试听");
    }
    public static void Stop(){
        if(!registered)return;
        stopping=true;
        for(int i=0;i<15&&!Done;i++)Thread.Sleep(5);
        VBVMR_AudioCallbackStop();VBVMR_AudioCallbackUnregister();
        registered=false;port=-1;
    }
    static unsafe int Render(IntPtr user,int cmd,IntPtr p,int unused){
        if(cmd!=11)return 0;
        int* a=(int*)p;int sr=a[0],n=a[1],channels=a[3];
        float** w=(float**)(a+4)+128;
        if(channels<24||channels>128||n<=0)return 0;
        lastTick=Environment.TickCount;
        for(int i=0;i<channels;i++)for(int j=0;j<n;j++)w[i][j]=0;
        if(sr!=48000){port=-1;return 0;}
        int k=port;
        if(k<0)return 0;
        for(int j=0;j<n;j++){
            float value=source[position++];
            if(stopping)value*=1f-fade++/480f;
#if !SILENCE_ONLY
            w[k][j]=value;
            if(pair)w[k+1][j]=value;
#endif
            if(position>=count||fade>=480){port=-1;break;}
        }
        return 0;
    }
}
