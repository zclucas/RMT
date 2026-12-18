using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Input;

internal sealed partial class TimelineItem {
    internal string Series="",DragFields="",ButtonId="";
    internal long SX,SY,Display;
    internal bool Relative,OpenEnd,CollapsedSample;
    internal IList<TimelineItem> Samples;
}

internal sealed partial class TimelineHost {
    readonly HashSet<string> detached=new HashSet<string>();
    readonly HashSet<string> openSeries=new HashSet<string>();
    internal string S(int n){return pathWords[69+n];}
    void ReadSignal(TimelineItem b,string raw){
        if(raw=="")return;
        var f=raw.Split(',');
        if(b.Mark=="drag"){b.DragFields=raw;return;}
        b.SX=long.Parse(f[1]);
        if(b.Mark=="display"||b.Mark=="lock"){
            b.Display=b.SX;b.End=b.Start+b.Display;
        }else if(b.Mark=="wait")b.Timeout=b.SX;
        else{
            b.Series=f[0];b.SY=long.Parse(f[2]);
            if(b.Mark=="axis"){
                b.End=long.Parse(f[3]);b.OpenEnd=f[4]=="1";
            }else {b.Relative=f[3]=="1";b.ButtonId=f[5];}
        }
    }
    internal bool Linked(TimelineItem b){return b.ButtonId!=""&&!detached.Contains(b.ButtonId);}
    void Signals(){
        foreach(var group in items.Where(x=>x.Series!="").GroupBy(x=>x.Series)){
            IList<TimelineItem> list=group.ToArray();
            var first=list[0];
            foreach(var b in list)b.Samples=list;
            if(first.Mark!="motion"||list.Count<3)continue;
            foreach(var b in list)b.CollapsedSample=b!=first && !openSeries.Contains(first.Id);
            first.End=openSeries.Contains(first.Id)?first.Start:list.Last().Start;
        }
    }
    internal void OpenSignal(TimelineItem b,string axis="",bool pair=false){
        var list=b==null?new List<TimelineItem>():b.Samples.ToList();
        if(b!=null && b.Mark=="axis")axis=b.Key;
        if(pair && axis!=""){
            var other=axis.Substring(0,1)+(axis[1]=='X'?"Y":"X");
            list.AddRange(items.Where(k=>k.Mark=="axis"&&k.Key==other&&k.Segment==b.Segment));
            axis=axis.Substring(0,1)+"X";
        }
        if(ReadOnly || list.Any(Locked) || list.Any(k=>k.Count!=1))return;
        string rev=Revision;
        if(pair && list.Any(k=>(k.Flags&2)!=0)){Message(EditWord(3),2);return;}
        var win=new TimelinePlot(this,list,axis,pair,surface.FromTime,surface.ToTime,total);
        win.Owner=Window.GetWindow(this);
        win.ShowDialog();
        if(win.SwapRequested && rev==Revision && IsVisible)Request("swapSticks","",0,0,0,"");
        else if(win.Result!=null && rev==Revision && IsVisible)
            Request("signal",string.Join("+",list.Select(x=>x.Id)),0,0,0,win.Result);
    }
    void SignalMenu(ContextMenu menu,TimelineItem b){
        if(ReadOnly)return;
        if(b==null){
            var wheel=Sub(menu,S(40)+" · "+S(49));
            for(int i=1;i<=4;i++){
                int n=i;
                Entry(wheel,S(50+n),()=>Number(S(42),50,ms=>Request("wheelPaint","",surface.FromTime,surface.ToTime,0,n+"~"+ms)));
            }
            Entry(menu,S(40)+" · "+S(0),()=>OpenSignal(null));
            var axes=Sub(menu,S(40)+" · "+S(1));
            foreach(string a in new[]{"LX","LY","RX","RY","LT","RT"}){
                string key=a;
                Entry(axes,a,()=>OpenSignal(items.FirstOrDefault(k=>k.Mark=="axis"&&k.Key==key),key));
            }
            return;
        }
        if(Locked(b))return;
        if(b.Samples!=null && b.Count==1){
            Entry(menu,b.Mark=="axis"?S(1)+" · "+b.Key:S(0),()=>OpenSignal(b));
            if(b.Mark=="axis" && !b.Key.EndsWith("T")){
                Entry(menu,S(1)+" · "+b.Key[0]+" XY",()=>OpenSignal(b,b.Key,true));
                Entry(menu,S(17)+" LX/LY ↔ RX/RY",()=>Request("swapSticks","",0,0,0,""));
            }
            if(b.Mark=="motion" && b.Samples.Count>=3)
                Entry(menu,S(openSeries.Contains(b.Series)?45:44),delegate{
                    if(!openSeries.Add(b.Series))openSeries.Remove(b.Series);
                    Signals();Rebuild(false);
                });
        }
        if(b.DragFields!=""){
            Entry(menu,S(55)+" · XY → XY",()=>Prompt("X Y X₂ Y₂ · "+S(48),b.DragFields.Replace(',',' '),s=>Request("dragData",b.Id,0,0,0,string.Join("~",s.Split(new[]{' '},StringSplitOptions.RemoveEmptyEntries)))));
        }
        if(b.ButtonId!=""){
            Entry(menu,S(55)+" ↔ "+byId[b.ButtonId].Key,delegate{
                if(!detached.Add(b.ButtonId))detached.Remove(b.ButtonId);surface.Refresh();
            },true,!detached.Contains(b.ButtonId));
        }
        if(b.Mark=="drag" || b.ButtonId!=""&&!detached.Contains(b.ButtonId))
            Entry(menu,S(55)+" · Δ ms",()=>Prompt("Δ ms","0",s=>Request("dragTime",b.Id,0,0,0,s)));
        if(b.Mark=="wheel"){
            Entry(menu,S(41),()=>Number(S(41),b.Count,n=>Request("wheel",b.Id,n,b.Pause,0,"")));
            Entry(menu,S(42),()=>Number(S(42),b.Pause,n=>Request("wheel",b.Id,b.Count,n,0,"")));
        }
        if(b.Mark=="display")Entry(menu,S(43),()=>Number(S(43),b.Display,n=>Request("display",b.Id,0,n,0,"")));
        if(b.Paths.Count==0 && !b.Editable){
            if(b.Timeout>=0)Entry(menu,P(7),()=>Number(P(7),b.Timeout,n=>Request("timeout",b.Id,0,n,0,"")));
            Entry(menu,P(19),()=>Number(P(19),100,n=>Request("before",b.Id,n,0,0,"")));
            Entry(menu,P(20),()=>Number(P(20),100,n=>Request("after",b.Id,n,0,0,"")));
        }
    }
}

