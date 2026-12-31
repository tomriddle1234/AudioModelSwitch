using System;
using System.Drawing;
using System.Windows.Forms;

sealed class BalanceDialog : Form {
    static readonly Color Bg=Color.FromArgb(25,30,35),Panel=Color.FromArgb(36,43,50),
        Ink=Color.FromArgb(232,237,241),Muted=Color.FromArgb(163,174,185),
        Aqua=Color.FromArgb(87,226,202),Gold=Color.FromArgb(255,182,96);
    readonly RearBalance original,draft;
    readonly bool swapped,preview;
    readonly Button enable,left,right;
    readonly NumericUpDown impedance,cable,gain,percent;
    readonly Label status,summary;
    readonly Timer debounce=new Timer{Interval=140};
    bool editing;

    public BalanceDialog(bool reverse,float scale,bool render){
        preview=render;swapped=reverse;
        original=Mix.balance;draft=original.Copy();
        if(render){draft.Ohms=1.5;draft.enabled=true;}
        AutoScaleMode=AutoScaleMode.None;BackColor=Bg;ForeColor=Ink;
        StartPosition=FormStartPosition.CenterParent;ShowInTaskbar=false;
        Text="环绕平衡  /  Audio Model Switch";
        MinimizeBox=MaximizeBox=false;FormBorderStyle=FormBorderStyle.FixedDialog;
        ClientSize=new Size(600,432);
        Font=new Font("Microsoft YaHei UI",14*scale,FontStyle.Regular,GraphicsUnit.Pixel);
        Caption("环绕平衡",24,14,142,38,Ink).Font=new Font(Font.FontFamily,23*scale,FontStyle.Bold,GraphicsUnit.Pixel);
        Caption("Voicemeeter   /   A3   ·   S/PDIF",152,17,290,34,Aqua);
        enable=ActionButton("",462,16,114,36);
        Caption("选择较响的一侧，按面板 SL / SR 试听位置判断",24,64,550,25,Muted);
        left=ActionButton("SL   左环绕",24,96,270,42);
        right=ActionButton("SR   右环绕",306,96,270,42);
        impedance=Field("副箱标称阻抗  Ω",24,1,32,1,scale);
        cable=Field("往返线阻  Ω",165,0,480,.01m,scale);
        gain=Field("增益  dB",306,-24,0,.01m,scale);
        percent=Field("保留幅度  %",447,6.31m,100,.01m,scale);
        summary=Caption("",24,238,552,44,Aqua);
        summary.BackColor=Panel;summary.TextAlign=ContentAlignment.MiddleCenter;
        Caption("线阻按正负两根线合计。换算值仅供估算，可直接微调 dB 或幅度。",24,290,552,28,Muted);
        status=Caption("",24,319,552,42,Gold);
        var example=ActionButton("填入 1.50 Ω",24,372,135,38);
        var zero=ActionButton("归零",169,372,82,38);
        var cancel=ActionButton("取消",354,372,94,38);
        var save=ActionButton("保存",458,372,118,38);
        Style(save,true);
        cancel.DialogResult=DialogResult.Cancel;CancelButton=cancel;AcceptButton=save;
        enable.Click+=(s,e)=>{draft.enabled=!draft.enabled;UpdateFields();};
        left.Click+=(s,e)=>{draft.output=swapped?1:0;UpdateFields();};
        right.Click+=(s,e)=>{draft.output=swapped?0:1;UpdateFields();};
        example.Click+=(s,e)=>{draft.Ohms=1.5;UpdateFields();};
        zero.Click+=(s,e)=>{draft.Db=0;UpdateFields();};
        foreach(var n in new[]{impedance,cable,gain,percent})n.ValueChanged+=Edit;
        debounce.Tick+=(s,e)=>Apply();
        save.Click+=(s,e)=>{
            if(preview||!ValidateChildren()||!Apply())return;
            try{draft.Save(RearBalance.FileName);DialogResult=DialogResult.OK;}
            catch(Exception ex){status.Text="保存失败："+ex.Message;}
        };
        FormClosed+=(s,e)=>{
            debounce.Stop();
            if(!preview&&DialogResult!=DialogResult.OK&&Mix.balance!=original)Mix.ApplyBalance(original);
        };
        UpdateFields(false);
        if(scale!=1)Scale(new SizeF(scale,scale));
    }
    protected override void Dispose(bool disposing){
        if(disposing)debounce.Dispose();
        base.Dispose(disposing);
    }
    Label Caption(string text,int x,int y,int w,int h,Color color){
        var l=new Label{Text=text,ForeColor=color,TextAlign=ContentAlignment.MiddleLeft};
        l.SetBounds(x,y,w,h);Controls.Add(l);return l;
    }
    Button ActionButton(string text,int x,int y,int w,int h){
        var b=new Button{Text=text,FlatStyle=FlatStyle.Flat,Cursor=Cursors.Hand};
        b.SetBounds(x,y,w,h);Style(b,false);Controls.Add(b);return b;
    }
    static void Style(Button b,bool selected){
        b.ForeColor=selected?Bg:Ink;b.BackColor=selected?Aqua:Panel;
        b.FlatAppearance.BorderColor=selected?Aqua:Color.FromArgb(63,75,85);
        b.FlatAppearance.MouseOverBackColor=selected?Color.FromArgb(137,238,218):Color.FromArgb(52,66,74);
    }
    NumericUpDown Field(string title,int x,decimal min,decimal max,decimal step,float scale){
        Caption(title,x,154,134,26,Muted);
        var n=new NumericUpDown{Minimum=min,Maximum=max,Increment=step,DecimalPlaces=2,
            BorderStyle=BorderStyle.FixedSingle,BackColor=Panel,ForeColor=Ink,AccessibleName=title,
            TextAlign=HorizontalAlignment.Center,Font=new Font("Consolas",21*scale,FontStyle.Bold,GraphicsUnit.Pixel)};
        n.SetBounds(x,186,129,36);Controls.Add(n);return n;
    }
    void Edit(object sender,EventArgs e){
        if(editing)return;
        if(sender==impedance){
            double r=draft.Ohms;
            draft.impedance=(double)impedance.Value;draft.Ohms=r;
        }else if(sender==cable)draft.Ohms=(double)cable.Value;
        else if(sender==gain)draft.Db=(double)gain.Value;
        else draft.Percent=(double)percent.Value;
        if(draft.Db< -24)draft.Db=-24;
        UpdateFields();
    }
    void UpdateFields(bool changed=true){
        editing=true;
        impedance.Value=(decimal)draft.impedance;
        cable.Maximum=Math.Floor((decimal)(draft.impedance*(Math.Pow(10,1.2)-1))*100)/100;
        cable.Value=Math.Min(cable.Maximum,Math.Round((decimal)draft.Ohms,2));
        gain.Value=Math.Round((decimal)draft.Db,2);
        percent.Value=Math.Round((decimal)draft.Percent,2);
        bool sl=draft.Side(swapped)==0;
        Style(left,sl);Style(right,!sl);Style(enable,draft.enabled);
        enable.Text=draft.enabled?"平衡已启用":"平衡已关闭";
        string db=draft.Active?draft.Db.ToString("F2"):"0.00";
        summary.Text="SL    "+(sl?db:"0.00")+" dB                 |                 SR    "+(sl?"0.00":db)+" dB";
        editing=false;
        ShowStatus();
        if(changed&&!preview){debounce.Stop();debounce.Start();}
    }
    void ShowStatus(){
        status.Text=!preview&&Mix.balanceError!=""?Mix.balanceError:
            !draft.enabled?"已旁路。开启平衡后才会衰减选中的一侧。":
            preview||Mix.Used(Mix.mode,3)?"当前模式可实时试听，取消将恢复原设置。":
            "保存后在 5.1、4.1 和仅后环绕模式生效。当前输出不变。";
    }
    bool Apply(){
        debounce.Stop();
        if(preview)return false;
        Mix.ApplyBalance(draft.Copy());
        ShowStatus();
        return Mix.balanceError=="";
    }
}
