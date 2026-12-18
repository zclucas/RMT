using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using System.Diagnostics;

internal sealed partial class TimelineHost
{
    internal IEnumerable<TimelineItem> Keys {get{return items.Where(x=>Visible(x)&&x.Editable&&x.Kind!="gap");}}
    internal IEnumerable<TimelineItem> ChosenKeys {
        get {
            // 单选拖动每帧都需要选区信息，直接取当前块，避免扫描十万行。
            if(groupSelection.Count==0){
                var b=Selected;
                if(b!=null && Visible(b) && b.Editable && b.Kind!="gap")yield return b;
                yield break;
            }
            foreach(var item in Keys)if(Chosen(item))yield return item;
        }
    }
    internal void Choose(IEnumerable<TimelineItem> blocks,bool toggle){
        surface.ClearRange();
        var list=blocks.Distinct().ToList();
        if(!toggle)groupSelection.Clear();
        else if(Selected!=null)groupSelection.Add(Selected.Id);
        foreach(var b in list)if(!groupSelection.Add(b.Id)&&toggle)groupSelection.Remove(b.Id);
        Selected=groupSelection.Count>0?byId[groupSelection.First()]:null;
        PublishSelection();
    }
    internal void PublishSelection(){
        surface.Refresh();
        if(Selected==null){send(Revision+",,,1");return;}
        send(Revision+","+Selected.Id+","+Selected.Pair+",1+"+string.Join("+",groupSelection));
    }
    internal void ChooseTo(TimelineItem b){
        if(Selected==null){Pick(b,1);return;}
        int a=Selected.Order,z=b.Order;
        Choose(Keys.Where(x=>x.Order>=Math.Min(a,z)&&x.Order<=Math.Max(a,z)),false);
    }
    internal void Erase(IEnumerable<TimelineItem> list){
        string ids=string.Join("+",list.Where(Movable).Select(b=>b.Id));
        if(ids!="")Request("delete",ids,0,0,0,"");
    }
    internal void SplitAt(TimelineItem b,long at){
        if(!Movable(b))return;
        var menu=new ContextMenu();
        Entry(menu,T(32)+" · "+EditWord(21)+" / "+EditWord(22),delegate{Edit(b,"split",b.Start,b.End,false);},b.Pair=="");
        Entry(menu,T(46)+"  "+at+" ms  (+"+SplitGap+" ms)",delegate{Edit(b,"cutpoint",at,SplitGap,false);},
            b.Count==1 && at>b.Start && at+SplitGap<b.End);
        menu.IsOpen=true;
    }
    internal void Sample(TimelineItem b){
        BrushKey=b.Key;Template=b.Target!=""?b.Id:"";Hold=Math.Max(1,b.End-b.Start);
        ToolMode=TimelineTool.Draw;Repeat=false;UpdateTools();
    }
    internal void Paint(TimelineRow row,long a,long z,int segment,bool preview){
        if(row==null || row.Locked || z<=a || (ByKey && row.Kind=="point"))return;
        string key=ByKey?row.Key:BrushKey;
        if(key=="")return;
        var sample=ByKey?row.Blocks.FirstOrDefault(x=>x.Editable&&x.Count==1):null;
        string source=ByKey?(row.Target!=""&&sample!=null?sample.Id:""):Template;
        if((ByKey && row.Target!="" && source=="") || (source!="" && !byId.ContainsKey(source))){
            Message(EditWord(3),2);return;
        }
        if(!preview){
            LastHold=z-a;
            if(!ByKey)dropRow=row;
        }
        string arg=key+"~"+Hold+"~"+Pause+"~"+PaintMode+"~"+segment+"~"+(Repeat?1:0)+"~"+source;
        Request("paint","",a,z,preview?++ticket:0,arg);
    }
    internal void Transform(string op,TimelineItem b,long a,long z,bool preview,TimelineRow row=null){
        var ids=op=="rekey"?b.Id:string.Join("+",Group(b).Select(k=>k.Id));
        Request(op,ids,a,z,preview?++ticket:0,row==null?"":row.Key+"~"+(row.Blocks.Count>0?row.Blocks[0].Id:""));
    }
    internal void Duplicate(){
        if(surface.HasRange || (Selected!=null && !Selected.Editable)){
            RangeAction("clone",Selected);return;
        }
        var list=ChosenKeys.ToList();
        if(list.Count==0)return;
        var first=list.OrderBy(x=>x.Start).First();
        Transform("duplicate",first,list.Max(x=>x.End),0,false);
    }
    internal string RangeInfo(long a,long z){
        if(a==z)return "";
        int full=0,partial=0;
        foreach(var b in Keys){
            if(b.Start>=a && b.End<=z)full++;
            else if(b.Start<z && b.End>a)partial++;
        }
        return "   "+T(42)+" "+full+"   "+T(43)+" "+partial;
    }
}