internal sealed partial class TimelineSurface {
    void DrawSignal(DrawingContext dc,TimelineItem b,Rect r){
        var pen=new Pen(Brushes.White,1.5);
        if(host.Linked(b))dc.DrawLine(new Pen(Brushes.Gold,2),r.BottomLeft,r.BottomRight);
        if(b.Mark=="axis"){
            double y=r.Bottom-3-(r.Height-6)*(b.Key.EndsWith("T")?b.SX/100.0:(100+b.SX)/200.0);
            if(b.OpenEnd)pen.DashStyle=DashStyles.Dash;
            pen.Freeze();
            dc.DrawLine(pen,new Point(r.Left,y),new Point(r.Right,y));
            dc.DrawLine(pen,new Point(r.Left,r.Bottom-3),new Point(r.Left,y));
            dc.DrawEllipse(Brushes.White,null,new Point(r.Left+2,y),2.5,2.5);
        }else if(b.Mark=="motion" && b.Samples.Count>=3 && b.End>b.Start){
            var list=b.Samples;
            double x=list.Min(k=>k.SX),y=list.Min(k=>k.SY);
            double sx=Math.Min(75,r.Width*.35)/Math.Max(1,list.Max(k=>k.SX)-x);
            double sy=(r.Height-7)/Math.Max(1,list.Max(k=>k.SY)-y);
            double maxX=list.Max(k=>k.SX);
            var curve=new StreamGeometry();
            using(var path=curve.Open()){
              for(int i=0;i<list.Count;i++){
                var pt=new Point(r.Right-4-(maxX-list[i].SX)*sx,r.Top+3+(list[i].SY-y)*sy);
                if(i==0)path.BeginFigure(pt,false,false);else path.LineTo(pt,true,false);
                if(i==0 || i==list.Count-1)dc.DrawEllipse(i==0?Brushes.Gold:Brushes.White,null,pt,2,2);
              }
            }
            curve.Freeze();pen.Freeze();
            dc.DrawGeometry(null,pen,curve);
        }
    }
}
