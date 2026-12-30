using System;
using System.Threading;
using System.Diagnostics;
// Only run on this system with L6 as the default and Banana closed. No audio is generated.
class CheckWdm:Mix {
    static void VerifyMode(int m,int expected){
        Select(m,false);Thread.Sleep(250);VBVMR_IsParametersDirty();
        Console.WriteLine("mode {0} trial {1} WDM {2} ASIO option {3} sends {4}{5}{6} state {7}",m,trial480,Get("Option.buffer.wdm"),Get("Option.buffer.asio"),Get("Strip[3].A1"),Get("Strip[3].A2"),Get("Strip[3].A3"),Native.State);
        if(Default(0)!=l6||Default(1)!=l6||CurrentWdm!=expected||Get("Option.buffer.wdm")!=expected||
           Get("Option.buffer.asio")!=0||!Healthy||Native.State!=Snapshot(m)) throw new Exception("Mode check failed");
    }
    [STAThread]static int Main(){
        if(Default(0)!=l6||Default(1)!=l6||Native.State!=Native.Idle||
           Process.GetProcessesByName("voicemeeterpro_x64").Length>0||
           Process.GetProcessesByName("VoicemeeterClient").Length>0)return 3;
        LoadSettings("crossover.ini");
        trial480=true; // This diagnostic explicitly opts in. Normal starts retain the original size.
        try{
            VerifyMode(2,480);VerifyMode(1,480);
            trial480=false;VerifyMode(1,512);
            trial480=true;VerifyMode(2,480);
            VerifyMode(3,512);VerifyMode(4,512);VerifyMode(2,480);
        }finally{Stop();Thread.Sleep(1300);}
        Console.WriteLine("Restored WDM {0}, direct {1}, client {2}",CurrentWdm,Default(0)==l6&&Default(1)==l6,Native.State);
        return CurrentWdm==512&&Default(0)==l6&&Default(1)==l6&&Native.State==Native.Idle?0:1;
    }
}
