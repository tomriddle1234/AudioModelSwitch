using System;
using System.IO;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Threading;

// The cable model is only a starting estimate. Store one ratio, not three rounded adjustments.
[DataContract]
sealed class RearBalance {
    public const string FileName="balance.local.json";
    [DataMember(IsRequired=true)] public bool enabled;
    [DataMember(IsRequired=true)] public int output; // physical A3 pin, independent of content swap
    [DataMember(IsRequired=true)] public double impedance=8;
    [DataMember(IsRequired=true)] public double ratio=1;
    public double Ohms {
        get{return impedance*(1/ratio-1);}
        set{ratio=impedance/(impedance+value);}
    }
    public double Db {
        get{return 20*Math.Log10(ratio);}
        set{ratio=Math.Pow(10,value/20);}
    }
    public double Percent {
        get{return 100*ratio;}
        set{ratio=value/100;}
    }
    public int Side(bool swapped){return output^(swapped?1:0);}
    public bool Active {get{return enabled&&ratio<1;}}
    public RearBalance Copy(){return (RearBalance)MemberwiseClone();}
    public void Validate(){
        if((output!=0&&output!=1)||!(impedance>=1&&impedance<=32)||
           !(ratio>=Math.Pow(10,-24.0/20)&&ratio<=1))
            throw new InvalidDataException("请检查阻抗和增益，环绕平衡范围为 −24 至 0 dB。");
    }
    public static RearBalance Load(string path){
        if(!File.Exists(path))return new RearBalance();
        using(var file=File.OpenRead(path)){
            var b=(RearBalance)new DataContractJsonSerializer(typeof(RearBalance)).ReadObject(file);
            if(b==null)throw new InvalidDataException("环绕平衡配置为空。");
            b.Validate();
            return b;
        }
    }
    public void Save(string path){
        Validate();
        string temp=path+".tmp";
        using(var file=File.Create(temp))new DataContractJsonSerializer(typeof(RearBalance)).WriteObject(file,this);
        if(File.Exists(path))File.Replace(temp,path,null);
        else File.Move(temp,path);
    }
}

// All processing is in Banana's master EQ, downstream of both pre-master output inserts.
sealed class RearTrim {
    const string Eq="Bus[2].EQ.";
    static readonly string[] Keys={Eq+"channel[0].Trim",Eq+"channel[1].Trim",Eq+"on"};
    readonly Func<string,float> read;
    readonly Action<string,float> write;
    readonly Action refresh;
    float[] original;
    public RearTrim(Func<string,float> get,Action<string,float> set,Action sync){
        read=get;write=set;refresh=sync;
    }
    float[] State(){
        refresh();
        var v=Array.ConvertAll(Keys,k=>read(k));
        if(!(Math.Abs(v[0])<=24&&Math.Abs(v[1])<=24&&(v[2]==0||v[2]==1)))
            throw new Exception("无法读取 Banana A3 的逐声道 Trim 或 EQ 开关。");
        return v;
    }
    void CheckBypassedEq(float[] v){
        if(v[2]==1)return;
        // Never bring a bypassed filter, trim or delay into the user's signal path.
        for(int c=0;c<2;c++){
            string ch=Eq+"channel["+c+"].";
            bool flat=v[c]==0&&read(ch+"Delay")==0;
            for(int k=0;k<6&&flat;k++){
                string cell=ch+"cell["+k+"].";
                float on=read(cell+"on");
                flat=on==0||(on==1&&read(cell+"type")==0&&read(cell+"gain")==0);
            }
            if(!flat)throw new Exception("A3 有旁路的 EQ 设置或无法读取，已保留原设置。");
        }
    }
    void Set(float[] from,float[] to){
        if(to[2]==0&&(from==null||from[2]!=0))write(Keys[2],0);
        for(int i=0;i<2;i++)if(from==null||from[i]!=to[i])write(Keys[i],to[i]);
        if(to[2]==1&&(from==null||from[2]!=1))write(Keys[2],1);
    }
    static bool Matches(float[] a,float[] b,double tolerance=.0001){
        return a[2]==b[2]&&Math.Abs(a[0]-b[0])<tolerance&&Math.Abs(a[1]-b[1])<tolerance;
    }
    public void Apply(int mode,RearBalance balance){
        bool on=Mix.Used(mode,3)&&balance.Active;
        if(!on&&original==null)return;
        balance.Validate();
        var before=State();
        if(original==null)CheckBypassedEq(before);
        var target=(float[])(original??before).Clone();
        if(on){
            target[balance.output]+=(float)balance.Db;
            if(target[balance.output]<-24)throw new Exception("叠加原有 A3 Trim 后低于 −24 dB，请减小衰减。");
            target[2]=1;
        }
        if(original==null)original=before;
        try{
            if(!Matches(before,target)){
                Set(before,target);
                Confirm(target);
            }
            if(!on)original=null;
        }catch{
            // A write may have been accepted even if the readback timed out.
            Set(null,original);
            Confirm(original);
            original=null;
            throw;
        }
    }
    void Confirm(float[] target){
        for(int i=0;i<8;i++){
            if(i>0)Thread.Sleep(15);
            // Allow a readback rounded to hundredths of a dB after the asynchronous write has settled.
            if(Matches(State(),target,i<3?.0001:.00501))return;
        }
        throw new Exception("Banana 未确认 A3 平衡参数，请检查 EQ 设置。");
    }
}
