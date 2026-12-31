using System;
using System.IO;
using System.Linq;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using System.Threading;
using System.Runtime.InteropServices;
using System.Collections.Generic;

class MonitorPanel : Form {
    const int AboutButton=41,AboutClose=42,AboutLink=43,BalanceButton=44;
    BalanceDialog editor;
    const string Repository="https://github.com/tomriddle1234/AudioModelSwitch";
    bool about;
    static readonly string[] Modes={"日常直出","5.1 环绕","4.1 环绕","2.1 音箱","2.0 全频","仅后环绕"};
    static readonly string[] Hints={
        "Windows 直连 L6，音量与低音炮由硬件控制。",
        "LG 播放中置，S/PDIF 播放侧环绕，LFE 送至 CH6。",
        "中置折入前置左右，LG 静音，侧环绕与 LFE 保留。",
        "中置和环绕折入前置左右，LFE 单独送至 CH6。",
        "中置与环绕折入左右主箱，舍弃 LFE，主箱保留全频。",
        "仅光纤输出全频立体声，主箱、中置和低音炮静音。"};
    static readonly string[] Names={"分频点","高低通联动","CH6 电平","中置电平","环绕电平","前置延时","中置延时","环绕延时"};
    static readonly string[] Channels={"L","R","C","LFE","SL","SR"};
    static readonly string[] Speaker={"左前","右前","中置","低频","左环绕","右环绕"};
    readonly int[] min={40,40,-30,-30,-30,0,0,0},max={120,180,6,6,6,250,250,250},initial={85,85,0,0,0,0,0,0};
    int[] values;
    int mode,hot=-1,drag=-1,origin,startVal,pending,tick,focus=-1;
    bool swap,busy,preview;
    bool split {get{return Mix.SplitEnabled(mode);}}
    string notice="";
    float scale;
    NotifyIcon tray;
    static EventWaitHandle show;
    readonly System.Windows.Forms.Timer timer=new System.Windows.Forms.Timer{Interval=125};
    readonly Dictionary<int,Rectangle> areas=new Dictionary<int,Rectangle>();
    readonly Color bg=C(0x111418),surface=C(0x21262c),edge=C(0x343b43),ink=C(0xe8edf1),muted=C(0xa3aeb9),dim=C(0x74808d),aqua=C(0x57e2ca),gold=C(0xffb660);
    Graphics g;
    static Color C(int n){return Color.FromArgb(255,n>>16,(n>>8)&255,n&255);}
    [DllImport("user32.dll")]static extern bool SetProcessDPIAware();
    [DllImport("dwmapi.dll")]static extern int DwmSetWindowAttribute(IntPtr h,int a,ref int v,int n);
    [STAThread]static void Main(string[] args){
        Directory.SetCurrentDirectory(AppDomain.CurrentDomain.BaseDirectory);
        SetProcessDPIAware();Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
        if(args.Contains("--preview")){
            using(var p=new MonitorPanel(true)){
                for(int m=0;m<Modes.Length;m++){
                    p.mode=m;p.SavePreview("preview"+m+".png");
                }
                p.mode=1;p.about=true;p.SavePreview("about.png");
                using(var dialog=new BalanceDialog(false,1,true))
                using(var bmp=new Bitmap(dialog.ClientSize.Width,dialog.ClientSize.Height)){
                    dialog.FormBorderStyle=FormBorderStyle.None;
                    dialog.Opacity=0;
                    dialog.Show();
                    dialog.DrawToBitmap(bmp,dialog.ClientRectangle);
                    dialog.Hide();
                    bmp.Save("balance.png",System.Drawing.Imaging.ImageFormat.Png);
                }
            }
            return;
        }
        bool first;show=new EventWaitHandle(false,EventResetMode.AutoReset,@"Local\L6ListeningPanel",out first);
        if(!first){show.Set();return;}
        try{var devices=DeviceConfig.Local.Value;}
        catch(Exception ex){
            MessageBox.Show("请检查 devices.local.json。\n"+ex.Message,"Audio Model Switch",MessageBoxButtons.OK,MessageBoxIcon.Warning);
            return;
        }
        using(var p=new MonitorPanel(false))try{Application.Run(p);}finally{
            p.timer.Dispose();p.tray.Dispose();if(Mix.active)Mix.Stop();
        }
    }
    void SavePreview(string path){
        using(var bmp=new Bitmap(980,632)){
            using(var gr=Graphics.FromImage(bmp))Draw(gr);
            bmp.Save(path,System.Drawing.Imaging.ImageFormat.Png);
        }
    }
    MonitorPanel(bool render){
        preview=render;DoubleBuffered=true;Text="Audio Model Switch   /   ZOOM L6";
        BackColor=bg;AutoScaleMode=AutoScaleMode.None;StartPosition=FormStartPosition.CenterScreen;
        FormBorderStyle=FormBorderStyle.FixedSingle;MaximizeBox=false;KeyPreview=true;
        var work=Screen.PrimaryScreen.WorkingArea;
        using(var gr=CreateGraphics())scale=render?1:Math.Min(gr.DpiX/96f,Math.Min((work.Width-24)/980f,(work.Height-75)/632f));
        ClientSize=new Size((int)(980*scale),(int)(632*scale));
        Mix.LoadSettings("crossover.ini");
        Mix.trial480=Mix.TrialEnabled("surround-wdm.ini");
        values=(int[])initial.Clone();
        values[0]=Mix.frequency;values[5]=Mix.frontDelay;values[6]=Mix.centerDelay;values[7]=Mix.sideDelay;
        swap=Mix.reverse;
        for(int i=0;i<Modes.Length;i++)areas[i]=new Rectangle(22+157*i,75,150,50);
        int[] x={96,312,204,204,79,329},y={280,280,239,396,379,379};
        for(int i=0;i<6;i++)areas[10+i]=new Rectangle(x[i]-30,y[i]-18,60,36);
        areas[20]=new Rectangle(775,159,166,36);areas[21]=new Rectangle(44,507,320,34);
        areas[40]=new Rectangle(318,14,231,46);
        areas[AboutButton]=new Rectangle(860,17,97,38);
        areas[AboutClose]=new Rectangle(664,450,94,36);
        areas[AboutLink]=new Rectangle(222,450,196,36);
        for(int i=0;i<8;i++)areas[i==4?BalanceButton:30+i]=new Rectangle(412+i%4*135,211+i/4*171,130,151);
        if(render)return;
        try{Mix.balance=RearBalance.Load(RearBalance.FileName);}
        catch(Exception ex){MessageBox.Show("环绕平衡配置无效，已旁路。\n"+ex.Message,Text);}
        int dark=1;DwmSetWindowAttribute(Handle,20,ref dark,4);
        if(File.Exists("Monitor.ico"))Icon=new Icon("Monitor.ico");
        ApplySettings(false);
        tray=new NotifyIcon{Icon=Icon,Text=Text,Visible=true,ContextMenuStrip=new ContextMenuStrip()};
        tray.DoubleClick+=(o,e)=>Reveal();
        for(int i=0;i<Modes.Length;i++){int k=i;tray.ContextMenuStrip.Items.Add(Modes[i],null,(o,e)=>Switch(k));}
        var trial=new ToolStripMenuItem("环绕模式试用 WDM 480 采样"){Checked=Mix.trial480};
        trial.Click+=(o,e)=>{
            if(busy)return;
            bool enable=!Mix.trial480;
            try{File.WriteAllText("surround-wdm.ini",enable?"480":"original");}
            catch(IOException){MessageBox.Show(this,"无法保存 WDM 试用设置",Text);return;}
            catch(UnauthorizedAccessException){MessageBox.Show(this,"无法写入 WDM 试用设置",Text);return;}
            Mix.trial480=trial.Checked=enable;
            if(mode==1||mode==2)Switch(mode);
        };
        tray.ContextMenuStrip.Items.Add(trial);
        tray.ContextMenuStrip.Items.Add("打开面板",null,(o,e)=>Reveal());
        tray.ContextMenuStrip.Items.Add("About  ·  关于本项目",null,(o,e)=>{Reveal();ShowAbout(true);});
        tray.ContextMenuStrip.Items.Add("恢复日常并退出",null,(o,e)=>Close());
        Resize+=(o,e)=>{if(WindowState==FormWindowState.Minimized)Hide();};
        FormClosing+=(o,e)=>{if(Mix.active)Switch(0);};
        timer.Tick+=(o,e)=>{
            if(show.WaitOne(0))Reveal();
            if(busy)return;
            try{
                bool redraw=false;
                if(Mix.active){
                    if(drag<0&&pending!=0 && --pending==0)Mix.RefreshSettings();
                    redraw=Mix.Poll();
                }
                if(!Mix.active||++tick%8==0){
                    if(Mix.active){
                        if(!Mix.HealthyAfterPoll||!Audio.Active(Audio.l6)||(Mix.Used(mode,2)&&!Audio.Active(Audio.tv))||(Mix.Used(mode,3)&&!Audio.Active(Audio.sp)))
                            throw new Exception("设备或处理服务掉线");
                    }else if(Visible)CheckDirect();
                }
                if(Visible&&mode!=0&&(redraw||testLit!=(Mix.testChannel>=0)))Invalidate();
            }catch(Exception ex){Fail(ex);}
        };
        CheckDirect();timer.Interval=1000;timer.Start();
    }
    void Fail(Exception ex){
        Switch(0);Reveal();notice="处理已停止，请检查音频连接";Invalidate();
        MessageBox.Show(this,ex.Message,Text);
    }
    bool testLit,overLit;
    static string Db(float v){
        double db=20*Math.Log10(v);
        return db<.01?"<0.01 dB":"+"+db.ToString("F2")+" dB";
    }
    void PeakDetails(){
        string msg=Modes[mode]+"   ·   Voicemeeter 总线表头最大读数\n\n";
        for(int i=0;i<3;i++)if(Mix.Used(mode,i+1)){
            float v=Mix.peaks[i];
            msg+=BusNames[i]+"    "+(v>0?(20*Math.Log10(v)).ToString("F2")+" dBFS":"—")+"\n";
        }
        msg+="\n每 125 ms 读取一次，可能漏掉瞬时峰值。\n表头不能确认 APO 处理后的削波情况。\n是否清除本次记录？";
        if(MessageBox.Show(this,msg,"总线电平",MessageBoxButtons.YesNo,MessageBoxIcon.Information,MessageBoxDefaultButton.Button2)==DialogResult.Yes){
            Mix.Clear();Invalidate();
        }
    }
    static readonly string[] BusNames={"A1 · L6","A2 · LG","A3 · 光纤"};
    void CheckDirect(){
        try{string t=Audio.Default(0)==Audio.l6?"":"请点日常直出以连接 L6";
            if((notice==""||notice.StartsWith("请点")||notice=="未检测到默认输出")&&notice!=t){notice=t;Invalidate();}}
        catch{if(notice!="未检测到默认输出"){notice="未检测到默认输出";Invalidate();}}
    }
    void Reveal(){if(editor!=null){editor.Activate();return;}if(!Mix.active)CheckDirect();Show();WindowState=FormWindowState.Normal;Activate();}
    void ApplySettings(bool save){
        Mix.frequency=values[0];
        Mix.frontDelay=values[5];Mix.centerDelay=values[6];Mix.sideDelay=values[7];Mix.reverse=swap;
        if(save&&Mix.active&&drag<0)pending=2;
        if(save)try{Mix.SaveSettings("crossover.ini");}
        catch{notice="偏好保存失败";}
        Invalidate();
    }
    void Switch(int m){
        if(busy)return;
        if(about)ShowAbout(false);
        busy=true;pending=0;UseWaitCursor=true;notice="正在切换到 "+Modes[m];Refresh();
        try{
            Mix.Select(m,true);
            if(m==0){Audio.Set(Audio.l6,0);Audio.Set(Audio.l6,1);}
            mode=m;notice="";if(m==0)CheckDirect();
        }catch(Exception ex){
            try{Mix.Stop();}catch{}mode=0;notice="切换未完成";Reveal();MessageBox.Show(this,ex.Message,Text);
        }finally{
            timer.Interval=mode==0?1000:125;tray.Text="监听模式  ·  "+Modes[mode];busy=false;UseWaitCursor=false;Invalidate();
        }
    }
    bool Available(int id){
        if(about)return id==AboutClose||id==AboutLink;
        if(id==AboutButton||id==BalanceButton)return true;
        if(id==AboutClose||id==AboutLink)return false;
        if(id==40)return mode!=0;
        if(id<0)return false;
        if(id<Modes.Length||id==21)return true;
        if(id<20)return Audition.Allowed(mode,id-10);
        if(id>=31&&id<=34)return false;
        if(id==20)return mode>0&&mode<4;
        if(id<32)return split;
        if(id==36)return mode==1;
        if(id==37)return Mix.Used(mode,3);
        if(id==35)return Mix.Used(mode,1);
        return mode!=0;
    }
    int Hit(Point p){foreach(var a in areas)if(a.Value.Contains((int)(p.X/scale),(int)(p.Y/scale))&&Available(a.Key))return a.Key;return -1;}
    void Adjust(int id,int v,bool save){
        int i=id-30;
        v=Math.Max(min[i],Math.Min(max[i],v));
        if(v==values[i])return;
        values[i]=v;ApplySettings(save);
    }
    void Press(int id){
        if(!Available(id)||busy)return;
        if(id<Modes.Length)Switch(id);
        else if(id==BalanceButton){
            hot=-1;Cursor=Cursors.Default;
            using(editor=new BalanceDialog(swap,scale,preview)){
                try{editor.ShowDialog(this);}
                finally{editor=null;Invalidate();}
            }
        }
        else if(id==AboutButton||id==AboutClose)ShowAbout(id==AboutButton);
        else if(id==AboutLink){
            try{System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(Repository){UseShellExecute=true});}
            catch(System.ComponentModel.Win32Exception){MessageBox.Show(this,Repository,"GitHub");}
        }
        else if(id==40)PeakDetails();
        else if(id<20){
            if(!Mix.active)return;
            try{Mix.TestPort(Mix.testChannel==id-10?-1:id-10);}catch(Exception ex){Fail(ex);}
            Invalidate();
        }
        else if(id==20){Mix.SetSplit(mode,!split);ApplySettings(true);}
        else if(id==21){swap=!swap;ApplySettings(true);}
    }
    protected override void OnMouseDown(MouseEventArgs e){
        int id=Hit(e.Location);focus=-1;
        if(id>=30&&id<38){
            if(e.Button==MouseButtons.Right||e.Clicks==2){Adjust(id,initial[id-30],true);return;}
            drag=id;origin=e.Y;startVal=values[id-30];Capture=true;
        }else if(e.Button==MouseButtons.Left)Press(id);
    }
    protected override void OnMouseMove(MouseEventArgs e){
        if(drag>=30){Adjust(drag,startVal+(int)((origin-e.Y)/scale/((ModifierKeys&Keys.Shift)!=0?6:1.5)),false);return;}
        int k=Hit(e.Location);if(hot!=k){hot=k;Cursor=k>=30&&k<38?Cursors.SizeNS:k>=0?Cursors.Hand:Cursors.Default;Invalidate();}
    }
    protected override void OnMouseUp(MouseEventArgs e){if(drag>=30){drag=-1;Capture=false;ApplySettings(true);}}
    protected override void OnMouseLeave(EventArgs e){hot=-1;Invalidate();}
    protected override void OnMouseWheel(MouseEventArgs e){int k=Hit(e.Location);if(k>=30&&k<38)Adjust(k,values[k-30]+Math.Sign(e.Delta),true);}
    protected override bool ProcessCmdKey(ref Message msg,Keys key){
        if(key==Keys.F1){ShowAbout(!about);return true;}
        if(about&&key==Keys.Escape){ShowAbout(false);return true;}
        if(key==Keys.Escape){try{Mix.TestPort(-1);}catch(Exception ex){Fail(ex);}Invalidate();return true;}
        if(key>=Keys.D1&&key<=Keys.D6){Press(key-Keys.D1);return true;}
        if(key==Keys.Tab||key==(Keys.Shift|Keys.Tab)){
            int[] list=areas.Keys.Where(Available).OrderBy(x=>x).ToArray();int ix=Array.IndexOf(list,focus);
            focus=list[(ix+(key==Keys.Tab?1:-1)+list.Length)%list.Length];Invalidate();return true;
        }
        if(focus>=0&&Available(focus)){
            if(key==Keys.Space||key==Keys.Enter){Press(focus);return true;}
            if(focus>=30&&focus<38&&(key==Keys.Up||key==Keys.Down)){Adjust(focus,values[focus-30]+(key==Keys.Up?1:-1),true);return true;}
        }
        return base.ProcessCmdKey(ref msg,key);
    }
    protected override void OnPaint(PaintEventArgs e){Draw(e.Graphics);}
    static GraphicsPath Rounded(float x,float y,float w,float h,float r){
        var p=new GraphicsPath();float d=r*2;
        p.AddArc(x,y,d,d,180,90);p.AddArc(x+w-d,y,d,d,270,90);p.AddArc(x+w-d,y+h-d,d,d,0,90);p.AddArc(x,y+h-d,d,d,90,90);p.CloseFigure();return p;
    }
    void Box(float x,float y,float w,float h,float r,Color fill,Color outline){
        using(var path=Rounded(x,y,w,h,r))using(var b=new SolidBrush(fill))using(var pen=new Pen(outline)){g.FillPath(b,path);g.DrawPath(pen,path);}
    }
    // Only fixed palette colors and fixed font sizes are used by this panel.
    readonly Dictionary<int,Font> fonts=new Dictionary<int,Font>();
    readonly Dictionary<int,SolidBrush> brushes=new Dictionary<int,SolidBrush>();
    readonly Dictionary<int,Pen> lines=new Dictionary<int,Pen>();
    readonly StringFormat[] formats=new StringFormat[3];
    protected override void Dispose(bool disposing){
        if(disposing){
            foreach(var font in fonts.Values)font.Dispose();fonts.Clear();
            foreach(var brush in brushes.Values)brush.Dispose();brushes.Clear();
            foreach(var pen in lines.Values)pen.Dispose();lines.Clear();
            foreach(var fmt in formats)if(fmt!=null)fmt.Dispose();
            Array.Clear(formats,0,formats.Length);
        }
        base.Dispose(disposing);
    }
    SolidBrush Fill(Color c){
        int key=c.ToArgb();SolidBrush b;
        if(!brushes.TryGetValue(key,out b))brushes[key]=b=new SolidBrush(c);
        return b;
    }
    void Line(float x,float y,float u,float v,Color c,float width=1){
        if(width!=1){using(var thick=new Pen(c,width))g.DrawLine(thick,x,y,u,v);return;}
        int key=c.ToArgb();Pen p;
        if(!lines.TryGetValue(key,out p))lines[key]=p=new Pen(c);
        g.DrawLine(p,x,y,u,v);
    }
    void Circle(float x,float y,float r,Color c){g.FillEllipse(Fill(c),x-r,y-r,2*r,2*r);}
    void TextAt(string s,float x,float y,int size,Color c,bool bold=false,int align=0,bool mono=false){
        int key=size*4+(bold?2:0)+(mono?1:0);Font f;
        if(!fonts.TryGetValue(key,out f))fonts[key]=f=new Font(mono?"Consolas":"Microsoft YaHei UI",size,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel);
        if(formats[align]==null)formats[align]=new StringFormat{Alignment=(StringAlignment)align,LineAlignment=StringAlignment.Center,FormatFlags=StringFormatFlags.NoWrap};
        g.DrawString(s,f,Fill(c),x,y,formats[align]);
    }
    void Toggle(int id,string label,bool state){
        var a=areas[id];bool ok=Available(id);int x=a.Right-51,y=a.Y+18;
        TextAt(label,a.X,y,14,ok?ink:muted,true);
        Box(x,y-11,48,22,11,state?aqua:bg,hot==id?ink:edge);
        Circle(x+(state?36:12),y,8,state?bg:ok?muted:dim);
    }
    void Knob(int i){
        if(i==4){
            var card=areas[BalanceButton];
            int cx=card.X+65,cy=card.Y+73;
            bool hover=hot==BalanceButton,failed=Mix.balanceError!="";
            var b=Mix.balance;
            Box(cx-58,cy-65,116,132,8,hover?C(0x233d3a):C(0x191e22),hover?aqua:edge);
            TextAt("环绕平衡",cx,cy-45,14,ink,true,1);
            TextAt(failed?"未确认":b.Active?b.Db.ToString("F2")+" dB":"0.00 dB",cx,cy-7,19,failed?gold:aqua,true,1,!failed);
            TextAt(failed?"查看详情":b.Active?(b.Side(swap)==0?"SL":"SR")+(Mix.Used(mode,3)?"  生效":"  待用"):"已旁路",cx,cy+15,12,muted,false,1);
            TextAt("调节  ›",cx,cy+45,14,aqua,true,1);
            return;
        }
        var a=areas[30+i];int x=a.X+65,y=a.Y+73;
        if(i==1){
            Box(x-58,y-65,116,132,8,C(0x191e22),edge);
            TextAt(Names[i],x,y-45,14,ink,true,1);
            TextAt("LR4",x,y-3,27,Available(30)?gold:muted,true,1,true);
            TextAt("24 dB/oct",x,y+40,14,muted,false,1,true);
            return;
        }
        if(i==2||i==3){
            Box(x-58,y-65,116,132,8,C(0x191e22),edge);
            TextAt(Names[i],x,y-45,14,ink,true,1);
            TextAt("0 dB",x,y-2,27,aqua,true,1,true);
            TextAt("硬件校准",x,y+40,13,muted,false,1);
            return;
        }
        bool enabled=Available(30+i);Color accent=i<2?gold:aqua;
        Color tint=enabled?accent:dim;
        TextAt(Names[i],x,y-57,14,enabled?ink:muted,true,1);
        double value=(double)(values[i]-min[i])/(max[i]-min[i]);
        double angle=(135+270*value)*Math.PI/180;
        for(int j=0;j<=24;j++){
            double t=(135+270*j/24.0)*Math.PI/180;float u=(float)Math.Cos(t),v=(float)Math.Sin(t),r=j%6==0?46:44;
            Line(x+u*41,y+v*41,x+u*r,y+v*r,j%6==0?muted:dim);
        }
        Circle(x,y+2,37,C(0x101215));
        using(var pen=new Pen(C(0x0c1013),4))g.DrawArc(pen,x-37,y-37,74,74,135,270);
        using(var pen=new Pen(tint,3)){pen.StartCap=pen.EndCap=LineCap.Round;if(value>0)g.DrawArc(pen,x-37,y-37,74,74,135,(float)(270*value));}
        using(var b=new LinearGradientBrush(new Rectangle(x-31,y-31,62,62),hot==30+i?C(0x677681):C(0x49535d),C(0x1c2228),90f))g.FillEllipse(b,x-31,y-31,62,62);
        using(var p=new Pen(C(0x59636b)))g.DrawArc(p,x-30,y-30,60,60,196,148);
        float dx=(float)Math.Cos(angle),dy=(float)Math.Sin(angle);
        Line(x+dx*17,y+dy*17,x+dx*28,y+dy*28,tint,3);
        TextAt(values[i]+(i<2?" Hz":i<5?" dB":" ms"),x,y+56,17,enabled?tint:muted,true,1,true);
    }
    bool SpeakerLit(int i){
        if(i<2)return mode==0||Mix.Used(mode,1);
        if(i==2)return Mix.Used(mode,2);
        if(i==3)return mode>0&&mode<4;
        return Mix.Used(mode,3);
    }
    void Draw(Graphics gr){
        g=gr;g.Clear(bg);g.ScaleTransform(scale,scale);g.SmoothingMode=SmoothingMode.AntiAlias;
        g.TextRenderingHint=System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
        int[] bars={10,22,32,17,25,11};
        for(int i=0;i<6;i++)Box(24+6*i,37-bars[i]/2,3,bars[i],1.5f,aqua,aqua);
        TextAt("Audio Model Switch",73,34,23,ink,true);
        overLit=mode!=0&&Mix.flash>0;
        int maxBus=0;
        for(int k=1;k<3;k++)if(Mix.peaks[k]>Mix.peaks[maxBus])maxBus=k;
        float highest=Mix.peaks[maxBus];
        if(mode!=0&&highest>1){
            TextAt((overLit?"表头  ":"最高  ")+BusNames[maxBus]+"  "+Db(highest),322,26,14,gold,true);
            TextAt("Voicemeeter   ·   点击详情",322,48,12,hot==40?ink:muted);
        }else TextAt(mode==0?"UNITY   /   0 dB":"0 dB   ·   总线电平",322,37,14,hot==40?ink:aqua,true,0,mode==0);
        Box(558,17,290,38,7,C(0x191e22),edge);
        Circle(575,36,4,notice==""?aqua:gold);
        string status=mode==0?"ZOOM L6   /   DIRECT":"L6 ASIO  /  APO  /  48 kHz";
        if(Mix.Used(mode,3)){
            int wdm=preview?Mix.TargetWdm(mode,512):Mix.CurrentWdm;
            status="L6 ASIO / APO / 48 kHz / WDM "+wdm;
        }
        TextAt(notice!=""?notice:status,588,36,13,notice==""?aqua:gold,true,0,notice=="");
        bool info=hot==AboutButton;
        Box(860,17,97,38,7,info?C(0x233d3a):surface,info?aqua:edge);
        using(var pen=new Pen(aqua,1.5f))g.DrawEllipse(pen,875,28,16,16);
        Circle(883,32.5f,1.1f,aqua);Line(883,35,883,40,aqua,2);
        TextAt("About",899,36,14,info?aqua:ink,true);
        for(int i=0;i<Modes.Length;i++){
            var a=areas[i];bool active=i==mode;
            Box(a.X,a.Y,a.Width,a.Height,7,active?aqua:hot==i?edge:surface,active?aqua:hot==i?muted:edge);
            TextAt("0"+(i+1),a.X+12,a.Y+25,13,active?C(0x20564f):dim,true,0,true);
            TextAt(Modes[i],a.X+85,a.Y+24,17,active?bg:ink,true,1);
        }
        Box(22,148,364,397,11,surface,edge);
        TextAt(mode==0?"输出声场":"声场试听",44,177,16,ink,true);TextAt(mode==0?"DIRECT":"CHANNEL CHECK",364,178,13,muted,true,2,true);
        Box(40,204,328,252,9,C(0x15191d),edge);
        using(var p=new Pen(C(0x323c43))){p.DashStyle=DashStyle.Dash;foreach(int r in new[]{55,104})g.DrawEllipse(p,204-r,332-r,2*r,2*r);}
        for(int i=0;i<6;i++){
            var a=areas[10+i];bool routed=SpeakerLit(i);
            Line(204,332,a.X+30,a.Y+18,routed?C(0x3e625f):edge);
        }
        Circle(204,332,21,C(0x283237));Circle(204,331,9,muted);
        using(var p=new Pen(aqua,2))g.DrawArc(p,190,317,28,28,180,180);
        for(int i=-1;i<=1;i+=2)Box(202+13*i,329,4,9,2,aqua,aqua);
        for(int i=0;i<6;i++){
            var a=areas[10+i];bool lit=Mix.testChannel==i,ok=Available(10+i);
            bool routed=SpeakerLit(i);
            Color c=i==3?gold:aqua;
            Box(a.X,a.Y,60,36,6,lit?c:hot==10+i?edge:C(0x232b30),routed?c:edge);
            TextAt(Channels[i],a.X+30,a.Y+18,17,lit?bg:routed?c:ok?ink:dim,true,1,true);
            TextAt(Speaker[i],a.X+30,a.Y+49,12,muted,false,1);
        }
        testLit=Mix.testChannel>=0;
        TextAt("固定参考音",44,484,14,ink,true);
        TextAt(mode==0?"请选 5.1 校准":mode==Mix.RearOnly?"仅试听 SL / SR":"以左前 8010A 为准",364,484,13,mode==0?muted:aqua,true,2);
        Toggle(21,"S/PDIF   环绕左右互换",swap);
        Box(400,148,557,397,11,surface,edge);
        TextAt("分频与声道",423,177,16,ink,true);TextAt("Equalizer APO",535,178,13,muted,false,0,true);
        Toggle(20,"本模式分频",split);
        Line(420,202,937,202,edge);Line(420,370,937,370,edge);
        for(int i=0;i<8;i++)Knob(i);
        TextAt(Hints[mode],23,570,14,ink,true);
        TextAt(mode==Mix.RearOnly?"S/PDIF   /   2.0 全频":mode==0||mode==4?"全频直通":split?"分频开启   /   CH6 接收低频与 LFE":"分频关闭   /   CH6 仅接收 LFE",956,570,14,split&&mode>0&&mode<4?gold:aqua,true,2);
        Line(23,592,956,592,edge);
        TextAt(mode==0?"按 1–6 快速切换模式，最小化后可在托盘切换。":mode==Mix.RearOnly?"点击 SL 或 SR 试听 6 秒，再点或按 Esc 停止。":"以左前为准  ·  点击试听 6 秒，再点或按 Esc 停止。",23,611,12,mode==0?muted:gold);
        TextAt("上下拖动旋钮   /   滚轮微调   /   右键恢复初始值",956,611,12,muted,false,2);
        if(about)DrawAbout();
        if(focus>=0&&Available(focus)){var a=areas[focus];a.Inflate(3,3);using(var p=new Pen(gold))g.DrawRectangle(p,a);}
    }
    void ShowAbout(bool visible){
        if(busy||drag>=0)return;
        focus=focus<0?-1:visible?AboutClose:AboutButton;
        about=visible;hot=-1;Cursor=Cursors.Default;Invalidate();
    }
    void DrawAbout(){
        using(var shade=new SolidBrush(Color.FromArgb(196,5,8,11)))g.FillRectangle(shade,0,0,980,632);
        Box(190,116,600,400,14,C(0x1b2026),C(0x414c55));
        int[] bars={12,24,38,20,30,14};
        for(int i=0;i<bars.Length;i++)Box(224+7*i,171-bars[i]/2,4,bars[i],2,aqua,aqua);
        TextAt("Audio Model Switch",281,169,27,ink,true);
        TextAt("GPL v3",758,171,14,aqua,true,2,true);
        TextAt("一键切换 Windows 桌面监听与多声道回放。",222,218,17,ink,true);
        TextAt("日常听音乐直连声卡，看电影时用电视播放中置，光纤连接环绕箱。",222,252,15,muted);
        TextAt("按 1–6 切换模式，点选声道试听，随时调整分频与延时。",222,278,15,muted);
        Line(222,308,758,308,edge);
        TextAt("Voicemeeter Banana",222,339,15,aqua,true,0,true);
        TextAt("分配输出，调节光纤环绕左右平衡",430,339,14,ink);
        TextAt("Equalizer APO",222,373,15,aqua,true,0,true);
        TextAt("处理声道混合、LR4 分频与延时",430,373,14,ink);
        TextAt("devices.local.json",222,407,15,muted,true,0,true);
        TextAt("设备映射保存在本机",430,407,14,ink);
        var link=areas[AboutLink];var close=areas[AboutClose];
        Box(link.X,link.Y,link.Width,link.Height,6,surface,hot==AboutLink?aqua:edge);
        TextAt("GitHub 项目主页",link.X+18,468,14,hot==AboutLink?aqua:ink,true);
        Line(388,473,398,463,aqua,1.6f);Line(390,463,398,463,aqua,1.6f);Line(398,463,398,471,aqua,1.6f);
        Box(close.X,close.Y,close.Width,close.Height,6,hot==AboutClose?ink:aqua,aqua);
        TextAt("关闭",711,468,14,bg,true,1);
    }
}