internal sealed partial class TimelineSurface
{
    enum StrokeMode {Box,Paint,Erase,Sort,ScaleLeft,ScaleRight,RangeLeft,RangeRight}
    sealed class Stroke {
        internal StrokeMode Mode;
        internal Point Start,Last;
        internal double Left,Top,Line=double.NaN;
        internal long Anchor,A,Z;
        internal int Segment,Level;
        internal TimelineRow Row;
        internal bool Ctrl;
        internal HashSet<TimelineItem> Erased=new HashSet<TimelineItem>();
    }
    Stroke stroke;
    readonly Stopwatch clock=Stopwatch.StartNew();
    long lastStroke;
    readonly DispatcherTimer playback=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(16)};
    long playStart,playTime;
    void PlayTick(object sender,EventArgs e){Frame();}
    int RowIndex(Point p){return (int)Math.Floor((p.Y-host.Header+host.TopOffset)/Row);}
    TimelineRow RowAt(Point p){
        int i=RowIndex(p);
        return p.Y<host.Header || i<0 || i>=host.VisibleRows.Count?null:host.VisibleRows[i];
    }
    long SnapTime(long t,int s,int lane,out double line){
        line=double.NaN;
        if(!host.Snapping)return t;
        double best=6.00001;
        long result=t;
        Action<long> test=delegate(long n){
            if(n<0)return;
            double distance=Math.Abs(host.At(t,s)-host.At(n,s));
            if(distance<best){best=distance;result=n;}
        };
        for(int pass=0;pass<2;pass++){
            for(int i=0;i<host.Lanes.Count;i++){
                if((i==lane)!=(pass==0))continue;
                var list=host.Lanes[i];
                for(int k=First(list,host.At(t,s)-6);k<list.Count;k++){
                    var b=list[k];
                    if(b.X>host.At(t,s)+6)break;
                    if(b.Segment!=s || (drag!=null && host.Chosen(b)))continue;
                    test(b.Start);test(b.End);
                }
            }
        }
        if(origin==s)test(anchor);
        if(segment==s)test(cursor);
        long step=host.GridStep;
        if(step==0){
            step=1;while(step*host.Zoom<8 && step<1000000000000L)step*=10;
        }
        test((long)Math.Round(t/(double)step)*step);
        if(best<=6)line=host.At(result,s);
        return result;
    }
    bool StartStroke(Point p,MouseButton button,int clicks){
        playback.Stop();
        if(button==MouseButton.Middle)return false;
        var row=RowAt(p);
        if(button==MouseButton.Right && p.X<Label){
            if(row!=null)host.RowMenu(row);
            return true;
        }
        if(button!=MouseButton.Left)return false;
        if(host.ReadOnly && p.Y>=host.Header)return true;
        int s;
        long t=host.Time(p.X-Offset,out s);
        var st=new Stroke{Start=p,Last=p,Row=row,Left=host.Left,Top=host.TopOffset,Segment=s,Anchor=t,A=t,Z=t,
            Ctrl=(Keyboard.Modifiers&ModifierKeys.Control)!=0};
        if(p.X<Label){
            if(row==null)return true;
            if(clicks==2){host.Picker();return true;}
            st.Mode=StrokeMode.Sort;
        } else if(p.Y<22){
            if(clicks>1 || anchor==cursor)return false;
            if(Math.Abs(p.X-Offset-host.At(anchor,origin))<=6)st.Mode=StrokeMode.RangeLeft;
            else if(Math.Abs(p.X-Offset-host.At(cursor,segment))<=6)st.Mode=StrokeMode.RangeRight;
            else return false;
        } else if(row==null)return false;
        else {
            var target=AtPoint(p).FirstOrDefault();
            var group=p.Y<host.Header+9?host.ChosenKeys.ToList():null;
            if(group!=null && group.Count>1 &&
               (Math.Abs(p.X-Offset-group.Min(b=>b.X))<=6 || Math.Abs(p.X-Offset-group.Max(b=>b.Right))<=6)){
                st.A=group.Min(b=>b.Start);st.Z=group.Max(b=>b.End);
                if(clicks==2){host.PreciseScale(Math.Abs(p.X-Offset-group.Min(b=>b.X))<=6);return true;}
                st.Mode=Math.Abs(p.X-Offset-group.Min(b=>b.X))<=6?StrokeMode.ScaleLeft:StrokeMode.ScaleRight;
            }else if(host.ToolMode==TimelineTool.Erase){
                st.Mode=StrokeMode.Erase;
                if(target!=null && host.Movable(target))st.Erased.Add(target);
            }else if(target!=null){
                if(host.ToolMode==TimelineTool.Split){host.SplitAt(target,t);return true;}
                if(host.Locked(target)){host.Pick(target,1);host.Message(host.T(44),2);return true;}
                return false;
            }else if(host.ToolMode==TimelineTool.Draw || (host.ToolMode==TimelineTool.Select && clicks==2)){
                if(row.Locked || (host.ByKey && row.Kind=="point")){host.Message(host.T(44),2);return true;}
                if(host.ByKey && row.Key==""){host.Picker();return true;}
                if(clicks==2 && !host.ByKey && host.ToolMode==TimelineTool.Select){
                    host.Picker(delegate{host.Paint(row,t,t+host.Hold,s,false);});return true;
                }
                st.Mode=StrokeMode.Paint;
                st.Anchor=st.A=SnapTime(t,s,RowIndex(p),out st.Line);st.Z=st.A+host.Hold;
            }else st.Mode=StrokeMode.Box;
        }
        Focus();last=p;stroke=st;
        if(CaptureMouse()){timer.Start();CursorLayer();}else stroke=null;
        return true;
    }
    Rect Box(Stroke st,Point p){
        return new Rect(new Point(st.Start.X+st.Left-host.Left,st.Start.Y+st.Top-host.TopOffset),p);
    }
    IEnumerable<TimelineItem> BoxItems(Stroke st,Point p){
        Rect bounds=Box(st,p);
        bool contained=p.X>=bounds.Right;
        foreach(var b in host.Keys){
            var rect=new Rect(b.X+Offset,host.Header+b.Track*Row-host.TopOffset+2,Math.Max(3,b.Right-b.X),Row-4);
            if(contained?bounds.Contains(rect):bounds.IntersectsWith(rect))yield return b;
        }
    }
    void MoveStroke(Point p){
        var st=stroke;if(st==null)return;
        int s;long t=host.Time(p.X-Offset,out s);
        bool preview=clock.ElapsedMilliseconds-lastStroke>=65;
        if(st.Mode==StrokeMode.Paint){
            t=SnapTime(t,s,RowIndex(st.Start),out st.Line);
            st.A=Math.Min(st.Anchor,t);st.Z=Math.Max(st.Anchor,t);
            if(Math.Abs(p.X-st.Start.X)<4 && host.Left==st.Left){st.A=st.Anchor;st.Z=st.A+host.Hold;}
            if(preview){lastStroke=clock.ElapsedMilliseconds;host.Paint(st.Row,st.A,st.Z,st.Segment,true);}
        }else if(st.Mode==StrokeMode.Erase){
            foreach(var pair in hits){
                var r=pair.Item1;
                if(!host.Movable(pair.Item2) || !r.IntersectsWith(new Rect(st.Last,p)))continue;
                var v=p-st.Last;
                // Bounding boxes already intersect. Test the remaining separating axis.
                var center=new Point(r.Left+r.Width/2,r.Top+r.Height/2);
                if(Math.Abs(Vector.CrossProduct(v,center-st.Last))*2<=Math.Abs(v.X)*r.Height+Math.Abs(v.Y)*r.Width)
                    st.Erased.Add(pair.Item2);
            }
        }else if(st.Mode==StrokeMode.RangeLeft){anchor=t;origin=s;}
        else if(st.Mode==StrokeMode.RangeRight){cursor=t;segment=s;}
        else if(st.Mode==StrokeMode.ScaleLeft||st.Mode==StrokeMode.ScaleRight){
            t=SnapTime(t,s,RowIndex(p),out st.Line);
            if(st.Mode==StrokeMode.ScaleLeft)st.A=Math.Min(st.Z-1,t);else st.Z=Math.Max(st.A+1,t);
            if(preview){lastStroke=clock.ElapsedMilliseconds;host.Transform("scale",host.Selected,st.A,st.Z,true);}
        }
        st.Last=p;last=p;CursorLayer();
    }
    void FinishStroke(Point p){
        var st=stroke;
        if(st==null)return;
        MoveStroke(p);
        stroke=null;
        Stop();
        switch(st.Mode){
            case StrokeMode.Sort:
                var target=RowAt(p);
                if(target!=null && Math.Abs(p.Y-st.Start.Y)>=4)host.SortRow(st.Row,target);
                break;
            case StrokeMode.Box:
                if((st.Start-p).Length<4){
                    if(!st.Ctrl)host.Pick(null,1);
                    anchor=cursor=st.Anchor;origin=segment=st.Segment;CursorLayer();
                }else host.Choose(BoxItems(st,p),st.Ctrl);
                break;
            case StrokeMode.Paint:
                host.Paint(st.Row,st.A,st.Z,st.Segment,false);break;
            case StrokeMode.Erase:
                host.Erase(st.Erased);break;
            case StrokeMode.ScaleLeft:case StrokeMode.ScaleRight:
                host.Transform("scale",host.Selected,st.A,st.Z,false);break;
        }
    }
    void Shade(DrawingContext dc,Rect rect,Brush color){
        dc.PushOpacity(.34);dc.DrawRectangle(color,null,rect);dc.Pop();dc.DrawRectangle(null,new Pen(color,1.5),rect);
    }
    void StrokeLayer(DrawingContext dc){
        var st=stroke;
        if(st!=null){
            if(!double.IsNaN(st.Line))dc.DrawLine(new Pen(accent,1),new Point(st.Line+Offset,0),new Point(st.Line+Offset,ActualHeight));
            if(st.Mode==StrokeMode.Box)Shade(dc,Box(st,st.Last),accent);
            if(st.Mode==StrokeMode.Sort)dc.DrawLine(new Pen(accent,2),new Point(Label,st.Last.Y),new Point(ActualWidth,st.Last.Y));
            if(st.Mode==StrokeMode.Erase)
                foreach(var b in st.Erased)Shade(dc,new Rect(b.X+Offset,host.Header+b.Track*Row-host.TopOffset,Math.Max(3,b.Right-b.X),Row),Brushes.Firebrick);
            if(st.Mode==StrokeMode.Paint||st.Mode==StrokeMode.ScaleLeft||st.Mode==StrokeMode.ScaleRight){
                double x=host.At(st.A,st.Segment)+Offset,w=Math.Max(1,host.At(st.Z,st.Segment)+Offset-x);
                bool paint=st.Mode==StrokeMode.Paint;
                double y=paint?host.Header+host.VisibleRows.IndexOf(st.Row)*Row-host.TopOffset:host.Header;
                Brush color=st.Level==2?Brushes.Firebrick:st.Level==1?Brushes.DarkOrange:accent;
                if(paint && host.Repeat && (host.Hold+host.Pause)*host.Zoom>=3){
                    long step=host.Hold+host.Pause;
                    long first=Math.Max(0,(long)((Label-x)/(step*host.Zoom)));
                    for(long n=first;n<10000 && st.A+n*step+host.Hold<=st.Z;n++){
                        double left=x+n*step*host.Zoom;
                        if(left>ActualWidth)break;
                        Shade(dc,new Rect(left,y,Math.Max(1,host.Hold*host.Zoom),Row),color);
                    }
                }else Shade(dc,new Rect(x,y,w,paint?Row:Math.Max(0,ActualHeight-y)),color);
                if(paint && host.PaintMode!=0){
                    string key=host.ByKey?st.Row.Key:host.BrushKey;
                    string target=host.ByKey?st.Row.Target:host.BrushTarget;
                    foreach(var b in host.Keys){
                        if(b.Key.Equals(key,StringComparison.OrdinalIgnoreCase) && b.Target==target && b.Segment==st.Segment && b.Start<st.Z && b.End>st.A){
                            double left=Math.Max(x,b.X+Offset),right=Math.Min(x+w,b.Right+Offset);
                            Shade(dc,new Rect(left,host.Header+b.Track*Row-host.TopOffset,Math.Max(1,right-left),Row),
                                host.PaintMode==2?Brushes.Firebrick:Brushes.DarkOrange);
                        }
                    }
                }
                Text(dc,(paint?(host.ByKey?st.Row.Key:host.BrushKey)+"  ":"")+(st.Z-st.A)+" ms",x+3,y+15,w-4,ink);
            }
        }
        if(anchor!=cursor){
            foreach(double x in new[]{host.At(anchor,origin)+Offset,host.At(cursor,segment)+Offset})
                dc.DrawRectangle(accent,null,new Rect(x-3,1,6,10));
        }
        if(host.Selected==null)return;
        var group=host.ChosenKeys.ToList();
        if(group.Count>1){
            double l=group.Min(b=>b.X)+Offset,r=group.Max(b=>b.Right)+Offset;
            dc.DrawLine(new Pen(accent,2),new Point(l,host.Header+2),new Point(r,host.Header+2));
            foreach(double x in new[]{l,r})dc.DrawRectangle(accent,null,new Rect(x-4,host.Header,8,8));
        }
    }
}
