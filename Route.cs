using System;
using System.Text;
using System.IO;
using System.Threading;
using System.Runtime.InteropServices;
class Route:Audio {
 protected static bool OutputMatches(int bus){
     string expected=bus==0?Config.mainAsio:bus==1?Config.centerWdm:Config.surroundWdm;
     return string.Equals(Read("Bus["+bus+"].device.name"),expected,StringComparison.OrdinalIgnoreCase);
 }
 public static void Setup(bool surround,bool center){
 VBVMR_IsParametersDirty();
 for(int j=0;j<5;j++){string st="Strip["+j+"].";for(int k=1;k<=3;k++)Num(st+"A"+k,0);Num(st+"B1",0);Num(st+"B2",0);}
 for(int j=0;j<3;j++){string b="Bus["+j+"].";Num(b+"mute",0);Num(b+"mode.normal",1);}
 Num("Strip[3].mute",0);
 Str("Bus[0].device.asio",Config.mainAsio); Thread.Sleep(550);
 OpenOutputs(surround,center);
 }
 protected static void OpenOutputs(bool surround,bool center){
 if(center){Str("Bus[1].device.wdm",Config.centerWdm);Thread.Sleep(400);}
 if(surround){Str("Bus[2].device.wdm",Config.surroundWdm);Thread.Sleep(400);}
 }
 public static void FormatVM(int n){int mask=n==6?0x60f:3;Apply(Channels(Format(false),n,mask),Channels(Format(true),n,mask));Thread.Sleep(300);if(Format(false)[2]!=n)throw new Exception("虚拟输入未切到 "+n+" 声道");}
}

