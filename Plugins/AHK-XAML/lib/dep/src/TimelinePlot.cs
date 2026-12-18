using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Windows.Interop;
using System.Windows.Media.Imaging;

internal sealed class TimelinePlot : Window {
    internal sealed class Dot {
        public string Id="*",Key="";
        public long T;
        public double X,Y;
        public Dot Copy(){return (Dot)MemberwiseClone();}
    }
    readonly TimelineHost host;
    readonly string axis,template;
    readonly bool pair,relative;
    readonly Surface board;
    readonly List<Dot> points=new List<Dot>();
    readonly HashSet<Dot> selected=new HashSet<Dot>();
    readonly Stack<List<Dot>> history=new Stack<List<Dot>>();
    readonly TextBlock info=new TextBlock{Margin=new Thickness(9,6,9,8),TextWrapping=TextWrapping.Wrap};
    readonly ComboBox mode=new ComboBox(),ease=new ComboBox(),snap=new ComboBox();
    readonly CheckBox circle=new CheckBox{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(6)};
    readonly TextBox sampleCount=new TextBox(),time=new TextBox(),vx=new TextBox(),vy=new TextBox(),duration=new TextBox(),step=new TextBox(),scale=new TextBox(),end=new TextBox();
    readonly DispatcherTimer timer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(30)};
    readonly long start;
    long cursor,span,original,removedFrom,removedTo;
    double ox,oy,zoom=1,panX,panY;
    string message="";
    internal string Result;
    internal bool SwapRequested;
    bool Axis {get{return axis!="";}}
    bool Single {get{return Axis&&!pair;}}
    bool Trigger {get{return axis.EndsWith("T");}}
    string S(int i){return host.S(i);}
    readonly Brush blue=Brushes.SteelBlue;
    readonly List<Dot> drawing=new List<Dot>();
    readonly List<Dot> guide=new List<Dot>();
    ImageSource background;
    sealed class Surface : FrameworkElement {
        internal TimelinePlot OwnerPlot;
        protected override void OnRender(DrawingContext dc){OwnerPlot.RenderPlot(dc);}
    }
    void ButtonAt(Panel row,string text,Action run){
        var b=new Button{Content=text,Padding=new Thickness(8,4,8,4),Margin=new Thickness(2),MinWidth=32};
        b.Click+=delegate{run();Refresh();};row.Children.Add(b);
    }
    void Field(Panel row,string title,TextBox box,string value){
        int index=box==duration?0:box==step?1:box==sampleCount?2:box==time?3:box==vy?5:box==end?6:box==scale?7:4;
        if(box==vx && Single)index=8+Array.IndexOf(new[]{"LX","LY","RX","RY","LT","RT"},axis);
        box.Text=value;box.Width=72;
        TimelineHost.AddField(row,host.FormIcons.ElementAtOrDefault(index),title,FontSize,box);
    }
    WrapPanel Row(DockPanel panel,Dock side){
        var r=new WrapPanel{Margin=new Thickness(5,2,5,0)};
        DockPanel.SetDock(r,side);panel.Children.Add(r);return r;
    }
    internal TimelinePlot(TimelineHost host,List<TimelineItem> list,string axis,bool pair,long a,long z,long total){
        this.host=host;this.axis=axis;this.pair=pair;
        Resources=Window.GetWindow(host).Resources;
        Title=(Axis?S(1)+" "+axis:S(0))+"   ·   "+(list.Count==0?"":list[0].Label);
        Width=Math.Min(1100,SystemParameters.WorkArea.Width*.94);Height=Math.Min(755,SystemParameters.WorkArea.Height*.94);
        MinWidth=680;MinHeight=480;WindowStartupLocation=WindowStartupLocation.CenterOwner;
        var parent=Window.GetWindow(host);
        FontFamily=parent.FontFamily;FontSize=parent.FontSize;
        SetResourceReference(BackgroundProperty,"BgColor");SetResourceReference(ForegroundProperty,"TextMain");
        template=Axis?axis:list.Count==0?"screen":list[0].Id;
        relative=list.Count!=0 && list[0].Relative;
        foreach(var item in list.OrderBy(k=>k.Start).ThenBy(k=>k.Order))
            points.Add(new Dot{Id=item.Id,T=item.Start,X=item.SX,Y=item.SY,Key=Axis?item.Key:template});
        if(pair){
            double x=0,y=0;
            var combined=new List<Dot>();
            foreach(var group in points.GroupBy(p=>p.T)){
                foreach(var p in group){if(p.Key==axis)x=p.X;else y=p.X;}
                combined.Add(new Dot{Key=axis,X=x,Y=y,T=group.Key});
            }
            points.Clear();points.AddRange(combined);
        }
        start=a==z && points.Count>0?points.First().T:a;
        original=points.Count==0?0:points.Last().T-points.First().T;
        span=z>a?z-a:original>0?original:1000;
        cursor=start;
        var root=new DockPanel();Content=root;
        var top=Row(root,Dock.Top);
        foreach(var i in new[]{50,3,4,5,6})mode.Items.Add(S(i));
        foreach(var i in new[]{7,8,9,10,11})ease.Items.Add(S(i));
        foreach(int i in new[]{0,1,5,10,25})snap.Items.Add(i+"%");
        mode.SelectedIndex=points.Count==0?1:0;ease.SelectedIndex=0;snap.SelectedIndex=1;
        foreach(var c in new[]{mode,ease}){c.MinWidth=80;c.Margin=new Thickness(2);top.Children.Add(c);}
        Field(top,S(30)+" ms",duration,span.ToString());Field(top,S(2)+" ms",step,"20");
        ButtonAt(top,S(40),Generate);
        Field(top,S(56),sampleCount,"51");ButtonAt(top,S(12),Resample);
        ButtonAt(top,S(13),()=>Simplify(false));ButtonAt(top,S(14),()=>Simplify(true));
        var bar=Row(root,Dock.Top);
        Field(bar,S(28),time,start.ToString());Field(bar,Single?axis+"%":"X",vx,"0");
        if(!Single)Field(bar,"Y",vy,"0");
        ButtonAt(bar,S(39),()=>SetPoint(false));ButtonAt(bar,S(32),()=>SetPoint(true));ButtonAt(bar,S(31),Remove);
        if(Axis){
            TimelineHost.AddField(bar,host.FormIcons.ElementAtOrDefault(14),S(35),FontSize,snap);
            ButtonAt(bar,S(15),Center);
            if(Single){Field(bar,S(38),end,"");ButtonAt(bar,S(36),Plateau);}
            if(pair){circle.Content=S(16);bar.Children.Add(circle);ButtonAt(bar,S(17),Swap);}
        }else{
            ButtonAt(bar,S(18),()=>{ox=Read(vx);oy=Read(vy);Fit();});
            ButtonAt(bar,S(25),Capture);
        }
        var transforms=Row(root,Dock.Top);
        Field(transforms,S(34)+" %",scale,"100");
        ButtonAt(transforms,S(28)+" ×",()=>Transform(0));ButtonAt(transforms,(Single?axis:"XY")+" ×",()=>Transform(1));
        ButtonAt(transforms,S(19),()=>Transform(2));ButtonAt(transforms,S(20),()=>Transform(3));
        ButtonAt(transforms,S(33),()=>Transform(4));ButtonAt(transforms,S(29),()=>Transform(5));
        ButtonAt(transforms,S(27),Fit);
        var bottom=Row(root,Dock.Bottom);
        ButtonAt(bottom,S(22),Undo);ButtonAt(bottom,S(21),Play);
        ButtonAt(bottom,S(23),Accept);ButtonAt(bottom,S(24),Close);
        DockPanel.SetDock(info,Dock.Bottom);root.Children.Add(info);
        board=new Surface{OwnerPlot=this,ClipToBounds=true,Focusable=true,Margin=new Thickness(8)};
        root.Children.Add(board);
        board.MouseDown+=Down;board.MouseMove+=Move;board.MouseUp+=Up;
        board.MouseWheel+=(sender,e)=>{zoom=Math.Max(.001,Math.Min(10000,zoom*(e.Delta>0?1.2:.833333)));Refresh();};
        board.SizeChanged+=delegate{Fit();};
        board.KeyDown+=(sender,e)=>{if(e.Key==Key.Delete)Remove();if(e.Key==Key.Z && Keyboard.Modifiers==ModifierKeys.Control)Undo();Refresh();};
        timer.Tick+=delegate{cursor+=30;if(cursor>Last){timer.Stop();cursor=Last;}Refresh();};
        Closed+=delegate{timer.Stop();background=null;};
        if(points.Count!=0){Pick(points[0],false);selected.Clear();time.Text=start.ToString();cursor=start;}
        Refresh();
    }
    static long Read(TextBox box,long fallback=0){
        int n;return int.TryParse(box.Text,out n)?n:fallback;
    }
    long Last {get{return Math.Max(start+span,points.Count==0?0:points.Max(p=>p.T));}}
    long First {get{return Math.Min(start,points.Count==0?start:points.Min(p=>p.T));}}
    string Other {get{return axis.Substring(0,1)+"Y";}}
    void Refresh(){
        info.Text=points.Count+"  ·  "+First+"–"+Last+" ms   Δ "+(points.Count<2?0:points.Max(p=>p.T)-points.Min(p=>p.T)-original)+" ms    │    "+S(28)+" "+cursor+" ms    "+message;
        board.InvalidateVisual();
    }
    void Save(){
        if(history.Count>=50){var copy=history.Take(35).Reverse().ToList();history.Clear();foreach(var state in copy)history.Push(state);}
        removedFrom=removedTo=0;history.Push(points.Select(p=>p.Copy()).ToList());guide.Clear();message="";
    }
    void Undo(){
        if(history.Count==0)return;
        removedFrom=removedTo=0;points.Clear();points.AddRange(history.Pop());selected.Clear();drawing.Clear();guide.Clear();message="";Fit();
    }
    void Pick(Dot p,bool append){
        if(!append)selected.Clear();selected.Add(p);cursor=p.T;
        time.Text=p.T.ToString();vx.Text=Math.Round(p.X).ToString();vy.Text=Math.Round(p.Y).ToString();
        long prev=points.Where(k=>k.T<p.T).Select(k=>k.T).DefaultIfEmpty(p.T).Max();
        message="#"+(points.IndexOf(p)+1)+"  "+(Axis?p.Key:"XY")+" ("+vx.Text+", "+vy.Text+")  Δ "+(p.T-prev)+" ms";
        if(pair)message+="    "+Math.Round(Math.Atan2(p.Y,p.X)*180/Math.PI)+"°  "+Math.Round(Math.Sqrt(p.X*p.X+p.Y*p.Y))+"%";
        if(relative)message+="    Σ ("+(p.X+ox)+", "+(p.Y+oy)+")";
    }
    double Limit(double v){
        if(!Axis)return Math.Round(v);
        var n=new[]{0,1,5,10,25}[snap.SelectedIndex];
        if(n>0){v=Math.Round(v/n)*n;if(Math.Abs(v)<=2)v=0;if(Math.Abs(v)>=98)v=Math.Sign(v)*100;}
        return Math.Round(Math.Max(Trigger?0:-100,Math.Min(100,v)));
    }
    void SetPoint(bool add){
        var p=selected.FirstOrDefault();
        if(p==null && !add && points.Count>0)p=points.First();
        if(p==null&&!add)return;
        int t,x,y=0;
        if(!int.TryParse(time.Text,out t)||t<0||!int.TryParse(vx.Text,out x)||!Single&&!int.TryParse(vy.Text,out y)){message="?";return;}
        Save();
        if(add){p=new Dot{Key=template};points.Add(p);}
        p.T=t;p.X=Limit(x);p.Y=Limit(y);Pick(p,false);
    }
    void Remove(){
        if(selected.Count==0)return;
        var p=selected.First();long z=points.Where(k=>!selected.Contains(k)&&k.T>p.T).Select(k=>k.T).DefaultIfEmpty(Last).Min();
        Save();removedFrom=p.T;removedTo=z;points.RemoveAll(selected.Contains);selected.Clear();message=S(31)+" "+p.T+"–"+z+" ms";
    }
    void Center(){
        vx.Text=vy.Text="0";SetPoint(true);
    }
    void Swap(){
        if(history.Count>0 || drawing.Count>0){message=S(23)+" → "+S(17);return;}
        SwapRequested=true;Close();
    }
    void Plateau(){
        int val;if(!int.TryParse(vx.Text,out val))return;
        long t=Math.Max(0,Read(time)),z=t+Math.Max(1,Read(duration));
        var after=points.Where(p=>p.T<z).OrderBy(p=>p.T).LastOrDefault();
        bool endpoint=points.Any(p=>p.T==z);
        int restore=0;
        if(!endpoint && after==null && !int.TryParse(end.Text,out restore)){message=S(38)+" ?";end.Focus();return;}
        Save();points.RemoveAll(p=>p.T>=t&&p.T<z);
        points.Add(new Dot{T=t,Key=axis,X=Limit(val)});
        if(!endpoint)points.Add(new Dot{T=z,Key=axis,X=after==null?Limit(restore):after.X});
        selected.Clear();
    }
    List<Dot> Choice(){return points.Where(p=>selected.Count==0||selected.Contains(p)).OrderBy(p=>p.T).ToList();}
    void Transform(int op){
        var list=Choice();if(list.Count==0)return;
        long a=list.First().T,z=list.Last().T;double k=Read(scale,100)/100.0;
        if(k<=0)return;
        double cx=Axis?0:(list.Min(p=>p.X)+list.Max(p=>p.X))/2,cy=Axis?0:(list.Min(p=>p.Y)+list.Max(p=>p.Y))/2;
        Save();
        for(int i=0;i<list.Count;i++){
            var p=list[i];
            if(op==0)p.T=a+(long)Math.Round((p.T-a)*k);
            if(op==1||op==2)p.X=Limit(cx+(p.X-cx)*(op==1?k:-1));
            if(op==1||op==3)p.Y=Limit(cy+(p.Y-cy)*(op==1?k:-1));
            if(op==4)p.T=a+z-p.T;
            if(op==5)p.T=a+i*Math.Max(1,Read(step));
        }
        if(op==0||op==5)span=Math.Max(1,points.Max(v=>v.T)-start);
        Fit();
    }
    void Play(){if(timer.IsEnabled)timer.Stop();else{cursor=First;timer.Start();}}
    internal static List<Dot> Sample(List<Dot> input,long begin,long length,long interval,int shape,int easing,int count=0){
        var output=new List<Dot>();
        if(input.Count<2 || length<1 || interval<1)return output;
        long n=count>1?count-1:1+(length-1)/interval;
        if(n>49999)return output;
        double[] s=new double[input.Count];
        for(int i=1;i<input.Count;i++){
            double dx=input[i].X-input[i-1].X,dy=input[i].Y-input[i-1].Y;
            s[i]=s[i-1]+(easing==4?Math.Max(0,input[i].T-input[i-1].T):Math.Sqrt(dx*dx+dy*dy));
        }
        int j=1;
        for(int i=0;i<=n;i++){
            long dt=count>1?(long)Math.Round(i*(double)length/n):Math.Min(length,i*interval);
            double u=dt/(double)length;
            if(easing==1)u*=u;else if(easing==2)u=1-(1-u)*(1-u);else if(easing==3)u=u*u*(3-2*u);
            double d=u*s.Last();
            while(j<input.Count-1 && s[j]<d)j++;
            double t=s[j]==s[j-1]?1:(d-s[j-1])/(s[j]-s[j-1]);
            var a=input[j-1];var b=input[j];
            double x=a.X+(b.X-a.X)*t,y=a.Y+(b.Y-a.Y)*t;
            if(shape==4){
                var before=input[Math.Max(0,j-2)];var after=input[Math.Min(input.Count-1,j+1)];
                x=Cubic(before.X,a.X,b.X,after.X,t);y=Cubic(before.Y,a.Y,b.Y,after.Y,t);
            }
            output.Add(new Dot{T=begin+dt,X=x,Y=y,Key=a.Key});
        }
        return output;
    }
    static double Cubic(double a,double b,double c,double d,double t){
        return b+.5*t*((c-a)+t*((2*a-5*b+4*c-d)+t*(3*(b-c)+d-a)));
    }
    void Generate(){
        var source=drawing.Count>=2?drawing:Choice();
        if(source.Count<2){message=S(40)+" ≥ 2";return;}
        if(mode.SelectedIndex==1)source=new List<Dot>{source.First(),source.Last()};
        long length=Read(duration);
        Replace(Sample(source,start,length,Read(step),mode.SelectedIndex,ease.SelectedIndex),source);
    }
    void Resample(){
        var source=points.OrderBy(p=>p.T).ToList();
        if(source.Count<2)return;
        int n=(int)Read(sampleCount);
        if(n<2||n>50000)return;
        var result=Sample(source,source[0].T,source.Last().T-source[0].T,1,2,4,n);
        if(result.Count==0)return;
        var savedKeys=new HashSet<Tuple<long,double,double>>(result.Select(p=>Tuple.Create(p.T,p.X,p.Y)));
        for(int i=1;i<source.Count-1;i++){
            var a=source[i-1];var b=source[i];var c=source[i+1];
            if(!Straight(a,b,c) && !savedKeys.Contains(Tuple.Create(b.T,b.X,b.Y)))result.Add(b.Copy());
        }
        Replace(result.OrderBy(p=>p.T).ToList(),source);
    }
    void Replace(List<Dot> result,List<Dot> source){
        if(result.Count<2){message="2 … 50000";return;}
        Save();span=Math.Max(1,result.Last().T-start);guide.AddRange(result.Select(p=>p.Copy()));points.Clear();selected.Clear();
        foreach(var p in result){
            p.X=Limit(p.X);p.Y=Limit(p.Y);p.Key=template;
            if(pair&&circle.IsChecked==true){
                double r=Math.Sqrt(p.X*p.X+p.Y*p.Y);
                if(r>100){p.X=Math.Round(p.X*100/r);p.Y=Math.Round(p.Y*100/r);}
            }
            points.Add(p);
        }
        ErrorPreview(source);
        drawing.Clear();Fit();
    }
    static bool Straight(Dot a,Dot b,Dot c){
        double x=b.X-a.X,y=b.Y-a.Y,u=c.X-b.X,v=c.Y-b.Y;
        return x*v==u*y && x*u+y*v>0 && a.T<b.T && b.T<c.T;
    }
    void Simplify(bool line){
        if(points.Count<3)return;
        var old=points.OrderBy(p=>p.T).ToList();Save();
        for(int i=1;i<old.Count-1;i++){
            var a=old[i-1];var b=old[i];var c=old[i+1];
            if(line?Straight(a,b,c):a.X==b.X&&a.Y==b.Y&&a.T==b.T)points.Remove(b);
        }
        selected.Clear();ErrorPreview(old);
    }
    void ErrorPreview(List<Dot> old){
        var list=points.OrderBy(p=>p.T).ToList();int i=1;double max=0;
        foreach(var p in old){
            while(i<list.Count-1&&list[i].T<p.T)i++;
            var a=list[i-1];var b=list[i];
            double k=Math.Max(0,Math.Min(1,(p.T-a.T)/(double)Math.Max(1,b.T-a.T)));
            double x=p.X-a.X-(b.X-a.X)*k,y=p.Y-a.Y-(b.Y-a.Y)*k;
            max=Math.Max(max,Math.Sqrt(x*x+y*y));
        }
        message=old.Count+" → "+points.Count+"    Δ ≤ "+max.ToString("0.##")+(Axis?" %":" px");
    }
    void Accept(){
        if(drawing.Count>1){Generate();Refresh();return;}
        var rows=new List<string>();
        foreach(var p in points.OrderBy(k=>k.T)){
            if(p.T<0||p.T>long.MaxValue/8||Math.Abs(p.X)>int.MaxValue||Math.Abs(p.Y)>int.MaxValue){message="?";return;}
            long x=(long)Math.Round(p.X),y=(long)Math.Round(p.Y);
            if(pair && circle.IsChecked==true){
                double radius=Math.Sqrt(x*x+y*y);
                if(radius>100){x=(long)(100*x/radius);y=(long)(100*y/radius);}
            }
            rows.Add(p.Id+"~"+p.T+"~"+x+"~"+(Axis?0:y)+"~"+p.Key);
            if(pair)rows.Add("*~"+p.T+"~"+y+"~0~"+p.Key.Substring(0,1)+"Y");
        }
        if(history.Count==0 && rows.Count>0 && pair){Close();return;}
        Result=string.Join(";",rows);Close();
    }
    double W {get{return Math.Max(10,board.ActualWidth);}}
    double H {get{return Math.Max(30,board.ActualHeight*.65);}}
    long viewFrom,viewTo;
    double TX(long t){return 24+(W-48)*(t-viewFrom)/(double)Math.Max(1,viewTo-viewFrom);}
    long TimeAt(double x){return Math.Max(0,First+(long)Math.Round((x-24)*Math.Max(1,Last-First)/Math.Max(1,W-48)));}
    double Sign {get{return Axis?-1:1;}}
    Point XY(Dot p){
        return Single?new Point(TX(p.T),panY-p.X*zoom):new Point(panX+p.X*zoom,panY+Sign*p.Y*zoom);
    }
    Dot From(Point p){
        return new Dot{Key=template,T=Single?TimeAt(p.X):cursor,X=Limit(Single?(panY-p.Y)/zoom:(p.X-panX)/zoom),Y=Single?0:Limit((p.Y-panY)*Sign/zoom)};
    }
    double minX,minY,maxX,maxY;
    void Fit(){
        if(Axis){minX=minY=Trigger?0:-100;maxX=maxY=100;}
        else if(points.Count>0){
            minX=points.Min(p=>p.X);maxX=points.Max(p=>p.X);minY=points.Min(p=>p.Y);maxY=points.Max(p=>p.Y);
        }else{minX=minY=0;maxX=1920;maxY=1080;}
        if(relative){minX=Math.Min(minX,0);minY=Math.Min(minY,0);maxX=Math.Max(maxX,0);maxY=Math.Max(maxY,0);}
        zoom=Math.Max(.001,Math.Min((W-64)/Math.Max(1,maxX-minX),(H-52)/Math.Max(1,maxY-minY)));
        panX=W/2-zoom*(minX+maxX)/2;panY=H/2-Sign*zoom*(minY+maxY)/2;
        Refresh();
    }
    double Unit {get{return Math.Max(18,(board.ActualHeight-H-16)/(Single?1:2));}}
    Point Channel(Dot p,bool y){
        double min=y?minY:minX,max=y?maxY:maxX;
        return new Point(TX(p.T),H+(y?2:1)*Unit-6-(Unit-14)*((y?p.Y:p.X)-min)/Math.Max(1,max-min));
    }
    void Text(DrawingContext dc,string s,double x,double y){
        dc.DrawText(new FormattedText(s,CultureInfo.CurrentCulture,FlowDirection.LeftToRight,new Typeface("Segoe UI"),12,Brushes.SlateGray,VisualTreeHelper.GetDpi(board).PixelsPerDip),new Point(x,y));
    }
    void RenderPlot(DrawingContext dc){
        viewFrom=First;viewTo=Last;
        dc.DrawRectangle(Brushes.White,null,new Rect(board.RenderSize));
        if(removedTo>removedFrom)dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(45,255,90,32)),null,new Rect(TX(removedFrom),0,TX(removedTo)-TX(removedFrom),board.ActualHeight));
        if(background!=null){dc.PushOpacity(.38);dc.DrawImage(background,new Rect(panX+bgX*zoom,panY+bgY*zoom,background.Width*zoom,background.Height*zoom));dc.Pop();}
        var grid=new Pen(Brushes.AliceBlue,1);
        for(double x=0;x<W;x+=32)dc.DrawLine(grid,new Point(x,0),new Point(x,H));
        for(double y=0;y<H;y+=32)dc.DrawLine(grid,new Point(0,y),new Point(W,y));
        if(pair)dc.DrawEllipse(null,new Pen(Brushes.LightGray,1),new Point(panX,panY),100*zoom,100*zoom);
        var line=new Pen(blue,1.6);
        var dash=new Pen(Brushes.DarkOrange,1.2){DashStyle=DashStyles.Dash};
        dc.DrawLine(grid,new Point(0,H),new Point(W,H));
        Text(dc,Single?axis:"X",1,H+3);if(!Single)Text(dc,"Y",1,H+Unit);
        var list=points.OrderBy(p=>p.T).ToList();
        Dot current=null;
        for(int i=0;i<list.Count;i++){
            var p=list[i];var xy=XY(p);
            Brush fill=selected.Contains(p)?Brushes.OrangeRed:i==0?Brushes.SeaGreen:i==list.Count-1?Brushes.Orange:blue;
            if(i>0){
                var prev=XY(list[i-1]);
                if(Single){
                    var stepPoint=new Point(xy.X,prev.Y);dc.DrawLine(line,prev,stepPoint);dc.DrawLine(line,stepPoint,xy);
                }else{
                    dc.DrawLine(Axis?dash:line,prev,xy);
                    var v=xy-prev;
                    if(v.Length>20){v.Normalize();var side=new Vector(-v.Y,v.X);dc.DrawLine(line,xy,xy-v*10+side*4);dc.DrawLine(line,xy,xy-v*10-side*4);}
                }
            }
            if(p.T<=cursor)current=p;
            dc.DrawEllipse(fill,null,xy,4,4);
            if(list.Count<100||selected.Contains(p)||i==0||i==list.Count-1)Text(dc,(i+1).ToString(),xy.X+5,xy.Y-15);
            for(int k=0;k<(Single?1:2);k++){
                var at=Channel(p,k==1);
                if(i>0){
                    var from=Channel(list[i-1],k==1);
                    if(Axis){var edge=new Point(at.X,from.Y);dc.DrawLine(line,from,edge);from=edge;}
                    dc.DrawLine(line,from,at);
                }
                dc.DrawEllipse(fill,null,at,3,3);
            }
        }
        if(Single&&list.Count>0 && list.Last().X!=0){var pt=XY(list.Last());dc.DrawLine(dash,pt,new Point(W,pt.Y));}
        if(relative)Text(dc,"("+ox+", "+oy+") + Δ",6,6);
        foreach(var path in new[]{guide,drawing})
            for(int i=1;i<path.Count;i++)dc.DrawLine(dash,XY(path[i-1]),XY(path[i]));
        if(current!=null && !Axis && timer.IsEnabled){
            var next=list.FirstOrDefault(p=>p.T>cursor);
            if(next!=null){
                double f=(cursor-current.T)/(double)(next.T-current.T);
                current=new Dot{X=current.X+f*(next.X-current.X),Y=current.Y+f*(next.Y-current.Y)};
            }
        }
        if(current!=null)dc.DrawEllipse(null,new Pen(Brushes.OrangeRed,2),XY(current),8,8);
        dc.DrawLine(dash,new Point(TX(cursor),Single?0:H),new Point(TX(cursor),board.ActualHeight));
        Text(dc,First+" ms",12,board.ActualHeight-16);Text(dc,Last+" ms",W-85,board.ActualHeight-16);
        if(box)dc.DrawRectangle(null,dash,new Rect(down,last));
    }
    bool pan,box,paint,channel,componentY;
    Point down,last;
    Dot drag;
    long started;
    readonly Dictionary<Dot,Dot> before=new Dictionary<Dot,Dot>();
    void Down(object sender,MouseButtonEventArgs e){
        drag=null;board.Focus();down=last=e.GetPosition(board);channel=down.Y>=H;componentY=!Single && down.Y>H+Unit;
        pan=e.ChangedButton==MouseButton.Middle;
        if(e.ChangedButton==MouseButton.Right){
            if(drawing.Count>1)Generate();else if(Axis)Center();Refresh();return;
        }
        paint=!pan&&!channel&&mode.SelectedIndex!=0;
        if(paint){
            if(mode.SelectedIndex==1||mode.SelectedIndex==3)drawing.Clear();
            if(drawing.Count==0)started=DateTime.UtcNow.Ticks;
            AddSample(down);
        }else if(!pan){
            drag=points.LastOrDefault(p=>((channel?Channel(p,componentY):XY(p))-down).Length<=9);
            if(drag!=null){
                if(!selected.Contains(drag))Pick(drag,(Keyboard.Modifiers&ModifierKeys.Control)!=0);
                if(e.ClickCount==2){Pick(drag,false);vx.Focus();vx.SelectAll();Refresh();return;}
                Save();before.Clear();foreach(var p in selected)before[p]=p.Copy();
            }else if(e.ClickCount==2){
                Save();var p=From(down);p.T=TimeAt(down.X);
                if(channel){p.X=Read(vx);p.Y=Read(vy);if(componentY)p.Y=Component(down);else p.X=Component(down);}
                points.Add(p);Pick(p,false);Refresh();return;
            }else{box=true;selected.Clear();cursor=TimeAt(down.X);time.Text=cursor.ToString();}
        }
        board.CaptureMouse();Refresh();
    }
    void AddSample(Point pos){
        var p=From(pos);
        if(!Single)p.T=(DateTime.UtcNow.Ticks-started)/10000;
        if(Single && drawing.Count>0 && p.T<drawing.Last().T)return;
        if(mode.SelectedIndex==1&&drawing.Count==2)drawing.RemoveAt(1);
        drawing.Add(p);
    }
    double Component(Point pos){
        double min=componentY?minY:minX,max=componentY?maxY:maxX;
        return Limit(min+((componentY?2:1)*Unit-6+H-pos.Y)*Math.Max(1,max-min)/Math.Max(1,Unit-14));
    }
    void Move(object sender,MouseEventArgs e){
        if(!board.IsMouseCaptured)return;
        var at=e.GetPosition(board);
        if(pan){panX+=at.X-last.X;panY+=at.Y-last.Y;}
        else if(paint && (mode.SelectedIndex==1||mode.SelectedIndex==3))AddSample(at);
        else if(drag!=null){
            double dx=(at.X-down.X)/zoom,dy=(at.Y-down.Y)/zoom;
            long dt=TimeAt(at.X)-TimeAt(down.X);
            foreach(var p in selected){
                var old=before[p];
                if(channel||Single)p.T=Math.Max(0,old.T+dt);
                if(channel){
                    if(componentY)p.Y=Limit(old.Y+Component(at)-Component(down));else p.X=Limit(old.X+Component(at)-Component(down));
                }else{p.X=Limit(old.X+(Single?-dy:dx));if(!Single)p.Y=Limit(old.Y+Sign*dy);}
            }
            Pick(drag,true);
        }
        last=at;Refresh();
    }
    void Up(object sender,MouseButtonEventArgs e){
        if(!board.IsMouseCaptured)return;
        if(box){
            var rect=new Rect(down,last);
            foreach(var p in points)if(rect.Contains(channel?Channel(p,componentY):XY(p)))selected.Add(p);
            message=S(50)+" × "+selected.Count;
        }
        if(paint && (mode.SelectedIndex==1||mode.SelectedIndex==3) && drawing.Count>=2)Generate();
        board.ReleaseMouseCapture();pan=box=paint=false;drag=null;Refresh();
    }
    int bgX,bgY;
    [DllImport("user32.dll")]static extern int GetSystemMetrics(int n);
    [DllImport("user32.dll")]static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")]static extern int ReleaseDC(IntPtr h,IntPtr dc);
    [DllImport("gdi32.dll")]static extern IntPtr CreateCompatibleDC(IntPtr h);
    [DllImport("gdi32.dll")]static extern IntPtr CreateCompatibleBitmap(IntPtr dc,int w,int h);
    [DllImport("gdi32.dll")]static extern IntPtr SelectObject(IntPtr dc,IntPtr b);
    [DllImport("gdi32.dll")]static extern bool BitBlt(IntPtr dest,int x,int y,int w,int h,IntPtr src,int left,int top,int op);
    [DllImport("gdi32.dll")]static extern bool DeleteObject(IntPtr b);
    [DllImport("gdi32.dll")]static extern bool DeleteDC(IntPtr dc);
    void Capture(){
        if(background!=null){background=null;return;}
        bgX=GetSystemMetrics(76);bgY=GetSystemMetrics(77);
        int w=GetSystemMetrics(78),h=GetSystemMetrics(79);
        if(w<=0||h<=0||(long)w*h>64000000)return;
        var dc=GetDC(IntPtr.Zero);var mem=CreateCompatibleDC(dc);var bmp=CreateCompatibleBitmap(dc,w,h);
        var old=SelectObject(mem,bmp);
        try{
            if(BitBlt(mem,0,0,w,h,dc,bgX,bgY,0xCC0020)){
                SelectObject(mem,old);
                background=Imaging.CreateBitmapSourceFromHBitmap(bmp,IntPtr.Zero,Int32Rect.Empty,BitmapSizeOptions.FromEmptyOptions());
                background.Freeze();
            }
        }finally{SelectObject(mem,old);DeleteObject(bmp);DeleteDC(mem);ReleaseDC(IntPtr.Zero,dc);}
    }
}
