using System;
using System.Threading;
using System.Diagnostics;

#if SILENCE_ONLY
// Exercise the actual client with Windows still using L6. Never compile audible callbacks here.
class CheckRear:Mix {
    static void Require(bool ok,string reason){if(!ok)throw new Exception(reason);}
    static void Check(int m){
        Thread.Sleep(250);
        Require(Healthy&&Native.State==Snapshot(m),"APO state");
        Require(Default(0)==l6&&Default(1)==l6,"default output");
        Require(Get("Option.buffer.wdm")==512&&Get("Option.buffer.asio")==0,"buffer");
        string sends="";
        for(int i=1;i<=3;i++){
            float send=Get("Strip[3].A"+i);
            Require(send==(Used(m,i)?1:0),"A"+i);
            sends+=send;
        }
        Console.WriteLine("mode {0}: {1} send {2} WDM {3} | {4} | {5} | {6}",m,Native.State,sends,CurrentWdm,Read("Bus[0].device.name"),Read("Bus[1].device.name"),Read("Bus[2].device.name"));
        Poll();
    }
    static int ClientId(){return Process.GetProcessesByName("VoicemeeterClient")[0].Id;}
    [STAThread]static int Main(){
        if(Default(0)!=l6||Default(1)!=l6||Native.State!=Native.Idle||
           Process.GetProcessesByName("AudioModelSwitch").Length>0||
           Process.GetProcessesByName("voicemeeterpro_x64").Length>0||
           Process.GetProcessesByName("VoicemeeterClient").Length>0)return 3;
        LoadSettings("crossover.ini");
        trial480=TrialEnabled("surround-wdm.ini");
        if(trial480)return 3;
        try{
            foreach(int m in new[]{4,3,RearOnly,2,1,RearOnly}){
                if(m==1&&!Active(tv)){Console.WriteLine("LG inactive, skipping 5.1");continue;}
                Select(m,false);Check(m);
                int id=ClientId();Select(m,false);Require(id==ClientId(),"unexpected client restart");
                if(m==4){reverse=!reverse;RefreshSettings();Require(id==ClientId(),"inactive parameter");}
                if(m!=RearOnly)continue;
                for(int c=0;c<4;c++)TestPort(c);
                Require(!Audition.Active&&id==ClientId(),"blocked channel");
                for(int c=4;c<=5;c++){
                    TestPort(c);
                    int stamp=Audition.lastTick;Thread.Sleep(400);
                    Require(Audition.Active&&!Audition.Done&&stamp!=Audition.lastTick&&!Native.Running,"silent callback "+c);
                }
                TestPort(-1);Check(m);
                reverse=!reverse;RefreshSettings();Check(m);
            }
            Stop();Thread.Sleep(1500);
            Select(RearOnly,false);Check(RearOnly);
            Require(!Read("Bus[1].device.name").Contains("LG TV"),"HDMI on cold rear start");
        }catch(Exception ex){Console.WriteLine(ex);return 1;}
        finally{Stop();Thread.Sleep(1200);}
        Require(!Native.Running&&Default(0)==l6&&Default(1)==l6&&Native.State==Native.Idle,"restore");
        Console.WriteLine("PASS reuse, mode transitions, silent SL/SR callbacks, restored L6");
        return 0;
    }
}
#endif
