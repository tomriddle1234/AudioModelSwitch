using System;
using System.Threading;
using System.Diagnostics;
// Hardware integration check, explicitly invoked. Never build this entry point with audible tests.
class CheckNative:Mix {
    [STAThread] static int Main(){
        if(Default(0)!=l6||Default(1)!=l6||Process.GetProcessesByName("AudioModelSwitch").Length>0||
           Process.GetProcessesByName("VoicemeeterClient").Length>0) return 3;
        try{
            frontDelay=5;centerDelay=8;sideDelay=11;
            foreach(int m in new[]{1,2,3,4,1}){
                SetSplit(m,m!=4);reverse=m==2;
                Select(m,true);
                if(Default(0)!=vm||Default(1)!=vm)throw new Exception("Default selection failed");
                Console.WriteLine("mode "+m+" connected "+Healthy+"  "+Native.State+" sends "+Get("Strip[3].A1")+Get("Strip[3].A2")+Get("Strip[3].A3"));
                if(!Healthy)throw new Exception("Missing client");
                if(m==1)Console.WriteLine(Read("Bus[0].device.name")+" | "+Read("Bus[1].device.name")+" | "+Read("Bus[2].device.name"));
                Thread.Sleep(200);
                Poll();
            }
            frequency=95;RefreshSettings();
            if(!Healthy||Native.State!=Snapshot(mode))throw new Exception("APO setting change failed");
            frequency=85;RefreshSettings();
#if SILENCE_ONLY
            for(int i=0;i<6;i++){
                TestPort(i);
                int stamp=Audition.lastTick;
                Thread.Sleep(420);
                if(Audition.Done||stamp==Audition.lastTick||Native.Running)throw new Exception("Silent test failed");
                Console.WriteLine("Silent test "+i+" active, no APO overlap");
                Poll();
            }
            Thread.Sleep(6400);Poll();
            if(Audition.Active||!Healthy)throw new Exception("Test timeout recovery failed");
            Console.WriteLine("program restored "+Native.State);
#endif
            return 0;
        }catch(Exception ex){Console.WriteLine(ex);return 1;}
        finally{
            Stop();Thread.Sleep(500);
            Console.WriteLine("Back on L6 "+(Default(0)==l6&&Default(1)==l6)+" | APO "+Native.State);
        }
    }
}
