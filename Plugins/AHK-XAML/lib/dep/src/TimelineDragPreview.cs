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
    double dropAnchor=double.NaN;

    internal void AnchorDrop(TimelineItem item,double left){
        dropId=item.Id;
        dropAnchor=left;
    }
    void AlignDrop(TimelineItem item,double anchor){
        if(item==null || double.IsNaN(anchor))return;
        double left=Math.Max(0,item.X-anchor);
        if(Math.Abs(left-Left)<.5)return;
        horizontal.Maximum=Math.Max(horizontal.Maximum,left);
        horizontal.Value=left;
    }
    internal TimelineHost ProjectDrag(string data,TimelineItem focus,TimelineRow target,double anchor){
        if(previewHost==null)
            previewHost=new TimelineHost(new Border(),previewHeader,(key,done)=>done(CommandIcon(key)),ignore=>{});
        var view=previewHost;
        view.Relieve();
        view.scale=scale;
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
        foreach(string entry in data.Split(';')){
            string[] f=entry.Split(',');
            if(f.Length!=11)return null;
            TimelineItem source;
            byId.TryGetValue(f[0],out source);
            var b=new TimelineItem{Order=view.items.Count+1,Id=(view.items.Count+1).ToString(),Pair="",
                Kind=f[1],Start=long.Parse(f[2]),End=long.Parse(f[3]),Mark=f[4],Flags=int.Parse(f[5]),
                Low=long.Parse(f[6]),High=long.Parse(f[7]),Count=long.Parse(f[8]),Hold=long.Parse(f[9]),Pause=long.Parse(f[10]),
                Label="",Key="",Target=""};
            if(source!=null){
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
        view.Scroll(Left,TopOffset);
        view.AlignDrop(view.Selected,anchor);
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
        if(drag==null || drag.Invalid || !drag.Moved || drag.Swap!=null || drag.Drop!=null)return;
        double anchor=drag.Op=="atomMove"?drag.GhostX-Label-TimelineHost.DiamondWidth/2:double.NaN;
        candidate=host.ProjectDrag(data,drag.Block,drag.Target,anchor);
    }
    bool DrawCandidate(DrawingContext dc){
        if(pendingFrame!=null && host.Waiting){
            content.Opacity=0;
            dc.DrawDrawing(pendingFrame);
            return true;
        }
        if(candidate==null || drag==null || drag.Invalid || drag.Level==2)return false;
        var view=candidate.surface;
        content.Opacity=0;
        dc.PushOpacity(.78);
        dc.DrawDrawing(view.content.Drawing);
        dc.Pop();
        var b=candidate.Selected;
        if(b!=null){
            double x=b.X+view.Offset,y=b.Kind=="gap"?1:candidate.Header+b.Track*Row-candidate.TopOffset+2;
            double width=Math.Max(3,b.Right-b.X),height=b.Kind=="gap"?TimelineHost.TickHeight-2:Row-4;
            var brush=drag.Level==1?Brushes.DarkOrange:Brushes.SeaGreen;
            dc.PushClip(new RectangleGeometry(new Rect(Label,0,ActualWidth-Label,ActualHeight)));
            if(b.Diamond){
                double half=TimelineHost.DiamondWidth/2;
                dc.DrawGeometry(null,new Pen(brush,2),DiamondGeometry(x+half,y+height/2,half,half));
            }else dc.DrawRoundedRectangle(null,new Pen(brush,2),new Rect(x,y,width,height),3,3);
            if(!double.IsNaN(drag.Snap)){
                double line=drag.Op=="right"||drag.Op=="upper"||drag.Op=="gap"?x+width:
                    drag.Op=="lower"?candidate.At(b.Start+b.Low,b.Segment)+view.Offset:x;
                dc.DrawLine(new Pen(brush,1),new Point(line,0),new Point(line,ActualHeight));
            }
            dc.Pop();
        }
        return true;
    }
}
