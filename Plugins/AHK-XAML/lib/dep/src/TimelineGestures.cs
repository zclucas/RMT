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
    internal IEnumerable<TimelineItem> Keys {get{return items.Where(x=>Visible(x)&&(x.Editable || x.IsBarrier)&&x.Kind!="gap");}}
    internal void Choose(IEnumerable<TimelineItem> blocks){
        surface.ClearRange();
        groupSelection.Clear();
        foreach(var b in blocks)groupSelection.Add(b.Id);
        Selected=groupSelection.Count>0?byId[groupSelection.First()]:null;
        PublishSelection();
    }
    internal void PublishSelection(){
        RefreshSelection();
        if(Selected==null){send(Revision+",,,1");return;}
        send(Revision+","+Selected.Id+","+Selected.Pair+",1+"+string.Join("+",groupSelection));
    }

}

internal sealed partial class TimelineSurface
{
    enum StrokeMode {Box,Sort,RangeLeft,RangeRight}
    sealed class Stroke {
        internal StrokeMode Mode;
        internal Point Start,Last;
        internal double Left,Top;
        internal long Anchor;
        internal int Segment;
        internal TimelineRow Row;
    }
    Stroke stroke;
    readonly Stopwatch clock=Stopwatch.StartNew();
    int RowIndex(Point p){return (int)Math.Floor((p.Y-host.Header+host.TopOffset)/Row);}
    TimelineRow RowAt(Point p){
        int i=RowIndex(p);
        return p.Y<host.Header || i<0 || i>=host.VisibleRows.Count?null:host.VisibleRows[i];
    }
    // 整块移动测试左、中、右三个抓取点；调整边缘时只移动当前边缘。
    struct SnapMatch {
        internal double Line,Distance;
        internal long Time;
        internal int Source,Target;
        internal TimelineItem Block;
        internal bool Junction;
        internal void Consider(double x,int source,double line,long time,double radius,
                               TimelineItem block=null,int target=0,bool junction=false){
            double d=Math.Abs(x-line);
            if(time<0 || d>radius)return;
            // 两个相邻按键的共用边界优先于附近的块中心，避免低倍率下被抢走。
            if(Junction && target==1)return;
            // 光标或刻度与实际边界重合时保留目标指令，供写回时判断执行顺序。
            bool exactBlock=d==Distance && Block==null && block!=null;
            if(!exactBlock && !(junction && Target==1) && (d>Distance || (d==Distance && (!junction || Junction))))return;
            Line=line;Time=time;Distance=d;Source=source;Target=target;Block=block;Junction=junction;
        }
    }
    // 间隔只在时间尺上，轨道列表中找不到。相邻间隔折叠时边界仍可吸附。
    SnapMatch FindGapBoundary(double left,double width,int s,bool span=false){
        var best=new SnapMatch{Line=double.NaN,Distance=double.MaxValue};
        if(!host.Snapping)return best;
        double radius=host.Zoom<1?AtomAlignRadius:6;
        for(int i=host.FirstRulerGap(left-radius);i<host.Gaps.Count;i++){
            var gap=host.Gaps[i];
            if(gap.X>left+width+radius)break;
            if(gap.Segment!=s || !gap.IsBlockedGap)continue;
            double start=host.At(gap.BlockedStart,s),end=host.Project(gap.BlockedEnd,false);
            if(span){
                best.Consider(left,0,end,gap.BlockedEnd,radius);
                best.Consider(left,0,start,gap.BlockedStart,radius);
                if(start>=width)best.Consider(left+width,2,start,gap.BlockedStart,radius);
                if(end>=width)best.Consider(left+width,2,end,gap.BlockedEnd,radius);
                continue;
            }
            for(int point=0;point<3;point++){
                double offset=point*width/2,x=left+offset;
                if(start>=offset)best.Consider(x,point,start,gap.BlockedStart,radius);
                if(end>=offset)best.Consider(x,point,end,gap.BlockedEnd,radius);
            }
        }
        return best;
    }
    SnapMatch FindSnap(double left,double width,int s,int lane,bool ticks,bool diamond=false){
        var best=new SnapMatch{Line=double.NaN,Distance=double.MaxValue};
        if(!host.Snapping)return best;
        int count=width>0?3:1;
        double radius=host.Zoom<1?AtomAlignRadius:6;
        long step=TickInterval(host.Zoom);
        for(int point=0;point<count;point++){
            double offset=point*width/2,x=left+offset;
            if(segment==s && host.At(cursor,s)>=offset)best.Consider(x,point,host.At(cursor,s),cursor,6);
            if(origin==s && host.At(anchor,s)>=offset)best.Consider(x,point,host.At(anchor,s),anchor,6);
            // 每个抓取点独立二分，拖动长块时不扫描中间所有指令。
            for(int pass=0;pass<2;pass++){
                for(int i=0;i<host.Lanes.Count;i++){
                    if((i==lane)!=(pass==0))continue;
                    var list=host.Lanes[i];
                    for(int k=First(list,x-radius);k<list.Count;k++){
                        var b=list[k];
                        if(b.X>x+radius)break;
                        if(b.Segment!=s || (drag!=null && (b==drag.Block || host.Chosen(b))) ||
                           (stroke!=null && host.Chosen(b)))continue;
                        // 原子之间只吸附中心，整列衔接由 AdjacentAtom 和 AtomCell 处理。
                        if(diamond && drag!=null && drag.Block.Diamond && b.Diamond){
                            double center=(b.X+b.Right)/2;
                            if(point==1 && center>=offset)best.Consider(x,point,center,b.Start,AtomAlignRadius,b,1);
                            continue;
                        }
                        // 特殊原子的左端只接受菱形的右尖，右端只接受左尖。
                        if(b.IsBarrier && diamond && drag!=null && !drag.ShortMove){
                            if(point==2)best.Consider(x,point,b.X,b.Start,radius,b,0);
                            if(point==0)best.Consider(x,point,b.Right,b.End,radius,b,2);
                            continue;
                        }
                        if(b.X>=offset)best.Consider(x,point,b.X,b.Start,radius,b,0,SharedKeyEdge(list,k-1));
                        if(b.Last!=s)continue;
                        if(b.Right>=offset)best.Consider(x,point,b.Right,b.End,radius,b,2,SharedKeyEdge(list,k));
                        if(b.IsBarrier)continue;
                        double mid=(b.X+b.Right)/2;
                        if(mid>=offset && Math.Abs(mid-x)<=radius){
                            int unused;
                            long time=b.DrawAsAtom?b.Start:host.Time(mid,out unused);
                            best.Consider(x,point,mid,time,radius,b,1);
                        }
                    }
                }
            }
        }
        // 刻度仅在没有命中指令、光标或选区边界时补位。
        if(ticks && double.IsNaN(best.Line)){
            for(int point=0;point<count;point++){
                double offset=point*width/2,x=left+offset;
                long time=(long)Math.Round(host.Inverse(x)/step)*step;
                double line=host.At(time,s);
                if(line>=offset && host.SegmentAt(time)==s)best.Consider(x,point,line,time,radius);
            }
        }
        if(diamond && drag!=null && !drag.ShortMove && !double.IsNaN(best.Line) && host.InBlockedGap(best.Time,s))best.Line=double.NaN;
        // 普通块和手柄按可见位置定位，菱形另存显示偏移并保留目标的真实时刻。
        if(!diamond && best.Block!=null && best.Block.DrawAsAtom && !best.Block.Diamond){
            int actualSegment;
            best.Time=host.Time(best.Line,out actualSegment);
            if(actualSegment!=s)best.Line=double.NaN;
        }
        return best;
    }
    long SnapTime(long t,int s,int lane,out double line){
        double x=host.At(t,s);
        var match=FindGapBoundary(x,0,s,true);
        if(double.IsNaN(match.Line))match=FindSnap(x,0,s,lane,true);
        if(drag!=null && match.Block!=null && match.Block.Diamond && !double.IsNaN(match.Line))
            drag.Boundary="dock~"+match.Block.Id+"~"+(match.Target+1);
        line=match.Line;
        return double.IsNaN(line)?t:match.Time;
    }
    long SnapGapTime(long t,int s,out double line){
        var match=FindSnap(host.At(t,s),0,s,-1,false);
        line=match.Line;
        if(!host.Snapping)return t;
        if(!double.IsNaN(line))return match.Time;
        long step=host.Zoom>=1?1:10;
        long result=Math.Max(0,(long)Math.Round(t/(double)step)*step);
        line=host.At(result,s);
        return result;
    }
    bool StartStroke(Point p,MouseButton button,int clicks){
        if(button==MouseButton.Middle)return false;
        var row=RowAt(p);
        if(host.Life && p.X<Label)return true;
        if(button==MouseButton.Right && p.X<Label){
            if(row!=null)host.RowMenu(row);
            return true;
        }
        if(button!=MouseButton.Left)return false;
        if(host.ReadOnly && p.Y>=host.Header)return true;
        int s;
        long t=host.Time(p.X-Offset,out s);
        var st=new Stroke{Start=p,Last=p,Row=row,Left=host.Left,Top=host.TopOffset,Segment=s,Anchor=t};
        if(p.X<Label){
            if(row==null)return true;
            st.Mode=StrokeMode.Sort;
        } else if(p.Y<TimelineHost.TickHeight){
            if(clicks>1 || anchor==cursor)return false;
            if(Math.Abs(p.X-Offset-host.At(anchor,origin))<=6)st.Mode=StrokeMode.RangeLeft;
            else if(Math.Abs(p.X-Offset-host.At(cursor,segment))<=6)st.Mode=StrokeMode.RangeRight;
            else return false;
        } else if(row==null){
            if(p.Y<host.Header || clicks!=1)return false;
            st.Mode=StrokeMode.Box;
        }else {
            var target=AtPoint(p).FirstOrDefault();
            if(target!=null){
                if(host.Locked(target)){host.Pick(target,1);host.Message(host.T(44),2);return true;}
                return false;
            }else if(clicks==2){
                if(row.Locked)host.Message(host.T(44),2);
                else host.PickKey(row,t,s);
                return true;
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
        if(st.Mode==StrokeMode.RangeLeft){anchor=t;origin=s;}
        else if(st.Mode==StrokeMode.RangeRight){cursor=t;segment=s;}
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
                    host.Pick(null,1);
                    anchor=cursor=st.Anchor;origin=segment=st.Segment;CursorLayer();
                }else host.Choose(BoxItems(st,p));
                break;
        }
    }
    void Shade(DrawingContext dc,Rect rect,Brush color){
        dc.PushOpacity(.34);dc.DrawRectangle(color,null,rect);dc.Pop();dc.DrawRectangle(null,new Pen(color,1.5),rect);
    }
    void StrokeLayer(DrawingContext dc){
        var st=stroke;
        if(st!=null){
            if(st.Mode==StrokeMode.Box)Shade(dc,Box(st,st.Last),accent);
            if(st.Mode==StrokeMode.Sort)dc.DrawLine(new Pen(accent,2),new Point(Label,st.Last.Y),new Point(ActualWidth,st.Last.Y));
        }
        if(anchor!=cursor){
            foreach(double x in new[]{host.At(anchor,origin)+Offset,host.At(cursor,segment)+Offset})
                dc.DrawRectangle(accent,null,new Rect(x-3,1,6,10));
        }
    }
}
