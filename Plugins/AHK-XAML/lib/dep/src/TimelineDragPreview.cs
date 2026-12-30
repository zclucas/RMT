using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

internal sealed partial class TimelineHost
{
    // Keep the hit-test ruler immutable while projecting the candidate edit.
    string[] previewHeader;
    TimelineHost previewHost;

    internal TimelineHost ProjectDrag(string data,TimelineItem focus,TimelineRow target,TimelineItem resized=null,long shift=0,bool lead=false){
        if(previewHost==null)
            previewHost=new TimelineHost(new Border(),previewHeader,(key,done)=>done(CommandIcon(key)),ignore=>{});
        var view=previewHost;
        view.Relieve();
        view.scale=scale;
        view.Partial=Partial;
        view.viewport=viewport;
        view.expandedCuts.UnionWith(expandedCuts);
        view.rowsInitialized=true;
        view.autoRows.Clear();
        var rows=new Dictionary<TimelineRow,TimelineRow>();
        foreach(var row in autoRows){
            var clone=new TimelineRow{Key=row.Key,Target=row.Target,Kind=row.Kind,Hidden=row.Hidden,Locked=row.Locked};
            rows[row]=clone;
            view.autoRows.Add(clone);
        }
        view.total=0;
        if(resized!=null){
            long tail=focus.Start;
            if(!lead && focus.Pair!="" && resized.End!=focus.End){
                foreach(var item in items){
                    if(item.Order<=focus.Order || item.Order>=focus.ReleaseOrder)continue;
                    if(item.Kind=="gap" && item.Mark=="")continue;
                    tail=Math.Max(tail,item.End>focus.End?item.Start:item.End);
                }
                shift=Math.Max(resized.End,tail)-focus.End;
            }
            int crossed=0;
            if(!lead && focus.TimedKey && focus.Count==1 && resized.End>focus.End){
                int stop=focus.Pair!=""?focus.ReleaseOrder-1:focus.Order;
                foreach(var item in items){
                    if(item.Order<=stop)continue;
                    if(item.Kind!="gap" || item.End>resized.End)break;
                    if(item.IsBlockedGap){
                        crossed=item.Order;shift=resized.End-item.End;
                    }
                }
            }
            foreach(var source in items){
                var b=source.PreviewCopy();
                if(source==focus){
                    view.Selected=resized;
                    if(lead){
                        view.items.Add(resized);
                        b.Start+=shift;b.End+=shift;
                    }else b=resized;
                }else if(crossed!=0){
                    if(b.Order>crossed){b.Start+=shift;b.End+=shift;}
                }else if(shift!=0){
                    bool paired=!lead && focus.Pair!="";
                    bool follows=paired && focus.ReleaseOrder>0 ? source.Order>=focus.ReleaseOrder :
                        source.Order>focus.Order && (!paired || source.Start>=focus.End);
                    if(follows){
                        b.Start+=shift;b.End+=shift;b.Dock=default(TimelineDock);
                    }else if(paired && source.Order>focus.Order){
                        if(b.Pair!="" && b.ReleaseOrder>focus.ReleaseOrder)b.End+=shift;
                        if(b.Kind=="gap" && b.Mark=="" && b.Start>=tail){
                            b.End=Math.Min(b.End,focus.End+shift);
                            if(b.End<=b.Start)continue;
                            b.Label=(b.End-b.Start)+" ms";
                        }
                    }else if(source.Pair!="" && source.End>=focus.End &&
                        (!focus.IsWait || source.ReleaseOrder>focus.Order))b.End+=shift;
                }else if(b.Kind=="gap" && b.Mark=="" && focus.TimedKey){
                    // 调边消耗相邻固定间隔，旧端点不能继续切分压缩区。
                    if(b.End==focus.Start && resized.Start!=focus.Start)b.End=resized.Start;
                    if(b.Start==focus.End && resized.End!=focus.End)b.Start=resized.End;
                    if(b.End<=b.Start)continue;
                    b.Label=(b.End-b.Start)+" ms";
                }
                if(source.AutoRow!=null)rows.TryGetValue(source.AutoRow,out b.AutoRow);
                if(b.Boundary)view.Breaks.Add(b);
                view.TrackExtent(b);
                view.items.Add(b);
                view.byId[b.Id]=b;
            }
            view.total=Math.Max(resized.End,total+shift);
        }else foreach(string entry in data.Split(';')){
            string[] f=entry.Split(',');
            if(f.Length!=11)return null;
            TimelineItem source;
            byId.TryGetValue(f[0],out source);
            var b=new TimelineItem{Order=view.items.Count+1,Id=(view.items.Count+1).ToString(),Pair="",
                Kind=f[1],Start=long.Parse(f[2]),End=long.Parse(f[3]),Mark=f[4],Flags=int.Parse(f[5]),
                Low=long.Parse(f[6]),High=long.Parse(f[7]),Count=long.Parse(f[8]),Hold=long.Parse(f[9]),Pause=long.Parse(f[10]),
                Label="",Key="",Target=""};
            if(source!=null){
                b.Flags|=source.Flags&1;
                b.Key=source.Key;b.Target=source.Target;b.Icon=source.Icon;
                b.Label=b.Kind=="key" && !b.Diamond?b.Key+(b.Count>1?" ×"+b.Count:""):source.Label;
                var row=source==focus && target!=null?target:source.AutoRow;
                if(row!=null)rows.TryGetValue(row,out b.AutoRow);
                if(source==focus && view.Selected==null)view.Selected=b;
            }
            view.TrackExtent(b);
            view.items.Add(b);
            view.byId[b.Id]=b;
            view.total=Math.Max(view.total,b.End);
        }
        var size=surface.RenderSize;
        view.surface.Resources["TextMain"]=TryFindResource("TextMain") as Brush??Brushes.Black;
        view.surface.Resources["Accent"]=TryFindResource("Accent") as Brush??Brushes.DodgerBlue;
        view.surface.Measure(size);
        view.surface.Arrange(new Rect(size));
        view.Rebuild(false);
        view.ScrollVertical(TopOffset);
        return view;
    }
}

