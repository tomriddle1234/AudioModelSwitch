using System;
using System.IO;
using System.Text;
using System.Diagnostics;
using System.Threading;
using System.Collections.Generic;

class Test:Mix {
    static string dir,source,output;
    static int runs;
    static bool report;
    const int Step=1200;
    static void Assert(bool ok,string why){if(!ok)throw new Exception(why);}
    static void Input(int frames,Func<int,int,short> sample){
        using(var w=new BinaryWriter(File.Create(source))){
            w.Write(Encoding.ASCII.GetBytes("RIFF"));w.Write(36+frames*16);
            w.Write(Encoding.ASCII.GetBytes("WAVEfmt "));w.Write(16);w.Write((short)1);w.Write((short)8);
            w.Write(48000);w.Write(48000*16);w.Write((short)16);w.Write((short)16);
            w.Write(Encoding.ASCII.GetBytes("data"));w.Write(frames*16);
            for(int i=0;i<frames;i++)for(int j=0;j<8;j++)w.Write(sample(i,j));
        }
    }
    static short[] Run(int m,int bus,string guid=""){
        string value=Snapshot(m);Native.Publish(value);
        var info=new ProcessStartInfo(Native.Folder+"Benchmark.exe","--nopause --devicename Voicemeeter --connectionname \"Output A"+bus+
            "\" --batchsize 512 -i \""+source+"\" -o \""+output+"\" "+guid){
            CreateNoWindow=true,UseShellExecute=false,RedirectStandardOutput=true};
        using(var p=Process.Start(info)){
            string lines=p.StandardOutput.ReadToEnd();p.WaitForExit();
            Assert(p.ExitCode==0,lines);
            if(report){
                foreach(string line in lines.Split('\n'))if(line.Contains("CPU load")||line.Contains("Max output"))Console.WriteLine(line.Trim());
                Assert(lines.Contains("samples clipped")==SplitEnabled(m),"stereo peak behavior");
            }
        }
        runs++;byte[] b=File.ReadAllBytes(output);
        int pos=12;
        while(pos+8<=b.Length&&Encoding.ASCII.GetString(b,pos,4)!="data")pos+=8+BitConverter.ToInt32(b,pos+4);
        int len=BitConverter.ToInt32(b,pos+4);
        Assert(len==new FileInfo(source).Length-44,"Unexpected output length");
        short[] a=new short[len/2];Buffer.BlockCopy(b,pos+8,a,0,len);
        File.Delete(output);return a;
    }
    static void ModeSettings(){
        string pref=Path.Combine(dir,"surround-wdm.ini");
        Assert(!TrialEnabled(pref),"missing file must preserve WDM");
        foreach(string value in new[]{"original","480","", "bad"}){
            File.WriteAllText(pref,value);
            Assert(TrialEnabled(pref)==(value=="480"),"WDM opt-in");
        }
        File.Delete(pref);
        foreach(int original in new[]{480,512,960,1024}){
            foreach(bool enable in new[]{false,true}){
                trial480=enable;
                foreach(int m in new[]{0,1,2,3,4,5,2,0})
                    Assert(TargetWdm(m,original)==(enable&&(m==1||m==2)?480:original),"WDM mode isolation");
            }
        }
        trial480=false;
        Console.WriteLine("PASS WDM 480 opt-in and original buffer selection");
        string path=Path.Combine(dir,"crossover.ini");
        try{
            foreach(var legacy in new[]{"","95,7,8,9,True","95,75,1,2,3,7,8,9,True"}){
                if(legacy!="")File.WriteAllLines(path,legacy.Split(','));
                LoadSettings(path);
                Assert(!SplitEnabled(1)&&!SplitEnabled(2)&&SplitEnabled(3),"initial split states");
                if(legacy!="")Assert(frequency==95&&frontDelay==7&&centerDelay==8&&sideDelay==9&&reverse,"migration");
            }
            for(int mask=0;mask<8;mask++){
                for(int m=1;m<=3;m++)SetSplit(m,(mask&(1<<(m-1)))!=0);
                SaveSettings(path);
                for(int m=0;m<=4;m++)SetSplit(m,!SplitEnabled(m));
                LoadSettings(path);
                foreach(int m in new[]{3,1,2,4,5,0,2,3,1}){
                    bool on=m>=1&&m<=3&&(mask&(1<<(m-1)))!=0;
                    string[] tail={",0,0,0,0",",1,7,8,9",",1,7,0,9",",0,7,0,0",",0,7,0,0",",1,0,0,9"};
                    Assert(Snapshot(m)==m+","+(on?95:0)+tail[m],"independent crossover "+mask+" / "+m);
                }
            }
            Console.WriteLine("PASS crossover defaults, legacy migration and all 8 independent saved combinations");
        }finally{File.Delete(path);LoadSettings(path);}
    }
    static void Matrix(){
        Input(Step*8+2400,(i,j)=>(short)(i==j*Step?4096:0));
        for(int m=1;m<=3;m++)SetSplit(m,false);
        frontDelay=5;centerDelay=11;sideDelay=17;
        foreach(int m in new[]{1,2,3,4}){
            foreach(bool rev in new[]{false,true}){
                reverse=rev;
                for(int b=1;b<=3;b++)if(Used(m,b)){
                    var a=Run(m,b);
                    int d=(b==1?frontDelay:b==2?centerDelay:sideDelay)*48;
                    for(int i=0;i<a.Length;i++){
                        int offset=i/8-d,ch=i%8,k=offset/Step;
                        bool on=false;
                        if(offset>=0&&offset%Step==0&&k<8){
                            if(b==1)on=k<2?ch==k:k==2?m>1&&ch<2:k==3?m<4&&(ch==2||ch==3):m>=3&&ch==k%2;
                            if(b==2)on=k==2&&ch<2;
                            if(b==3)on=k>=4&&ch==((k%2)^(rev?1:0));
                        }
                        if(Math.Abs(a[i]-(on?4096:0))>1)throw new Exception("matrix "+m+" bus "+b+" reverse "+rev+" frame "+i/8+" ch "+ch+" value "+a[i]);
                    }
                }
            }
        }
        foreach(bool rev in new[]{false,true}){
            reverse=rev;
            foreach(int bus in new[]{1,2,3}){
                var a=Run(RearOnly,bus);
                for(int i=0;i<a.Length;i++){
                    int offset=i/8-sideDelay*48,ch=i%8,k=offset/Step;
                    bool on=bus==3&&offset>=0&&offset%Step==0&&k<8&&ch<2&&k!=3&&
                        (k==2||ch==((k%2)^(rev?1:0)));
                    if(Math.Abs(a[i]-(on?4096:0))>1)throw new Exception("Rear only "+bus+" swap "+rev+" sample "+i);
                }
            }
        }
        Console.WriteLine("PASS rear only: A1 and A2 silent, no LFE, A3 8-channel fold, swap and delay");
        Destinations();
        frontDelay=centerDelay=sideDelay=0;reverse=false;
        Input(48000,(i,j)=>(short)(((i*73+j*139)%3001)-1500));
        var stereo=Run(4,1);var rear=Run(RearOnly,3);
        for(int i=0;i<rear.Length;i++)Assert(Math.Abs(stereo[i]-rear[i])<=1,"rear vs 2.0 full band");
        Console.WriteLine("PASS rear full-range matches 2.0 over 48000 frames");
    }
    static void Destinations(){
        int[] buses={0,7,5,1,1,4};
        for(int m=0;m<buses.Length;m++)for(int b=1;b<=3;b++)
            Assert(Used(m,b)==((buses[m]&(1<<(b-1)))!=0),"bus map");
        Assert(Native.OutputArgs(RearOnly)=="\"Output A3\"","rear APO client");
        for(int ch=0;ch<6;ch++){
            Assert(Audition.Allowed(RearOnly,ch)==(ch>=4),"rear audition isolation");
            if(ch>=4)foreach(bool swap in new[]{false,true})
                Assert(Audition.Destination(RearOnly,ch,swap)==16+((ch-4)^(swap?1:0)),"rear pair");
        }
        foreach(int m in new[]{1,2,3,4})foreach(bool rev in new[]{false,true}){
            int[] expect={0,1,m==1?8:0,2,m<=2?(rev?17:16):0,m<=2?(rev?16:17):1};
            for(int t=0;t<6;t++)if(t!=3||m<4)
                Assert(Audition.Destination(m,t,rev)==expect[t],"test destination");
        }
        Console.WriteLine("PASS output buses and 50 audition destinations");
    }
    static void Response(){
        for(int m=1;m<=3;m++)SetSplit(m,true);
        foreach(int fc in new[]{40,85,120}){
            frequency=fc;
            int[] f={20,fc,500};
            Input(4*48000,(i,j)=>(short)(i>=144000?(i==159000&&j==3?8192:0):
                j<2?Math.Round(8192*Math.Sin(2*Math.PI*f[i/48000]*i/48000)):0));
            foreach(int m in new[]{1,2,3,4}){
                var a=Run(m,1);
                for(int k=0;k<3;k++){
                    double h=0,l=0,sum=0;
                    for(int i=k*48000+24000;i<(k+1)*48000;i++){
                        int j=i*8;
                        Assert(a[j]==a[j+1]&&a[j+2]==a[j+3],"pair");
                        double x=a[j]/8192.0,y=a[j+2]/8192.0;
                        h+=x*x;l+=y*y;sum+=(x+y)*(x+y);
                    }
                    h=Math.Sqrt(h/12000);l=Math.Sqrt(l/12000);sum=Math.Sqrt(sum/12000);
                    double expected=m==4?1:1/(1+Math.Pow(Math.Tan(Math.PI*fc/48000)/Math.Tan(Math.PI*f[k]/48000),4));
                    if(m==1&&fc==85)Console.WriteLine("{0} Hz  HP {1:F5}  LP {2:F5}  sum {3:F5}",f[k],h,l,sum);
                    Assert(Math.Abs(h-expected)<0.002&&Math.Abs(l+expected-1)<0.002&&Math.Abs(sum-1)<0.002,"response "+m+" "+fc+" "+f[k]+" "+h+" "+l);
                }
                for(int i=158000;i<160000;i++)for(int j=0;j<8;j++){
                    int target=i==159000&&m<4&&(j==2||j==3)?8192:0;
                    Assert(Math.Abs(a[i*8+j]-target)<=1,"LFE path");
                }
            }
        }
        Console.WriteLine("40 / 85 / 120 Hz LR4 response, sum, 2.0 bypass and unfiltered LFE OK");
    }
    static void StereoCrest(){
        frequency=85;
        Input(48000*6,(i,j)=>{
            double t=2*Math.PI*200*i/48000;
            return j>1?(short)0:(short)Math.Round(32768*Math.Min(1.0,i/4800.0)*(Math.Sin(t)+.17*Math.Sin(3*t)));
        });
        report=true;
        foreach(bool on in new[]{false,true}){
            SetSplit(1,on);
            Console.WriteLine("A1 stereo crest, 85 Hz split="+on);Run(1,1);
        }
        report=false;
    }
    static void Reference(){
        foreach(bool bass in new[]{false,true}){
            double sum=0;var samples=Audition.Samples(bass?3:0);
            foreach(double sample in samples)sum+=sample*sample;
            Assert(samples.Length==288000,"length");
            double db=10*Math.Log10(sum/288000);
            Console.WriteLine("Reference {0} {1:F4} dBFS",bass?"bass":"main",db);
            Assert(Math.Abs(db+23.602)<.01,"Reference");
        }
    }
    static void BalanceTests(){
        string path=Path.Combine(dir,"balance.local.json");
        var b=RearBalance.Load(path);
        Assert(!b.Active&&b.Db==0&&b.Percent==100,"balance defaults");
        b.enabled=true;
        foreach(double z in new[]{4.0,6.0,8.0}){
            b.impedance=z;b.Ohms=1.5;
            Assert(Math.Abs(b.Percent-100*z/(z+1.5))<1e-8,"cable ratio");
            double db=b.Db;
            b.Db=db;
            Assert(Math.Abs(b.Ohms-1.5)<1e-8,"dB round trip");
            double pct=b.Percent;b.Percent=pct;
            Assert(Math.Abs(b.Ohms-1.5)<1e-8,"round trip");
            Console.WriteLine("1.50 ohm / {0} ohm: {1:F2} dB, {2:F2}%",z,db,b.Percent);
        }
        b.output=1;
        try{
            b.Save(path);b.Save(path);
            var copy=RearBalance.Load(path);
            Assert(copy.enabled&&copy.output==1&&copy.impedance==8&&copy.ratio==b.ratio,"balance stored");
            foreach(double invalid in new[]{0,1.01,double.NaN,double.PositiveInfinity,.01}){
                copy.ratio=invalid;
                try{copy.Validate();throw new Exception("invalid balance accepted");}
                catch(InvalidDataException){}
            }
        }finally{File.Delete(path);}
        const string eq="Bus[2].EQ.", left=eq+"channel[0].Trim",right=eq+"channel[1].Trim", power=eq+"on";
        var v=new Dictionary<string,float>{{left,0},{right,0},{power,0}};
        int writes=0;
        bool fail=false;
        var t=new RearTrim(key=>{
            Assert(key.StartsWith(eq),"read outside A3");
            return v.ContainsKey(key)?v[key]:key.EndsWith(".on")?1:0;
        },(key,value)=>{
            Assert(key==left||key==right||key==power,"write outside A3 trim");
            if(fail&&key==power){fail=false;throw new IOException("write failed");}
            v[key]=value;writes++;
        },()=>{});
        t.Apply(1,new RearBalance());
        foreach(int m in new[]{0,3,4})t.Apply(m,b);
        Assert(writes==0,"bypass must not touch EQ");
        foreach(int m in new[]{1,2,5})foreach(int pin in new[]{0,1})foreach(bool swapped in new[]{false,true}){
            b.output=pin;
            Assert(Audition.Destination(m,4+b.Side(swapped),swapped)==16+pin,"physical channel lock");
            t.Apply(m,b);
            Assert(v[power]==1&&v[pin==0?right:left]==0&&Math.Abs(v[pin==0?left:right]-b.Db)<.0001,"A3 only");
            int count=writes;t.Apply(m,b);
            Assert(writes==count,"no double attenuation");
        }
        t.Apply(3,b);
        Assert(v[power]==0&&v[left]==0&&v[right]==0,"restore on stereo");
        v[eq+"channel[0].cell[1].gain"]=2;
        try{t.Apply(1,b);}catch(Exception ex){Assert(ex.Message.Contains("旁路"),"unexpected guard");}
        Assert(v[power]==0&&v[right]==0,"protect bypassed EQ");
        v[eq+"channel[0].cell[1].gain"]=0;
        fail=true;
        try{t.Apply(1,b);throw new Exception("missing write error");}catch(IOException){}
        Assert(v[power]==0&&v[left]==0&&v[right]==0,"restore partial write");
        v[power]=1;v[left]=-.25f;v[right]=-3;
        b.Db=-1.23;t.Apply(2,b);b.Db=-1.24;t.Apply(5,b);
        Assert(v[left]==-.25f&&Math.Abs(v[right]+4.24)<.0001,"fine steps relative to saved EQ");
        b.Percent=99.99;t.Apply(5,b);
        Assert(Math.Abs(v[right]+3-b.Db)<.00001,"fine amplitude step");
        b.enabled=false;t.Apply(5,b);
        Assert(v[power]==1&&v[left]==-.25f&&v[right]==-3,"restore active EQ");
        Console.WriteLine("PASS A3 trim, channel lock, mode isolation, save, bypass and rollback (mock Remote API)");
    }
    static int Offline(){
        dir=Path.Combine(Path.GetTempPath(),"AMS-"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try{
            ModeSettings();Destinations();BalanceTests();
            Audition.Stop();
            Assert(!Audition.MainLoaded&&!Audition.BassLoaded,"no samples before audition");
            Audition.Samples(0);
            Assert(Audition.MainLoaded&&!Audition.BassLoaded,"lazy bass");
            Reference();
            Console.WriteLine("PASS offline checks, no mixer or APO connection");
            return 0;
        }catch(Exception ex){Console.WriteLine(ex);return 1;}
        finally{Directory.Delete(dir);}
    }
    [STAThread]static int Main(string[] args){
        if(args.Length>0)return args.Length==1&&args[0]=="--offline"?Offline():2;
        bool first;
        using(var mutex=new Mutex(true,@"Local\AudioModelSwitch.Native",out first)){
            if(!first||Process.GetProcessesByName("VoicemeeterClient").Length>0){
                Console.WriteLine("APO client in use. Skipping registry test to protect live audio.");return 2;
            }
            Native.Verify();
            dir=Path.Combine(Path.GetTempPath(),"AMS-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(dir);
            source=Path.Combine(dir,"in.wav");output=Path.Combine(dir,"out.wav");
            string old=Native.State;
            try{
                ModeSettings();Matrix();Response();Reference();StereoCrest();
                Input(1200,(i,j)=>(short)(i==j?4096:0));
                foreach(var a in new[]{Run(0,1),Run(1,1,"--guid {11111111-1111-1111-1111-111111111111}")})
                    for(int i=0;i<a.Length;i++)Assert(Math.Abs(a[i]-(i/8==i%8?4096:0))<=1,"isolation");
                Console.WriteLine("PASS "+runs+" actual Equalizer APO offline renders including bypass isolation");
                return 0;
            }catch(Exception ex){Console.WriteLine(ex);return 1;}
            finally{
                Native.Publish(old);
                File.Delete(source);File.Delete(output);Directory.Delete(dir);
            }
        }
    }
}
