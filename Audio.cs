using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
[ComImport,Guid("a95664d2-9614-4f35-a746-de8db63617e6"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface Enumerator{
 void Enum(int f,int s,out IntPtr p);
 void Default(int f,int role,out Device d);
 void Get([MarshalAs(UnmanagedType.LPWStr)]string id,out Device d);
}
[ComImport,Guid("d666063f-1587-4e43-81f1-b948e807363f"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface Device{
 void Activate();void Store();void Id([MarshalAs(UnmanagedType.LPWStr)]out string id);void State(out int s);
}
[ComImport,Guid("f8679f50-850a-41cf-9c72-430f290290c8"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface Policy{
 void Mix([MarshalAs(UnmanagedType.LPWStr)]string id,out IntPtr p);
 void Format([MarshalAs(UnmanagedType.LPWStr)]string id,int def,out IntPtr p);
 void Reset();
 void SetFormat([MarshalAs(UnmanagedType.LPWStr)]string id,IntPtr device,IntPtr mix);
 void gp();void sp();void gm();void sm();void gv();void sv();
 void Default([MarshalAs(UnmanagedType.LPWStr)]string id,int role);
}
[DataContract]
sealed class DeviceConfig {
    [DataMember] public string voicemeeterInputId {get;private set;}
    [DataMember] public string mainOutputId {get;private set;}
    [DataMember] public string centerOutputId {get;private set;}
    [DataMember] public string surroundOutputId {get;private set;}
    [DataMember] public string mainAsio {get;private set;}
    [DataMember] public string centerWdm {get;private set;}
    [DataMember] public string surroundWdm {get;private set;}
    public static readonly Lazy<DeviceConfig> Local=new Lazy<DeviceConfig>(()=>
        Load(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"devices.local.json")));

    static string Endpoint(string id){
        const string prefix="{0.0.0.00000000}.";
        Guid guid;
        id=(id??"").Trim();
        if(!id.StartsWith(prefix,StringComparison.Ordinal)||
           !Guid.TryParseExact(id.Substring(prefix.Length),"B",out guid)||guid==Guid.Empty)
            throw new InvalidDataException("请填写有效的 Windows 播放设备 ID。");
        return prefix+guid.ToString("B");
    }
    public static DeviceConfig Load(string path){
        if(!File.Exists(path))throw new FileNotFoundException("请复制 devices.example.json 为 devices.local.json 并填写设备信息。");
        DeviceConfig c;
        using(var data=new MemoryStream(Encoding.UTF8.GetBytes(File.ReadAllText(path))))
            c=(DeviceConfig)new DataContractJsonSerializer(typeof(DeviceConfig)).ReadObject(data);
        if(c==null)throw new InvalidDataException("配置文件为空。");
        c.voicemeeterInputId=Endpoint(c.voicemeeterInputId);
        c.mainOutputId=Endpoint(c.mainOutputId);
        c.centerOutputId=Endpoint(c.centerOutputId);
        c.surroundOutputId=Endpoint(c.surroundOutputId);
        if(new[]{c.voicemeeterInputId,c.mainOutputId,c.centerOutputId,c.surroundOutputId}.Distinct().Count()!=4)
            throw new InvalidDataException("四个播放设备 ID 不能重复。");
        if(new[]{c.mainAsio,c.centerWdm,c.surroundWdm}.Any(string.IsNullOrWhiteSpace)||
           string.Equals(c.centerWdm,c.surroundWdm,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("请检查 ASIO 和两路 WDM 的设备名。");
        return c;
    }
}
class Audio {
 protected static DeviceConfig Config {get{return DeviceConfig.Local.Value;}}
 public static string vm {get{return Config.voicemeeterInputId;}}
 public static string l6 {get{return Config.mainOutputId;}}
 public static string tv {get{return Config.centerOutputId;}}
 public static string sp {get{return Config.surroundOutputId;}}
 static Enumerator en=(Enumerator)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("bcde0395-e52f-467c-8e3d-c4579291692e")));
 static Policy pol=(Policy)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("870af99c-171d-4f9e-af0d-e63df40c2bc9")));
 public static string Default(int role){
 Device d=null;
 try{en.Default(0,role,out d);string id;d.Id(out id);return id;}
 finally{if(d!=null)Marshal.ReleaseComObject(d);}
 }
 public static bool Active(string id){
 Device d=null;
 try{en.Get(id,out d);int s;d.State(out s);return s==1;}catch{return false;}
 finally{if(d!=null)Marshal.ReleaseComObject(d);}
 }
 public static void Set(string id,int role){if(Active(id)&&Default(role)!=id)pol.Default(id,role);}
 public static byte[] Format(bool mix){IntPtr p;if(mix)pol.Mix(vm,out p);else pol.Format(vm,0,out p);try{byte[] b=new byte[18+Marshal.ReadInt16(p,16)];Marshal.Copy(p,b,0,b.Length);return b;}finally{Marshal.FreeCoTaskMem(p);}}
 public static unsafe void Apply(byte[] d,byte[] m){fixed(byte* a=d,b=m)pol.SetFormat(vm,(IntPtr)a,(IntPtr)b);}
 public static byte[] Channels(byte[] b,int n,int mask){if(b.Length!=40||b[0]!=254)throw new Exception("虚拟输入格式异常");b[2]=(byte)n;b[12]=(byte)(n*b[14]/8);BitConverter.GetBytes(b[12]*BitConverter.ToInt32(b,4)).CopyTo(b,8);BitConverter.GetBytes(mask).CopyTo(b,20);return b;}
 public const string dll=@"C:\Program Files (x86)\VB\Voicemeeter\VoicemeeterRemote64.dll";
 [DllImport(dll)]public static extern int VBVMR_Login();
 [DllImport(dll)]public static extern int VBVMR_Logout();
 [DllImport(dll)]public static extern int VBVMR_RunVoicemeeter(int type);
 [DllImport(dll)]public static extern int VBVMR_GetVoicemeeterType(out int type);
 [DllImport(dll)]public static extern int VBVMR_IsParametersDirty();
 [DllImport(dll)]public static extern int VBVMR_Output_GetDeviceNumber();
 [DllImport(dll,ExactSpelling=true,CharSet=CharSet.Unicode)]public static extern int VBVMR_Output_GetDeviceDescW(int i,out int type,StringBuilder name,StringBuilder id);
 [DllImport(dll,ExactSpelling=true,CharSet=CharSet.Unicode)]public static extern int VBVMR_SetParameterStringW([MarshalAs(UnmanagedType.LPStr)]string key,string val);
 [DllImport(dll)]public static extern int VBVMR_SetParameterFloat(string key,float val);
 [DllImport(dll)]public static extern int VBVMR_GetParameterFloat(string key,out float val);
 [DllImport(dll,ExactSpelling=true,CharSet=CharSet.Unicode)]public static extern int VBVMR_GetParameterStringW([MarshalAs(UnmanagedType.LPStr)]string key,StringBuilder val);
 public static string Read(string key){var b=new StringBuilder(1024);int x=VBVMR_GetParameterStringW(key,b);return x==0?b.ToString():"err"+x;}
 public static void Str(string key,string s){int r=VBVMR_SetParameterStringW(key,s);if(r!=0)throw new Exception(key+" "+r);}
 public static void Num(string key,float v){int r=VBVMR_SetParameterFloat(key,v);if(r!=0)throw new Exception(key+" "+r);}
 public static float Get(string key){float v;int r=VBVMR_GetParameterFloat(key,out v);return r==0?v:-999;}
 public static void Devices(){for(int i=0;i<VBVMR_Output_GetDeviceNumber();i++){int type;var name=new StringBuilder(1024);var id=new StringBuilder(1024);VBVMR_Output_GetDeviceDescW(i,out type,name,id);Console.WriteLine(type+" "+name+" "+id);}}
}