internal sealed partial class TimelineSurface
{
    TimelineHost candidate;
    // Keep the accepted frame visible while the editor rebuilds a long timeline.
    DrawingGroup pendingFrame;
    internal void EndFrame(){
        if(pendingFrame==null)return;
        pendingFrame=null;
        content.Opacity=1;
        CursorLayer();
    }
    internal void ClearCandidate(){
        candidate=null;
        content.Opacity=1;
    }
    internal void ShowCandidate(string data){
        ClearCandidate();
        if(MovingBlock || ResizingKey || drag==null || drag.Invalid || !drag.Moved || drag.Swap!=null || drag.Drop!=null)return;
        candidate=host.ProjectDrag(data,drag.Block,drag.Target);
    }
    void ProjectResize(Gesture g){
        if(host.LocalResize)return;
        var source=g.Block;
        var b=source.PreviewCopy();
        long shift=0;
        switch(g.Op){
            case "right": case "left":
                long span=b.Count>1?RepeatSpan(g):g.Z-g.A;
                b.Start=g.Op=="left"?g.End-span:g.Start;
                b.End=b.Start+span;
                if(g.Op=="right" && source.TimedKey && b.Mark=="")shift=b.End-g.End;
                break;
            case "lead":
                shift=g.Z-g.A;
                if(shift==0)return;
                b=new TimelineItem{Id="lead",Kind="gap",Start=g.A,End=g.Z,Flags=1,Mark="",Key="",Pair="",Label=shift+" ms"};
                break;
            case "gap": case "lower": case "upper":
                if(g.Op=="lower")b.Low=g.Z;
                if(g.Op=="upper")b.High=g.Z;
                if(b.HighVar)b.High=Math.Max(b.High,b.Low);
                if(b.LowVar)b.Low=Math.Min(b.High,b.Low);
                b.End=g.Op=="gap"?g.Z:b.Start+b.High;
                b.Label=GapDragText(g,source);
                shift=b.End-source.End;
                break;
            case "waitSize": case "waitLow": case "waitHigh":
                if(g.Op=="waitLow")b.Low=g.Z;
                if(g.Op=="waitHigh")b.High=g.Z;
                b.End=b.Start+(g.Op=="waitSize"?g.Z:b.High);
                b.Label=ResizeText(g);
                shift=b.End-source.End;
                break;
            case "downEdge": b.Start=Math.Min(g.A,b.End);break;
            case "upEdge": b.End=Math.Max(g.Z,b.Start);break;
            default:return;
        }
        candidate=host.ProjectDrag(null,source,null,b,shift,g.Op=="lead");
    }
    string ResizeText(Gesture g){
        var b=g.Block;
        switch(g.Op){
            case "lower": case "upper":
                return GapDragText(g,b)+(b.Mark=="random"?" ms":"");
            case "waitLow": return g.Z+"–"+b.High+" ms";
            case "waitHigh": return b.Low+"–"+g.Z+" ms";
            case "waitSize": return b.WaitInSeconds?(g.Z/1000)+"s":g.Z+" ms";
            case "retry": return g.Z+" ms";
            case "left": case "right":
                if(b.Count>1)return host.KeyDuration(g.A,g.RepeatEnd>=0?g.RepeatEnd:g.Z,b.Segment)+"   ×"+b.Count+"\n"+
                    host.EditWord(6)+"  "+RepeatValue(g,b.RatioHold)+" ms\n"+
                    host.EditWord(11)+"  "+RepeatValue(g,b.RatioPause)+" ms";
                return host.KeyDuration(g.A,g.Z,b.Segment);
            case "lead": case "gap": case "downEdge": case "upEdge":
                return Math.Max(0,g.Z-g.A)+" ms";
            default:return "";
        }
    }
    // 指示线和提示只存在于鼠标叠加层，不进入松手后的保留帧。
    void DrawResizeGuide(DrawingContext dc){
        var g=drag;
        if(g==null || !g.Moved || g.Drop!=null || ActualWidth<Label+40)return;
        string text=ResizeText(g);
        if(text=="")return;
        if(g.LimitHint!="")text+="\n"+g.LimitHint;
        if(g.Op=="right" && g.Z<g.End && g.Block.TimedKey)
            text+="\n"+host.EditWord(ShiftPressed?22:23);
        var view=candidate??host;
        var b=candidate==null?g.Block:candidate.Selected;
        if(b==null)return;
        double edge=g.Op=="left" || g.Op=="downEdge"?b.X:
            g.Op=="waitLow"?view.WaitLowX(b):g.Op=="lower"?view.At(b.Start+b.Low,b.Segment):b.Right;
        edge+=view.surface.Offset;
        double y=b.Kind=="gap" || g.Op=="lead"?TimelineHost.TickHeight/2.0:
            view.Header+(b.Track+.5)*Row-view.TopOffset;
        double x=Math.Max(Label,Math.Min(ActualWidth-1,last.X));
        Brush color=g.Level==2?Brushes.Firebrick:accent;
        dc.PushClip(new RectangleGeometry(new Rect(Label,0,ActualWidth-Label,ActualHeight)));
        if(Math.Abs(edge-x)>2){
            double guideY=b.Kind=="gap" || g.Op=="lead"?TimelineHost.TickHeight-1:Math.Min(ActualHeight-1,y+Row/2-1);
            var dashed=new Pen(color,1.5){DashStyle=DashStyles.Dash};
            dc.DrawLine(new Pen(color,1),new Point(edge,y),new Point(edge,guideY));
            dc.DrawLine(dashed,new Point(edge,guideY),new Point(x,guideY));
        }
        dc.DrawLine(new Pen(color,1.5),new Point(x,0),new Point(x,ActualHeight));
        dc.DrawEllipse(color,null,new Point(x,y),3,3);
        var label=new FormattedText(text,System.Globalization.CultureInfo.CurrentUICulture,
            FlowDirection.LeftToRight,face,Math.Min(14,font),Brushes.White,dpi);
        label.MaxTextWidth=Math.Min(600,ActualWidth-Label-24);
        double w=Math.Ceiling(label.Width)+18,h=Math.Ceiling(label.Height)+10;
        double left=x+w+16<ActualWidth?x+12:Math.Max(Label+2,x-w-12);
        double top=last.Y>h+16?last.Y-h-12:last.Y+16;
        top=Math.Max(1,Math.Min(ActualHeight-h-1,top));
        dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromArgb(245,37,42,51)),new Pen(color,1),
            new Rect(left,top,w,h),5,5);
        dc.DrawText(label,new Point(left+9,top+5));
        dc.Pop();
    }
    bool DrawCandidate(DrawingContext dc){
        if(pendingFrame!=null && host.Waiting){
            content.Opacity=0;
            dc.DrawDrawing(pendingFrame);
            return true;
        }
        if(candidate==null || drag==null || drag.Invalid)return false;
        var view=candidate.surface;
        content.Opacity=0;
        dc.DrawDrawing(view.content.Drawing);
        var b=candidate.Selected;
        if(b!=null){
            double x=b.X+view.Offset,y=b.Kind=="gap"?1:candidate.Header+b.Track*Row-candidate.TopOffset+2;
            double width=Math.Max(3,b.Right-b.X),height=b.Kind=="gap"?TimelineHost.TickHeight-2:Row-4;
            Brush brush=drag.Level==2?Brushes.Firebrick:accent;
            dc.PushClip(new RectangleGeometry(new Rect(Label,0,ActualWidth-Label,ActualHeight)));
            if(b.DrawAsAtom){
                double half=TimelineHost.MinBlockWidth/2;
                dc.DrawGeometry(null,new Pen(brush,2),DiamondGeometry(x+half,y+height/2,half,Math.Min(half,(Row-2)/2)));
            }else dc.DrawRoundedRectangle(null,new Pen(brush,2),new Rect(x,y,width,height),3,3);
            if(!double.IsNaN(drag.Snap)){
                double line=drag.Op=="waitLow"?candidate.WaitLowX(b)+view.Offset:
                    drag.Op=="right"||drag.Op=="upper"||drag.Op=="gap"||b.IsWait?x+width:
                    drag.Op=="lower"?candidate.At(b.Start+b.Low,b.Segment)+view.Offset:x;
                dc.DrawLine(new Pen(brush,1),new Point(line,0),new Point(line,ActualHeight));
            }
            dc.Pop();
        }
        return true;
    }
}
