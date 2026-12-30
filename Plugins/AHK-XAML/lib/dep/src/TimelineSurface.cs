using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using System.Globalization;

// Retained layers, independent of the number of commands in the tree.
internal sealed partial class TimelineSurface : FrameworkElement
{
    const double Label = TimelineHost.Labels, Row = TimelineHost.Lane;
    readonly TimelineHost host;
    readonly VisualCollection visuals;
    readonly DrawingVisual hoverLayer=new DrawingVisual();
    TimelineItem hoverBlock;
    string hoverAction;
    readonly DrawingVisual content = new DrawingVisual(), overlay = new DrawingVisual();
    readonly DispatcherTimer timer = new DispatcherTimer { Interval=TimeSpan.FromMilliseconds(32) };
    // 密集视图共享一段连续存储，保留每个命中区域，避免每帧创建数万个 Tuple。
    struct HitRegion {
        internal Rect Item1;
        internal TimelineItem Item2;
        internal HitRegion(Rect bounds,TimelineItem item){Item1=bounds;Item2=item;}
        // 共用边界归右侧或下一行，悬停提示和按下选择必须命中同一条指令。
        internal bool Contains(Point p,double header){
            return p.X>=Item1.Left && p.X<Item1.Right && p.Y>=Item1.Top && p.Y<Item1.Bottom &&
                (p.Y>=header || Item2.Track<0);
        }
    }
    readonly List<HitRegion> hits = new List<HitRegion>();
    readonly Typeface face = new Typeface("Segoe UI, Microsoft YaHei UI");
    Brush ink, accent;
    double font, dpi;
    long cursor, anchor;
    int segment, origin;
    Point last;
    bool pan, range;
    internal long CursorTime { get { return cursor; } }
    double Offset { get { return Label-host.Left; } }

    internal TimelineSurface(TimelineHost owner){
        host=owner;Focusable=true;ClipToBounds=true;
        durationTimer.Tick+=delegate{CommitWheelDuration();};
        visuals=new VisualCollection(this){content,hoverLayer,overlay};
        timer.Tick+=delegate {
            if(!IsMouseCaptured || pan)return;
            if(drag!=null && drag.FoldPending && clock.ElapsedMilliseconds-drag.FoldSince>=FoldDelay)
                MoveBlock(last);
            if(drag!=null && drag.Moved && drag.Op=="move"){
                HoverPath(last);
                if(last.Y<0)return;
            }
            if(last.Y<host.Header+8 || last.Y>ActualHeight-8)
                host.ScrollVertical(host.TopOffset+(last.Y<host.Header+8?-10:10));
            if(stroke!=null && stroke.Mode==StrokeMode.Sort)return;
        };
        Loaded+=delegate{ Refresh(); };
        SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty,"TextMain");
    }
    protected override void OnDpiChanged(DpiScale oldDpi,DpiScale newDpi){
        base.OnDpiChanged(oldDpi,newDpi);
        Refresh();
    }
    protected override void OnPropertyChanged(DependencyPropertyChangedEventArgs e){
        base.OnPropertyChanged(e);
        if(host!=null && IsLoaded && e.Property==System.Windows.Documents.TextElement.ForegroundProperty)Refresh();
    }
    protected override int VisualChildrenCount { get {return visuals.Count;} }
    protected override Visual GetVisualChild(int i){ return visuals[i]; }
    bool DragChangesContent {
        get{return MovingBlock || ResizingKey || (drag!=null && (drag.Op=="lead" || (drag.Block!=null && drag.Block.Kind=="gap")));}
    }
    internal void Stop(){
        ClearTransfer();
        bool refresh=DragChangesContent,collapse=ExpandedKey>=0;
        proposed=null;parentOpen=false;breadcrumbSince=-1;hoverId=null;timer.Stop();stroke=null;drag=null;host.CancelPreview();
        if(IsMouseCaptured)ReleaseMouseCapture();
        ClearHover();
        if(collapse)host.ReindexDrag();
        else if(refresh){host.BuildScale();Refresh();}
        else CursorLayer();
    }
    internal void ClearLayers(){
        pendingFrame=null;content.Opacity=1;
        ClearHover();
        hits.Clear();rulerGapHits.Clear();
        using(content.RenderOpen()){}
        using(overlay.RenderOpen()){}
    }
    void Text(DrawingContext dc,string text,double x,double y,double width,Brush brush){
        if(width<4 || string.IsNullOrEmpty(text))return;
        var ft=new FormattedText(text,CultureInfo.CurrentUICulture,FlowDirection.LeftToRight,face,font,brush,dpi);
        ft.MaxTextWidth=Math.Min(10000,width);ft.MaxLineCount=1;ft.Trimming=TextTrimming.CharacterEllipsis;
        dc.DrawText(ft,new Point(x,y-ft.Height/2));
    }
    static int KeyWarning(TimelineItem b){
        return b.BranchEdge?-1:b.Mark=="repeat"?12:b.Mark=="up"?13:-1;
    }
    static readonly Brush loopColor=LoopColor(0x44,0x51,0xB3),zeroLoopColor=LoopColor(0x69,0x70,0x91);
    static Brush LoopColor(byte r,byte g,byte b){
        var brush=new SolidColorBrush(Color.FromRgb(r,g,b));
        brush.Freeze();
        return brush;
    }
    static Brush ColorFor(TimelineItem b){
        if(KeyWarning(b)>=0)return Brushes.DarkGoldenrod;
        if(b.Mark=="call")return Brushes.MediumSlateBlue;
        if(b.Mark=="trigger")return Brushes.MediumPurple;
        if(b.Mark=="search")return Brushes.Chocolate;
        if(b.Mark=="loop")return b.Cycles==0?zeroLoopColor:loopColor;
        switch(b.Kind){
            case "key":return Brushes.SteelBlue;
            case "joy":return Brushes.BlueViolet;
            case "mouse":return Brushes.Teal;
            case "wait":return Brushes.SlateBlue;
            case "point":return Brushes.SeaGreen;
            case "search":return Brushes.Chocolate;
            case "container":case "branch":return Brushes.SlateBlue;
            case "unknown":return Brushes.DarkGoldenrod;
            default:return Brushes.SlateGray;
        }
    }
    internal void Refresh(){
        host.PositionBranches();
        ClearHover();
        double w=ActualWidth,h=ActualHeight;
        if(w<=Label || h<host.Header){ClearLayers();return;}
        ink=TryFindResource("TextMain") as Brush??Brushes.Black;
        accent=TryFindResource("Accent") as Brush??Brushes.DodgerBlue;
        font=Math.Min(17,System.Windows.Documents.TextElement.GetFontSize(host));
        dpi=VisualTreeHelper.GetDpi(this).PixelsPerDip;
        hits.Clear();
        using(var dc=content.RenderOpen()){
            dc.DrawRectangle(Brushes.Transparent,null,new Rect(0,0,w,h));
            dc.PushOpacity(.06);
            dc.DrawRectangle(ink,null,new Rect(0,0,Label,h));
            dc.DrawRectangle(ink,null,new Rect(Label,0,w-Label,host.Header));
            dc.Pop();
            Text(dc,host.Word(24)+" ms",7,TimelineHost.TickHeight/2.0,Label-10,ink);
            DrawRulerGaps(dc,w,false);
            Ruler(dc,w,h);
            DrawRulerGaps(dc,w,true);
            double y=TimelineHost.TickHeight;
            dc.PushClip(new RectangleGeometry(new Rect(0,host.Header,w,h-host.Header)));
            if(host.IsBranch){
                // 从搜索或循环块左缘起，临时轨道沿用主题强调色。滚过原点后不固定起点线。
                dc.PushOpacity(.07);
                dc.DrawRectangle(accent,null,new Rect(Label,host.Header,w-Label,h-host.Header));
                dc.Pop();
                if(host.Left<1){
                    dc.PushOpacity(.72);
                    dc.DrawLine(new Pen(accent,1.5),new Point(Label+1,host.Header),new Point(Label+1,h));
                    dc.Pop();
                }
            }
            DrawBlockedGapBands(dc,w,h);
            for(int i=(int)(host.TopOffset/Row);i<host.Lanes.Count;i++){
                y=host.Header+i*Row-host.TopOffset;
                if(y>=h)break;
                var path=host.VisibleRows[i].Path;
                if(path!=null)DrawPath(dc,path,y);
                else DrawRow(dc,host.Lanes[i],y,Row,host.Title(i));
            }
            DrawCompressedBands(dc,w,h);
            if(host.IsBranch && host.Selected!=null && host.Selected.Kind=="gap"){
                var selected=host.Selected;
                double x=selected.X+Offset,r=host.GapRight(selected)+Offset;
                dc.DrawRoundedRectangle(null,new Pen(accent,1.4),new Rect(x,host.Header+2,Math.Max(3,r-x),Row-4),2,2);
            }
            dc.Pop();
        }
        CursorLayer();
    }
    static readonly Brush blockedGapHatch=CreateBlockedGapHatch();
    static Brush CreateBlockedGapHatch(){
        var tile=new Rect(0,0,10,10);
        var drawing=new DrawingGroup();
        using(var dc=drawing.Open()){
            dc.PushOpacity(.07);
            dc.DrawRectangle(Brushes.DarkGoldenrod,null,tile);
            dc.Pop();
            var pen=new Pen(Brushes.DarkGoldenrod,1.5);
            dc.PushOpacity(.42);
            dc.DrawLine(pen,new Point(-1,4),new Point(6,11));
            dc.DrawLine(pen,new Point(4,-1),new Point(11,6));
            dc.Pop();
        }
        var brush=new DrawingBrush(drawing){TileMode=TileMode.Tile,Viewbox=tile,Viewport=tile,
            ViewboxUnits=BrushMappingMode.Absolute,ViewportUnits=BrushMappingMode.Absolute};
        brush.Freeze();
        return brush;
    }
    void DrawBlockedGapBands(DrawingContext dc,double w,double h){
        double top=host.Header,bottom=Math.Min(h,top+host.Lanes.Count*Row-host.TopOffset);
        if(bottom<=top)return;
        foreach(var hit in rulerGapHits){
            var gap=hit.Block;
            if(!gap.IsBlockedGap)continue;
            // Use the actual interval, excluding the ruler's minimum hit width.
            double left=Math.Max(Label,host.At(gap.BlockedStart,gap.Segment)+Offset);
            double right=Math.Min(w,host.Project(gap.BlockedEnd,false)+Offset);
            if(right>left)dc.DrawRectangle(blockedGapHatch,null,new Rect(left,top,right-left,bottom-top));
        }
    }
    void DrawCompressedBands(DrawingContext dc,double w,double h){
        double top=host.Header;
        double bottom=Math.Min(h,host.Header+host.Lanes.Count*Row-host.TopOffset);
        if(bottom<=top)return;
        var hatch=new Pen(ink,1);
        var edgePen=new Pen(ink,1){DashStyle=DashStyles.Dash};
        foreach(var cut in host.ScaleCuts(host.Left,host.Left+w-Label)){
            if(cut.Proportional)continue;
            double left=Math.Max(Label,cut.X+Offset);
            double right=Math.Min(w,cut.R+Offset);
            if(right<=left)continue;
            var band=new Rect(left,top,right-left,bottom-top);
            dc.PushClip(new RectangleGeometry(band));
            if(cut.Gap!=null){
                dc.PushOpacity(.12);
                dc.DrawRectangle(Brushes.LightGray,null,band);
                dc.Pop();
                var slash=new Pen(Brushes.Silver,1.5);
                double middle=(cut.X+cut.R)/2+Offset;
                for(double y=top+Row/2;y<bottom;y+=Row){
                    dc.DrawLine(slash,new Point(middle-6,y+5),new Point(middle-1,y-5));
                    dc.DrawLine(slash,new Point(middle+1,y+5),new Point(middle+6,y-5));
                }
                dc.Pop();
                continue;
            }
            dc.PushOpacity(.06);
            dc.DrawRectangle(ink,null,band);
            dc.Pop();
            dc.PushOpacity(.24);
            double span=bottom-top;
            const double step=9;
            double origin=cut.X+Offset;
            double start=origin+Math.Floor((left-span-origin)/step)*step;
            for(double x=start;x<right;x+=step)
                dc.DrawLine(hatch,new Point(x,bottom),new Point(x+span,top));
            dc.Pop();
            dc.Pop();
            dc.PushOpacity(.32);
            if(cut.X+Offset>=Label && cut.X+Offset<=w)
                dc.DrawLine(edgePen,new Point(cut.X+Offset,top),new Point(cut.X+Offset,bottom));
            if(cut.R+Offset>=Label && cut.R+Offset<=w)
                dc.DrawLine(edgePen,new Point(cut.R+Offset,top),new Point(cut.R+Offset,bottom));
            dc.Pop();
        }
    }
    static int First(List<TimelineItem> list,double x){
        int lo=0,hi=list.Count;
        while(lo<hi){
            int mid=(lo+hi)/2;
            if(list[mid].Right<x)lo=mid+1;else hi=mid;
        }
        return lo;
    }
    // At 100% one millisecond is one DIP. Keep neighbouring ticks legible at any zoom.
    internal static long TickInterval(double zoom){
        if(zoom>=.32 && zoom<=1.5)return 50;
        double target=(zoom>1.5?30:16)/zoom;
        long unit=1;
        while(unit*10<target)unit*=10;
        if(target<=unit)return unit;
        if(target<=unit*2)return unit*2;
        if(target<=unit*5)return unit*5;
        return unit*10;
    }
    // Whole seconds stay marked; the ticks inside a second count milliseconds again.
    static string TickLabel(long ms){
        if(ms<=0)return "0";
        if(ms%1000==0)return (ms/1000).ToString(CultureInfo.InvariantCulture)+"s";
        return (ms%1000).ToString(CultureInfo.InvariantCulture);
    }
    string RulerLabel(long ms){
        long origin=host.TimestampOrigin(host.SegmentAt(ms),ms);
        return origin>=0 ? "+"+(ms-origin).ToString(CultureInfo.InvariantCulture) : TickLabel(ms);
    }
    bool FindCut(List<TimelineHost.SpanMap> cuts,double px,out TimelineHost.SpanMap hit){
        for(int i=0;i<cuts.Count;i++){
            var cut=cuts[i];
            if(px>=cut.X+Offset-.5 && px<=cut.R+Offset+.5){hit=cut;return true;}
        }
        hit=default(TimelineHost.SpanMap);
        return false;
    }
    bool HitsCut(double left,double width){
        foreach(var cut in cutHits)
            if(left+width>cut.Area.Left-2 && left<cut.Area.Right+2)return true;
        return false;
    }
    void IndexFoldMarks(double w,bool hasCover,double coverStart,double coverEnd){
        cutHits.Clear();
        foreach(var cut in host.FoldMarks(host.Left,host.Left+w-Label)){
            if(cut.Proportional)continue;
            bool expanded=host.CutExpanded(cut);
            double left=Math.Max(Label,cut.X+Offset),right=Math.Min(w,cut.R+Offset);
            if(expanded){
                // Keep the first tick visible and reserve only the collapse button.
                left=Math.Max(left,Math.Min(left+22,right-22));
                right=Math.Min(right,left+22);
            }
            if(right<=left || LabelCovered(left,right-left,hasCover,coverStart,coverEnd))continue;
            cutHits.Add(new CutHit{Area=new Rect(left,0,right-left,TimelineHost.TickHeight),
                Origin=cut.Origin,Full=cut.Full,Expanded=expanded,Gap=cut.Gap!=null});
        }
    }
    bool GapCover(out double start,out double end){
        start=end=0;
        var selected=host.Selected;
        if(selected==null || selected.Kind!="gap")return false;
        start=Math.Max(Label,selected.X+Offset);
        double projected=Math.Max(selected.X+Offset+3,Math.Max(selected.Right+Offset,host.GapRight(selected)+Offset));
        end=Math.Min(ActualWidth,projected);
        return end>start;
    }
    static bool TickCovered(double x,bool covered,double start,double end){
        return covered && x>=start-1 && x<=end+1;
    }
    static bool LabelCovered(double left,double width,bool covered,double start,double end){
        return covered && left+width>start-2 && left<end+2;
    }
    void Ruler(DrawingContext dc,double w,double h){
        dc.PushClip(new RectangleGeometry(new Rect(Label,0,w-Label,h)));
        var cuts=host.ScaleCuts(host.Left,host.Left+w-Label).ToList();
        double coverStart,coverEnd;
        bool hasCover=GapCover(out coverStart,out coverEnd);
        IndexFoldMarks(w,hasCover,coverStart,coverEnd);
        // Anchor all ticks at t=0. Scrolling changes only the viewport, never the tick origin.
        // 右端标签位数不能影响整条刻度。较长标签由下方的碰撞检测避让。
        double pixels=Math.Max(40,3*font*.65+9);
        long minor=TickInterval(host.Zoom);
        double lastLabelEnd=Label-4;
        long leftMs=(long)Math.Round(host.LeftTime);
        long origin=host.TimestampOrigin(host.SegmentAt(leftMs),leftMs);
        if(leftMs>=1000 || origin>=0){
            long second=origin>=0 ? origin+(leftMs-origin)/1000*1000 : leftMs/1000*1000;
            double mark=Offset+host.Project(second,origin==second);
            string anchor=RulerLabel(second);
            double anchorWidth=font*anchor.Length*.64+5;
            double anchorLeft=Label+3;
            if(mark<Label-.01 && anchorLeft+anchorWidth<w && !HitsCut(anchorLeft,anchorWidth)
                && !LabelCovered(anchorLeft,anchorWidth,hasCover,coverStart,coverEnd)){
                Text(dc,anchor,anchorLeft,10,anchorWidth,ink);
                lastLabelEnd=anchorLeft+anchorWidth-4;
            }
        }
        int subdivisions=1;
        while(subdivisions*minor*host.Zoom<pixels)
            subdivisions=subdivisions==1?2:subdivisions==2?5:subdivisions*2;
        double step=(double)minor*subdivisions;
        var grid=new Pen(ink,1);
        double basis=Math.Max(0,origin);
        double tick=basis+Math.Floor(Math.Max(0,host.LeftTime-basis)/step)*step;
        long nextStamp=host.NextTimestamp((long)tick);
        // Skip compressed ranges without walking all their hidden ticks.
        for(int i=0;i<w+4 && tick<long.MaxValue;i++){
            long time=(long)tick;
            if(time>=nextStamp)nextStamp=host.NextTimestamp(time);
            long relativeTo=host.TimestampOrigin(host.SegmentAt(time),time);
            double px=Offset+host.Project(time,relativeTo==time);
            if(px>=w)break;
            TimelineHost.SpanMap cutHit;
            if(FindCut(cuts,px,out cutHit)){
                basis=Math.Max(0,relativeTo);
                double afterCut=basis+Math.Ceiling((cutHit.Z-basis)/step)*step;
                tick=Math.Min(nextStamp,afterCut>tick?afterCut:tick+step);
                continue;
            }
            for(int k=1;k<subdivisions && tick+k*minor<nextStamp;k++){
                double mark=Offset+host.Project((long)(tick+k*minor),false);
                if(mark-px<4 || FindCut(cuts,mark,out cutHit))continue;
                if(!TickCovered(mark,hasCover,coverStart,coverEnd)){
                    dc.PushOpacity(.38);dc.DrawLine(grid,new Point(mark,16),new Point(mark,TimelineHost.TickHeight));dc.Pop();
                }
            }
            string label=RulerLabel(time);
            // 等待起点可以不对齐当前刻度，右端强制从 +0 重新排布。
            tick=Math.Min(nextStamp,tick+step);
            if(px<Label-.01)continue;
            dc.PushOpacity(.075);dc.DrawLine(grid,new Point(px,TimelineHost.TickHeight),new Point(px,h));dc.Pop();
            if(!TickCovered(px,hasCover,coverStart,coverEnd)){
                dc.PushOpacity(.55);dc.DrawLine(grid,new Point(px,15),new Point(px,TimelineHost.TickHeight));dc.Pop();
            }
            double width=font*label.Length*.64+5;
            double left=Math.Max(Label,Math.Min(px+3,w-width));
            if(nextStamp<long.MaxValue && left+width>Offset+host.Project(nextStamp,true)-3)continue;
            if(left>=lastLabelEnd+3 && !HitsCut(left,width)
                && !LabelCovered(left,width,hasCover,coverStart,coverEnd)){
                Text(dc,label,left,10,width,ink);
                lastLabelEnd=left+width-4;
            }
        }
        if(DraggedOverGap!=null){
            foreach(var span in cuts){
                if(span.Gap!=DraggedOverGap || !span.Proportional || span.Gap==host.Selected)continue;
                DrawGapScale(dc,span.Full,span.X+Offset,span.R+Offset,span.Origin);
            }
        }
        foreach(var cut in cutHits){
            var area=cut.Area;
            if(!cut.Expanded){
                dc.PushOpacity(.09);
                dc.DrawRectangle(ink,null,area);
                dc.Pop();
            }
            if(area.Width<12)continue;
            var mark=new FormattedText(cut.Expanded?"><":"//",CultureInfo.CurrentUICulture,
                FlowDirection.LeftToRight,face,Math.Min(font,12),cut.Gap?Brushes.DarkGray:accent,dpi);
            if(mark.Width<=area.Width)
                dc.DrawText(mark,new Point(area.Left+(area.Width-mark.Width)/2,(area.Height-mark.Height)/2));
        }
        dc.Pop();
    }
    static string RandVarFace(TimelineItem b,long low,long high,bool editLow,bool editHigh){
        string raw=b.Label??"";
        int tilde=raw.IndexOf('~');
        if(tilde<0)return low+"–"+high;
        string prefix=raw.Substring(0,tilde),suffix=raw.Substring(tilde+1);
        int split=suffix.IndexOf(" · ");
        string tail=split>=0?suffix.Substring(split):"";
        string hiPart=split>=0?suffix.Substring(0,split):suffix;
        int start=prefix.StartsWith("ƒ ")?2:0;
        string head=prefix.Substring(0,start);
        string loPart=prefix.Substring(start);
        if(editLow)loPart=low.ToString(CultureInfo.InvariantCulture);
        if(editHigh)hiPart=high.ToString(CultureInfo.InvariantCulture);
        return head+loPart+"–"+hiPart+tail;
    }
    string GapDragText(Gesture g,TimelineItem b){
        if(b.Mark=="random"){
            long low=g.Op=="lower"?g.Z:b.Low;
            long high=g.Op=="upper"?g.Z:b.High;
            return low+"–"+high;
        }
        if(b.Mark=="randvar"){
            long low=g.Op=="lower"?g.Z:b.Low;
            long high=g.Op=="upper"?g.Z:b.High;
            return RandVarFace(b,low,high,g.Op=="lower",g.Op=="upper");
        }
        return (g.Z-g.A)+" ms";
    }
    struct RulerGapHit {
        internal TimelineItem Block;
        internal double Start,End,ProjectedEnd;
    }
    readonly List<RulerGapHit> rulerGapHits=new List<RulerGapHit>();
    struct CutHit {
        internal Rect Area;
        internal long Origin,Full;
        internal bool Expanded,Gap;
    }
    readonly List<CutHit> cutHits=new List<CutHit>();
    static string GapFace(TimelineItem gap){
        if(gap.Mark=="random")return gap.Low+"–"+gap.High;
        if(gap.Mark=="randvar")return RandVarFace(gap,gap.Low,gap.High,false,false);
        if(gap.Mark=="variable"){
            string raw=gap.Label??"";
            int split=raw.IndexOf(" · ");
            return split>=0?raw.Substring(0,split):raw;
        }
        return (gap.End-gap.Start)+" ms";
    }
    bool CutAt(Point p,out CutHit hit){
        hit=default(CutHit);
        if(p.X<Label || p.Y<0 || p.Y>=TimelineHost.TickHeight)return false;
        foreach(var cut in cutHits){
            if(cut.Area.Contains(p)){hit=cut;return true;}
        }
        return false;
    }
    bool SelectedGapHandleAt(Point p,out TimelineItem gap){
        gap=null;
        if(p.X<Label || p.Y<0 || p.Y>=TimelineHost.TickHeight || host.InAtomSpace(p.X-Offset))return false;
        var selected=host.Selected;
        if(selected!=null && selected.Kind=="gap" && host.CanAdjustRulerGap(selected) && Handle(selected,p.X-Offset)!=""){
            gap=selected;
            return true;
        }
        return false;
    }
    TimelineItem RulerGapAt(Point p){
        if(p.X<Label || p.Y<0 || p.Y>=TimelineHost.TickHeight || host.InAtomSpace(p.X-Offset))return null;
        TimelineItem selected;
        if(SelectedGapHandleAt(p,out selected))return selected;
        // A zero wait has no time width. Hit it separately from the surrounding commands.
        foreach(var hit in rulerGapHits)
            if(hit.Block.Start==hit.Block.End && Math.Abs(p.X-hit.Start)<=3)return hit.Block;
        TimelineItem randomTail=null;
        foreach(var gap in rulerGapHits){
            if(p.X<gap.Start)break;
            if(p.X<=gap.End)return gap.Block;
            if(p.X<=gap.ProjectedEnd)randomTail=gap.Block;
        }
        return randomTail;
    }
    void DrawGapScale(DrawingContext dc,long duration,double start,double end,long startMs){
        // 选中和拖动时均沿用所在时间段的刻度。
        long stamp=host.TimestampOrigin(host.SegmentAt(startMs),startMs);
        long first=startMs-Math.Max(0,stamp);
        string prefix=stamp>=0?"+":"";
        string last=prefix+(first+duration).ToString(CultureInfo.InvariantCulture);
        double width=end-start;
        double size=Math.Min(font,12);
        var total=new FormattedText(last+" ms",CultureInfo.CurrentUICulture,FlowDirection.LeftToRight,face,size,ink,dpi);
        double space=total.Width+13+size*last.Length*.3;
        if(width<space*1.5){
            total.SetFontSize(Math.Max(8,size*Math.Min(1,(width-12)/total.Width)));
            total.MaxTextWidth=Math.Max(1,width-12);
            total.MaxLineCount=1;
            total.Trimming=TextTrimming.CharacterEllipsis;
            dc.DrawText(total,new Point(start+3,(TimelineHost.TickHeight-total.Height)/2));
            return;
        }
        int parts=width>=space*4?4:width>=space*2?2:1;
        var pen=new Pen(ink,1);
        for(int i=0;i<=parts;i++){
            double x=start+width*i/parts;
            if(i>0 && i<parts)dc.DrawLine(pen,new Point(x,17),new Point(x,21));
            var ft=i==parts?total:new FormattedText(prefix+Math.Round(host.Inverse(x-Offset)-Math.Max(0,stamp)).ToString(CultureInfo.InvariantCulture),
                CultureInfo.CurrentUICulture,FlowDirection.LeftToRight,face,size,ink,dpi);
            double left=i==0?start+5:i==parts?Math.Max(start+3,end-ft.Width-9):x-ft.Width/2;
            if(left>=Label && left+ft.Width<=end-7)dc.DrawText(ft,new Point(left,(TimelineHost.TickHeight-ft.Height)/2));
        }
    }
    void DrawRulerGaps(DrawingContext dc,double width,bool selectedOnly){
        if(!selectedOnly)rulerGapHits.Clear();
        if(width<=Label)return;
        const double top=1,height=TimelineHost.TickHeight-2;
        var pen=new Pen(ink,1);
        dc.PushClip(new RectangleGeometry(new Rect(Label,0,width-Label,TimelineHost.TickHeight)));
        if(!selectedOnly && host.Gaps.Count>0){
            int first=host.FirstRulerGap(host.Left-4);
            for(int i=first;i<host.Gaps.Count;i++){
                var gap=host.Gaps[i];
                double start=gap.X+Offset;
                if(start>=width)break;
                double end=gap.Right+Offset;
                double projectedEnd=Math.Max(end,host.GapRight(gap)+Offset);
                if(projectedEnd<Label)continue;
                rulerGapHits.Add(new RulerGapHit{Block=gap,Start=start,End=end,ProjectedEnd=projectedEnd});
            }
        }
        foreach(var hit in rulerGapHits){
            var gap=hit.Block;
            bool selected=host.Chosen(gap);
            if(selected!=selectedOnly)continue;
            double start=hit.Start,projectedEnd=hit.ProjectedEnd;
            double left=Math.Max(Label,start),right=Math.Min(width,projectedEnd);
            var rect=new Rect(left,top,right-left,height);
            if(rect.Width<=0)continue;
            bool isRand=gap.Mark=="random" || gap.Mark=="randvar";
            bool variable=gap.Mark=="variable" || gap.Mark=="randvar";
            dc.PushOpacity(selected?.26:variable?.16:isRand?.10:.06);
            dc.DrawRoundedRectangle(selected?accent:variable?Brushes.DarkGoldenrod:isRand?accent:ink,null,rect,2,2);
            dc.Pop();
            if(isRand)DrawRange(dc,gap,rect);
            if(host.IsCut(gap))dc.DrawRoundedRectangle(null,new Pen(accent,1.5){DashStyle=DashStyles.Dash},rect,2,2);
            if(selected){
                dc.DrawRoundedRectangle(null,new Pen(accent,1.2),rect,2,2);
                bool dragging=drag!=null && drag.Moved && drag.Block==gap;
                bool canLow=isRand && !gap.LowVar;
                bool canHigh=isRand && !gap.HighVar;
                double loX=canLow?Math.Max(rect.Left+1,host.At(gap.Start+gap.Low,gap.Segment)+Offset-2):0;
                double hiX=canHigh?Math.Min(rect.Right-5,host.GapRight(gap)+Offset-2):0;
                bool showHandles=!dragging && projectedEnd-start>TimelineHost.MinBlockWidth+.00001 && host.CanAdjustRulerGap(gap) && (rect.Width>=10 || !isRand);
                if(!dragging && !isRand && !variable && gap.End-gap.Start>TimelineHost.CompressionLimitMs && host.Compressed(gap))
                    DrawGapScale(dc,gap.End-gap.Start,start,projectedEnd,gap.Start);
                else if(!dragging && rect.Width>=18){
                    string text=GapFace(gap);
                    double textLeft=rect.Left+6;
                    if(showHandles && canLow && loX<textLeft+2)textLeft=Math.Max(textLeft,loX+6);
                    double textRight=rect.Right-(showHandles && (canHigh || !isRand)?7:4);
                    if(textRight-textLeft>=10)Text(dc,text,textLeft,rect.Top+rect.Height/2,textRight-textLeft,ink);
                }
                if(showHandles){
                    if(isRand){
                        if(canLow)
                            dc.DrawRectangle(Brushes.White,new Pen(accent,1),new Rect(loX,rect.Top+2,4,rect.Height-4));
                        if(canHigh)
                            dc.DrawRectangle(Brushes.White,new Pen(accent,1),new Rect(hiX,rect.Top+2,4,rect.Height-4));
                    }else{
                        dc.DrawRectangle(Brushes.White,new Pen(accent,1),new Rect(Math.Max(rect.Left-2,rect.Right-5),rect.Top+2,4,rect.Height-4));
                    }
                }
            }else if(gap.Start==gap.End){
                dc.DrawLine(new Pen(accent,2),new Point(start,4),new Point(start,TimelineHost.TickHeight-3));
            }else if(start>=Label){
                dc.PushOpacity(.22);
                dc.DrawLine(pen,new Point(start,0),new Point(start,TimelineHost.TickHeight));
                dc.Pop();
            }
        }
        if(selectedOnly){
            var lead=host.Selected;
            if(host.NeedsLead(lead) && (drag==null || drag.Op!="lead" || !drag.Moved)){
                double x=host.At(lead.Start,lead.Segment)+Offset;
                if(x>=Label && x<width)
                    dc.DrawRectangle(Brushes.White,new Pen(accent,1),new Rect(x-2,3,4,TimelineHost.TickHeight-6));
            }
        }
        dc.Pop();
    }
    bool LeadAt(Point p){
        var key=host.Selected;
        if(!host.NeedsLead(key) || p.X<Label || p.Y<0 || p.Y>=TimelineHost.TickHeight)return false;
        return Math.Abs(p.X-(host.At(key.Start,key.Segment)+Offset))<=8;
    }
    void BeginLead(Point p){
        var key=host.Selected;
        int seg;
        Focus();last=p;
        drag=new Gesture{Block=key,Op="lead",Origin=host.Time(p.X-Offset,out seg),Down=p.X,DownY=p.Y,DownScroll=host.Left,
            Start=key.Start,End=key.Start,A=key.Start,Z=key.Start};
        if(CaptureMouse()){Cursor=Cursors.SizeWE;timer.Start();}
        else drag=null;
    }
    // 窄块按可用宽度缩小图标，不延长指令的命中范围。缺图时保留原有文字。
    void CommandFace(DrawingContext dc,Rect rect,string icon,string fallback){
        double size=Math.Min(16,Math.Min(rect.Height-2,rect.Width-2));
        if(size<6)return;
        var image=host.CommandIcon(icon);
        if(image==null || (fallback.Length==1 && rect.Width<42)){
            Text(dc,fallback,rect.Left+3,rect.Top+rect.Height/2,rect.Width-6,Brushes.White);
            return;
        }
        double left=rect.Left+Math.Min(4,(rect.Width-size)/2);
        dc.DrawImage(image,new Rect(left,rect.Top+(rect.Height-size)/2,size,size));
        Text(dc,fallback,left+size+4,rect.Top+rect.Height/2,rect.Right-left-size-7,Brushes.White);
    }
    static StreamGeometry DiamondGeometry(double cx,double cy,double half,double ry){
        var diamond=new StreamGeometry();
        using(var g=diamond.Open()){
            g.BeginFigure(new Point(cx,cy-ry),true,true);
            g.LineTo(new Point(cx+half,cy),true,false);
            g.LineTo(new Point(cx,cy+ry),true,false);
            g.LineTo(new Point(cx-half,cy),true,false);
        }
        diamond.Freeze();
        return diamond;
    }
    void DrawDiamondIcon(DrawingContext dc,double cx,double cy,TimelineItem b){
        // 有时长的短按键优先显示键名，零时长的原子仍显示操作图标。
        if(b.BranchEdge || b.TimedKey){
            string key=b.Key;
            if(b.BranchEdge && key.Length<=2)key+=b.Mark=="up"?"↑":"↓";
            if(key.Length>0 && key.Length<=4){
                var label=KeyText(key,Math.Min(font,key.Length==1?14:11));
                if(label.Width>18)label=KeyText(key,Math.Max(9,11*18/label.Width));
                if(label.Width<=19){
                    dc.DrawText(label,new Point(cx-label.Width/2,cy-label.Height/2));
                    return;
                }
            }
        }
        var image=host.CommandIcon(b.IconKey);
        if(image!=null){
            const double size=16;
            dc.DrawImage(image,new Rect(cx-size/2,cy-size/2,size,size));
            return;
        }
        string text=host.Face(b);
        if(!string.IsNullOrEmpty(text))Text(dc,text.Substring(0,1),cx-5,cy,10,Brushes.White);
    }
    static readonly Pen BlockSeamPen=FreezePen(Color.FromArgb(48,0,0,0),1);
    static Pen FreezePen(Color c,double thickness){
        var b=new SolidColorBrush(c);b.Freeze();
        var p=new Pen(b,thickness);p.Freeze();
        return p;
    }
    double BlockWidth(TimelineItem b){
        double width=Math.Max(TimelineHost.MinBlockWidth,b.Right-b.X);
        if(b.Mark=="axis" && b.OpenEnd)width+=28;
        if(b.Kind=="point" || b.Kind=="motion" || b.Mark=="axis" || b.Kind=="wheel")width=Math.Max(10,width);
        if(b.DrawAsAtom)width=TimelineHost.MinBlockWidth;
        if(b.Dynamic && b.Start==b.End)width=Math.Max(88,width);
        if(b.Paths.Count>0 && b.Start==b.End)width=Math.Max(58,width);
        return width;
    }
    void DrawRow(DrawingContext dc,List<TimelineItem> list,double y,double height,string name){
        Text(dc,name,7,y+height/2,Label-10,ink);
        dc.PushOpacity(.065);dc.DrawLine(new Pen(ink,1),new Point(0,y+height),new Point(ActualWidth,y+height));dc.Pop();
        dc.PushClip(new RectangleGeometry(new Rect(Label,y,ActualWidth-Label,height)));
        const double MinSeam=3.0;
        foreach(int pass in new[]{0,1}){
            if(pass==1&&host.Selected==null)break;
            for(int i=First(list,host.Left-8);i<list.Count;i++){
                var b=list[i];
                double x=b.X+Offset;
                if(x>ActualWidth)break;
                bool selected=host.Chosen(b);
                if(selected!=(pass==1))continue;
                double width=BlockWidth(b);
                double insetL=0,insetR=0;
                if(!b.DrawAsAtom && !b.Compact){
                    if(i>0){
                        var prev=list[i-1];
                        double gapL=x-(prev.X+Offset+BlockWidth(prev));
                        if(gapL<MinSeam)insetL=(MinSeam-Math.Max(0,gapL))*0.5;
                    }
                    if(i+1<list.Count){
                        var next=list[i+1];
                        double gapR=(next.X+Offset)-(x+width);
                        if(gapR<MinSeam)insetR=(MinSeam-Math.Max(0,gapR))*0.5;
                    }
                    double maxInset=Math.Max(0,width-TimelineHost.MinBlockWidth);
                    if(insetL+insetR>maxInset && insetL+insetR>0){
                        double ratio=maxInset/(insetL+insetR);
                        insetL*=ratio;insetR*=ratio;
                    }
                }
                double blockHeight=height;
                double hitL=b.Compact?x:(insetL>0?x:x-2);
                double hitR=b.Compact?x+width:(insetR>0?x+width:x+width+2);
                hits.Add(new HitRegion(new Rect(hitL,y,Math.Max(hitR-hitL,TimelineHost.MinBlockWidth),blockHeight),b));
                // 拖动只在叠加层绘制候选位置，原位置以半透明留作参照。
                bool moving=MovingBlock && (b==drag.Block || (drag.Op=="move" && host.Chosen(drag.Block) && selected));
                double left=Math.Max(Label-5,x+insetL),right=Math.Min(ActualWidth+5,x+width-insetR);
                if(right<=left)continue;
                Rect rect=new Rect(left,y+2,right-left,blockHeight-4);
                if(moving)dc.PushOpacity(.32);
                bool cut=host.IsCut(b);
                bool dashed=cut || (!selected && (b.Mark=="open"||b.Mark=="uncertain"||b.Dynamic));
                var border=dashed?new Pen(ColorFor(b),1){DashStyle=DashStyles.Dash}:selected?new Pen(accent,2):BlockSeamPen;
                if(dashed && border.CanFreeze)border.Freeze();
                dc.PushOpacity(cut || (b.Flags&16)!=0 || b.Kind=="disabled"?.38:b.Dynamic?.85:1);
                if(b.DrawAsAtom){
                    double half=width/2,ry=Math.Min(half,(blockHeight-2)/2),cy=y+blockHeight/2,cx=x+half;
                    var diamond=DiamondGeometry(cx,cy,half,ry);
                    dc.DrawGeometry(ColorFor(b),selected || cut?border:BlockSeamPen,diamond);dc.Pop();
                    if(selected){
                        dc.DrawGeometry(null,new Pen(Brushes.White,1),diamond);
                        dc.DrawGeometry(null,new Pen(accent,2),DiamondGeometry(cx,cy,half+1,ry+1));
                    }
                    DrawDiamondIcon(dc,cx,cy,b);
                    if(moving)dc.Pop();
                    continue;
                }
                dc.DrawRoundedRectangle(ColorFor(b),null,rect,3,3);dc.Pop();
                if(selected || dashed)dc.DrawRoundedRectangle(null,border,rect,3,3);
                else if(rect.Width>2 && rect.Height>2)
                    dc.DrawRoundedRectangle(null,BlockSeamPen,new Rect(rect.Left+0.5,rect.Top+0.5,rect.Width-1,rect.Height-1),2.5,2.5);
                if(!host.Grouped(b) && !b.Compact && b.Retry>=0)
                    dc.DrawRectangle(Brushes.White,null,new Rect(rect.Right-4,rect.Top+3,2,rect.Height-6));
                DrawSegments(dc,b,rect,selected);
                if(b.Mark=="axis")DrawAxis(dc,b,rect);
                double faceLeft=Math.Max(Label,left);
                if(host.CanExpand(b) && x+19>Label){
                    Text(dc,host.Expanded(b)?"▼":"▶",x+3,y+height/2,16,Brushes.White);
                    faceLeft=x+19;
                }
                if(b.IsWait)DrawWaitFace(dc,b,rect,selected);
                else if(b.TimedKey)DrawKeyFace(dc,b,rect,faceLeft);
                else if(right>faceLeft)CommandFace(dc,new Rect(faceLeft,rect.Top,right-faceLeft,rect.Height),b.IconKey,host.Face(b));
                if(selected){
                    dc.DrawRoundedRectangle(null,new Pen(Brushes.White,1),rect,3,3);
                    dc.DrawRoundedRectangle(null,new Pen(accent,2),new Rect(rect.Left-1,rect.Top-1,rect.Width+2,rect.Height+2),4,4);
                }
                if(b.Mark=="open" && x+width<=ActualWidth && width>16){
                    var arrow=new Pen(Brushes.White,1.5){DashStyle=DashStyles.Dash};
                    double center=y+height/2;
                    dc.DrawLine(arrow,new Point(Math.Max(right-32,left+5),center),new Point(right-4,center));
                    Text(dc,"›",right-9,center,10,Brushes.White);
                }
                if(selected && !b.IsBarrier && !host.Grouped(b) && !b.Compact && right-left>=12)
                    DrawRightHandle(dc,accent,right,y+height/2,b.TimedKey);
                if(moving)dc.Pop();
            }
        }
        dc.Pop();
    }
    // 窄等待只保留沙漏。上下限靠得很近时，拖动手柄向内错开，斜纹仍以实际下限为界。
    static readonly Geometry hourglass=HourglassGeometry();
    static Geometry HourglassGeometry(){
        var shape=Geometry.Parse("M0,0 H12 V1.5 H11 V3 Q11,5 7,7 Q11,9 11,11 V12.5 H12 V14 H0 V12.5 H1 V11 Q1,9 5,7 Q1,5 1,3 V1.5 H0 Z "+
            "M2.5,1.5 H9.5 V3 Q9.5,4.5 6,6 Q2.5,4.5 2.5,3 Z M2.5,12.5 V11 Q2.5,9.5 6,8 Q9.5,9.5 9.5,11 V12.5 Z "+
            "M4,3 H8 L6,4.5 Z M3,12.5 L6,10 L9,12.5 Z");
        shape.Freeze();
        return shape;
    }
    void DrawWaitFace(DrawingContext dc,TimelineItem b,Rect rect,bool selected){
        if(b.Mark=="randomWait")DrawRange(dc,b,rect);
        double cy=rect.Top+rect.Height/2,left=Math.Max(Label,rect.Left),right=rect.Right;
        if(selected && host.CanAdjustWait(b)){
            double edge=b.Right+Offset;
            if(edge<=ActualWidth && edge-left>=9){
                DrawRightHandle(dc,accent,edge,cy,false);
                right=edge-10;
            }
            if(b.Mark=="randomWait"){
                double limit=host.WaitLowX(b)+Offset;
                if(limit>=left && limit<=right){
                    dc.DrawRectangle(Brushes.White,new Pen(accent,1),new Rect(limit-2,rect.Top+3,4,rect.Height-6));
                    if(limit-left<right-limit)left=limit+3;
                    else right=limit-3;
                }
            }
        }
        if(right-left<12)return;
        double x=left+Math.Min(6,(right-left-12)/2);
        dc.PushTransform(new TranslateTransform(x,cy-7));
        dc.DrawGeometry(Brushes.White,null,hourglass);
        dc.Pop();
        if(right-x>=32)Text(dc,host.Face(b),x+17,cy,right-x-20,Brushes.White);
    }
    void DrawRightHandle(DrawingContext dc,Brush color,double right,double cy,bool timedKey){
        double radius=timedKey?2.5:3;
        dc.DrawEllipse(Brushes.White,new Pen(color,1.5),new Point(right-(timedKey?2.5:5),cy),radius,radius);
    }
    FormattedText KeyText(string value,double size){
        return new FormattedText(value,CultureInfo.CurrentUICulture,FlowDirection.LeftToRight,face,size,Brushes.White,dpi);
    }
    void DrawKeyFace(DrawingContext dc,TimelineItem b,Rect rect,double left,long? start=null,long? end=null){
        // 固定预留右手柄区域，选中和拖动时不改变文字位置。键名优先于时长和图标。
        const double padding=6;
        double x=left+padding,right=rect.Right-padding,cy=rect.Top+rect.Height/2;
        if(right-x<4)return;
        string name=b.Label;
        var label=KeyText(name,font);
        if(rect.Right<=ActualWidth && right-x>=label.Width+4+24){
            var duration=KeyText(host.KeyDuration(start??b.Start,end??b.End,b.Segment),Math.Min(font,13));
            if(label.Width+4+duration.Width<=right-x){
                dc.DrawText(duration,new Point(right-duration.Width,cy-duration.Height/2));
                right-=duration.Width+4;
            }
        }
        double size=Math.Min(16,Math.Floor(right-x-label.Width-2));
        if(size>=12){
            var icon=host.CommandIcon(b.IconKey);
            if(icon!=null){
                dc.DrawImage(icon,new Rect(x,cy-size/2,size,size));
                x+=size+2;
            }
        }
        if(label.Width>right-x && name.Length<=4)
            label=KeyText(name,Math.Max(9,font*(right-x)/label.Width));
        if(label.Width>right-x){
            label.MaxTextWidth=Math.Min(10000,right-x);
            label.MaxLineCount=1;
            label.Trimming=TextTrimming.CharacterEllipsis;
        }
        dc.DrawText(label,new Point(x,cy-label.Height/2));
    }
    void CursorLayer(){
        double x=host.At(cursor,segment)+Offset,a=host.At(anchor,origin)+Offset;
        using(var dc=overlay.RenderOpen()){
            if(ActualWidth>Label&&accent!=null){
                if(DrawCandidate(dc)){DrawResizeGuide(dc);return;}
                dc.PushClip(new RectangleGeometry(new Rect(Label,0,ActualWidth-Label,ActualHeight)));
                dc.PushOpacity(.16);dc.DrawRectangle(accent,null,new Rect(Math.Min(a,x),0,Math.Abs(a-x),ActualHeight));dc.Pop();
                dc.DrawLine(new Pen(accent,1.5),new Point(x,0),new Point(x,ActualHeight));
                if(WheelPending && wheelItem!=null && wheelItem==host.Selected && wheelItem.TimedKey)
                    DrawDuration(dc,wheelItem,host.WheelEnd(wheelItem,wheelGroups.First.Value.Delta/120));
                StrokeLayer(dc);DrawGesture(dc);DrawDrop(dc);dc.Pop();PaintParents(dc);
                DrawResizeGuide(dc);
            }
        }
    }
    internal void Seek(long t){
        cursor=anchor=t;segment=origin=host.SegmentAt(t);
        CursorLayer();
    }
    void MoveCursor(Point p){
        cursor=host.Time(p.X-Offset,out segment);
        if(!range){anchor=cursor;origin=segment;}
        CursorLayer();
    }
    IEnumerable<TimelineItem> AtPoint(Point p){
        return hits.Where(h=>h.Contains(p,host.Header))
            .Select(h=>h.Item2).OrderByDescending(b=>b==host.Selected).ThenBy(b=>b.Kind=="gap").ThenBy(b=>b.Order);
    }
    void ClearHover(){
        if(hoverBlock!=null){using(hoverLayer.RenderOpen()){}}
        hoverBlock=null;hoverAction=null;ToolTip=null;
        host.SetHoverWarning("");
        if(!IsMouseCaptured)Cursor=null;
    }
    protected override void OnMouseLeave(MouseEventArgs e){
        base.OnMouseLeave(e);
        if(!IsMouseCaptured)ClearHover();
    }
    // 只在切换命中对象或操作时更新提示和高亮。动画不驱动命中、滚动或拖动坐标。
    void UpdateHover(Point p){
        HitRegion hit=default(HitRegion);
        if(p.X>=Label && p.Y>=TimelineHost.TickHeight){
            foreach(var h in hits){
                if(!h.Contains(p,host.Header))continue;
                if(hit.Item2==null || h.Item2==host.Selected || (hit.Item2.Kind=="gap" && h.Item2.Kind!="gap") || ((h.Item2.Kind=="gap")== (hit.Item2.Kind=="gap") && h.Item2.Order<hit.Item2.Order))hit=h;
                if(hit.Item2==host.Selected)break;
            }
        }
        var b=hit.Item2;
        if(b==null){
            TimelineItem activeGap;
            if(SelectedGapHandleAt(p,out activeGap)){
                string gapOp=Handle(activeGap,p.X-Offset);
                if(hoverBlock!=activeGap || hoverAction!=gapOp){
                    if(hoverBlock!=null)ClearHover();
                    hoverBlock=activeGap;hoverAction=gapOp;
                    ToolTip=host.HoverText(activeGap);
                }
                Cursor=Cursors.SizeWE;
                return;
            }
            if(LeadAt(p)){
                if(hoverBlock!=null)ClearHover();
                Cursor=Cursors.SizeWE;
                ToolTip="0 ms";
                return;
            }
            // 分支预览整行可进入，经过其他轨道的压缩间隔时仍提示当前路径。
            var row=RowAt(p);
            if(row!=null && row.Path!=null && !host.Waiting){
                if(hoverBlock!=null)ClearHover();
                Cursor=host.InlineOpen(row.Path.Owner)?Cursors.Arrow:Cursors.Hand;
                ToolTip=row.Path.Caption;
                return;
            }
            CutHit cut;
            TimelineHost.SpanMap fold;
            if(p.X>=Label && host.FoldAt(p.X-Offset,out fold)){
                if(hoverBlock!=null)ClearHover();
                Cursor=Cursors.Arrow;
                ToolTip=host.T(4)+"  "+Math.Round(fold.Z-fold.A)+" ms\n"+host.T(5)+"  "+
                    Math.Round(fold.A)+"–"+Math.Round(fold.Z)+" ms";
                return;
            }
            if(CutAt(p,out cut)){
                if(hoverBlock!=null)ClearHover();
                Cursor=Cursors.Hand;
                ToolTip=(cut.Expanded?">< ":"// ")+cut.Full+" ms";
                return;
            }
            var gap=RulerGapAt(p)??BranchGapAt(p);
            if(gap!=null){
                string gapOp=!host.IsBranch && host.CanAdjustRulerGap(gap)?Handle(gap,p.X-Offset):"";
                if(hoverBlock!=gap || hoverAction!=gapOp){
                    if(hoverBlock!=null)ClearHover();
                    hoverBlock=gap;hoverAction=gapOp;
                    ToolTip=host.HoverText(gap);
                }
                Cursor=gapOp!=""?Cursors.SizeWE:host.CanOpenRulerGap(gap)?Cursors.Hand:Cursors.Arrow;
                return;
            }
            if(hoverBlock!=null)ClearHover();
            ToolTip=row!=null && p.X<Label?(row.Locked?host.T(44)+" · ":"")+row.Key+" "+row.Target:
                p.Y<TimelineHost.TickHeight && !host.Partial?"Ctrl + "+host.S(49)+"  ·  "+host.S(34):null;
            Cursor=Cursors.Arrow;
            return;
        }
        bool expand=host.CanExpand(b) && p.X-Offset-b.X<19 && !host.Waiting;
        string op=expand?"expand":Handle(b,p.X-Offset);
        if(b==hoverBlock && op==hoverAction)return;
        hoverBlock=b;hoverAction=op;
        Cursor=expand?Cursors.Hand:op==""||op=="atomMove"?Cursors.Arrow:op=="row"?Cursors.SizeNS:op=="move"?Cursors.SizeAll:Cursors.SizeWE;
        int warning=KeyWarning(b);
        string reason=warning<0?"":"\u26A0  "+host.Word(warning);
        host.SetHoverWarning(reason,warning<0?null:ColorFor(b));
        ToolTip=host.HoverText(b);
        using(var dc=hoverLayer.RenderOpen()){
            if(op=="")return;
            var area=hit.Item1;
            double left=Math.Max(Label,area.Left+2),right=Math.Min(ActualWidth,area.Right-2);
            if(right<=left)return;
            var glow=new SolidColorBrush(Colors.White){Opacity=.9};
            if(SystemParameters.ClientAreaAnimation && !SystemParameters.HighContrast)
                glow.BeginAnimation(Brush.OpacityProperty,new DoubleAnimation(.2,.9,TimeSpan.FromMilliseconds(95)){FillBehavior=FillBehavior.Stop});
            dc.PushClip(new RectangleGeometry(new Rect(Label,b.Track<0?0:host.Header,ActualWidth-Label,ActualHeight)));
            if(b.DrawAsAtom){
                double half=TimelineHost.MinBlockWidth/2,ry=Math.Min(half,(area.Height-2)/2);
                dc.DrawGeometry(null,new Pen(glow,1.5),DiamondGeometry(area.Left+half,area.Top+area.Height/2,half,ry));
            }else if(op=="move" || op=="row" || expand){
                dc.DrawRoundedRectangle(null,new Pen(glow,1.5),new Rect(left,area.Top+3,right-left,area.Height-6),3,3);
                if(op=="move" && b.Editable && !b.Compact && right-left>=26){
                    var grip=new Pen(glow,1.5);
                    double center=area.Top+area.Height/2;
                    if(area.Right-2<=ActualWidth)dc.DrawLine(grip,new Point(right-3,center-4),new Point(right-3,center+4));
                }
            }else{
                double x=op=="waitLow"?host.WaitLowX(b)+Offset:op=="left"||op=="downEdge"?left+2:right-2;
                x=Math.Max(left,Math.Min(right,x));
                dc.DrawLine(new Pen(glow,2.5),new Point(x,area.Top+5),new Point(x,area.Bottom-5));
            }
            dc.Pop();
        }
    }
    protected override void OnMouseDown(MouseButtonEventArgs e){
        // 只读临时轨道保留悬停、滚动和缩放。点击后由预览接收焦点，避免快捷键误改主宏。
        if(host.IsBranch && host.ReadOnly){Focus();e.Handled=true;return;}
        // 分支预览单击即进入。双击的后续按下仍属于上一层，不能在新层添加按键。
        if(navigatedOnPress && e.ChangedButton==MouseButton.Left && e.ClickCount>1){
            e.Handled=true;return;
        }
        navigatedOnPress=false;
        if(WheelPending)CommitWheelDuration();
        ClearHover();
        var p=e.GetPosition(this);
        if(!host.Waiting && !host.Partial && !IsMouseCaptured && e.ChangedButton==MouseButton.Left){
            TimelineItem activeGap;
            if(SelectedGapHandleAt(p,out activeGap)){
                Focus();last=p;
                host.Pick(activeGap,1);
                if(host.CanDragRulerGap(activeGap))BeginBlock(activeGap,p,1);
                e.Handled=true;return;
            }
            if(LeadAt(p)){
                BeginLead(p);e.Handled=true;return;
            }
        }
        CutHit cut;
        if(!host.Waiting && !IsMouseCaptured && e.ChangedButton==MouseButton.Left && CutAt(p,out cut)
            && !cut.Gap && host.ToggleCut(cut.Origin)){
            e.Handled=true;Focus();return;
        }
        if(host.Partial){
            e.Handled=true;
            if(e.ChangedButton==MouseButton.Right || e.ClickCount>1)host.LoadingHint();
            if(!host.Waiting && !IsMouseCaptured && e.ChangedButton==MouseButton.Left &&
               (Keyboard.Modifiers==ModifierKeys.None || Keyboard.Modifiers==ModifierKeys.Shift)){
                var gap=RulerGapAt(p);
                if(gap!=null){Focus();host.Pick(gap,1);host.LoadingHint();return;}
                if(e.ClickCount==1){
                    var first=AtPoint(p).FirstOrDefault();
                    if(first!=null){Focus();last=p;BeginBlock(first,p,1);if(!first.Editable)host.LoadingHint();}
                }
            }
            return;
        }
        if(!host.Waiting && !IsMouseCaptured && (e.ChangedButton==MouseButton.Right ||
            e.ChangedButton==MouseButton.Left)){
            var gap=RulerGapAt(p)??BranchGapAt(p);
            if(gap!=null){
                Focus();
                last=p;
                if(e.ChangedButton==MouseButton.Left && gap.Start==gap.End && gap!=host.Selected){
                    var same=rulerGapHits.Where(x=>x.Block.Start==x.Block.End && Math.Abs(x.Start-p.X)<=3).ToList();
                    if(same.Count>1){
                        var menu=host.ThemedMenu();
                        foreach(var hit in same){
                            var choice=hit.Block;
                            host.Entry(menu,"#"+choice.Order+"  "+GapFace(choice),()=>host.Pick(choice,1));
                        }
                        menu.IsOpen=true;e.Handled=true;return;
                    }
                }
                if(e.ChangedButton==MouseButton.Right)host.Actions(gap,null,InsideTimeSelection(p.X));
                else {
                    if(e.ClickCount>1)host.EditRulerGap(gap);
                    else {
                        bool ready=!host.IsBranch && host.CanAdjustRulerGap(gap);
                        host.Pick(gap,1);
                        if(ready && host.CanDragRulerGap(gap) && Handle(gap,p.X-Offset)!="")BeginBlock(gap,p,1);
                    }
                }
                e.Handled=true;
                return;
            }
        }
        if(host.Waiting || IsMouseCaptured || PathDown(p,e.ChangedButton,e.ClickCount) || StartStroke(p,e.ChangedButton,e.ClickCount)){e.Handled=true;return;}
        if(e.ChangedButton==MouseButton.Right && p.X>=Label){
            Stop();
            if(p.Y<TimelineHost.TickHeight && !HasRange)Seek(host.Time(p.X-Offset,out segment));
            host.Actions(AtPoint(p).FirstOrDefault(),RowAt(p),InsideTimeSelection(p.X));
            e.Handled=true;return;
        }
        if(p.X<Label || (e.ChangedButton!=MouseButton.Middle && e.ChangedButton!=MouseButton.Left))return;
        e.Handled=true;
        BeginGesture(p,e.ChangedButton,e.ClickCount);
    }
    void BeginGesture(Point p,MouseButton button,int clicks){
        Focus();last=p;
        pan=button==MouseButton.Middle;
        if(!pan){
            var targets=AtPoint(p).ToList();
            if(targets.Count>0 && (targets.Count==1 || host.Chosen(targets[0]) || targets[0].Right-targets[0].X>12)){
                BeginBlock(targets[0],p,clicks);return;
            }
            if(targets.Count>1){
                var menu=host.ThemedMenu();
                menu.ItemsSource=targets.Select(b=>"#"+b.Order+"  "+host.Describe(b));
                VirtualizingPanel.SetIsVirtualizing(menu,true);
                menu.AddHandler(MenuItem.ClickEvent,new RoutedEventHandler(delegate(object sender,RoutedEventArgs args){
                    int index=menu.ItemContainerGenerator.IndexFromContainer(args.OriginalSource as MenuItem);
                    if(index>=0 && index<targets.Count)host.Pick(targets[index],1);
                }));
                menu.IsOpen=true;return;
            }
            range=p.Y<TimelineHost.TickHeight&&Math.Abs(p.X-Offset-host.At(cursor,segment))>5;
            if(p.Y>=TimelineHost.TickHeight)host.Pick(null,1);
            anchor=host.Time(p.X-Offset,out origin);MoveCursor(p);
        }
        if(CaptureMouse()){
            if(pan)Cursor=Cursors.Hand;
            timer.Start();
        }
    }
    protected override void OnMouseMove(MouseEventArgs e){
        Point p=e.GetPosition(this);
        if(IsMouseCaptured){
            if(stroke!=null){MoveStroke(p);return;}
            if(drag!=null && e.LeftButton!=MouseButtonState.Pressed){Stop();return;}
            if(drag!=null){last=p;MoveBlock(p);}
            else if(pan)host.ScrollVertical(host.TopOffset+last.Y-p.Y);
            else MoveCursor(p);
        }else{
            UpdateHover(p);
        }
        last=p;
    }
    protected override void OnLostMouseCapture(MouseEventArgs e){
        ClearTransfer();
        proposed=null;parentOpen=false;breadcrumbSince=-1;timer.Stop();
        bool refresh=DragChangesContent,collapse=ExpandedKey>=0;
        pan=range=false;stroke=null;drag=null;Cursor=null;
        host.CancelPreview();
        if(collapse)host.ReindexDrag();
        else if(refresh){host.BuildScale();Refresh();}
        else CursorLayer();
    }
    protected override void OnMouseUp(MouseButtonEventArgs e){
        if(!IsMouseCaptured)return;
        if(stroke!=null && e.ChangedButton==MouseButton.Left)FinishStroke(e.GetPosition(this));
        else if(drag!=null && e.ChangedButton==MouseButton.Left){
            DropBlock(e.GetPosition(this));
        }else {
            Stop();
        }
        e.Handled=true;
    }
    void DropBlock(Point position){
        var preview=candidate;
        long a=drag.A,z=drag.Z;
        var target=drag.Target;
        MoveBlock(position);
        DrawingGroup frame=null;
        if(drag!=null && !drag.Invalid && !drag.FoldPending && drag.Drop==null){
            if(candidate!=null)frame=candidate.surface.content.Drawing;
            else if(MovingBlock && drag.Swap==null){
                // 原位参考和拖动落点分层绘制。松手时一起保留，直到新数据到达。
                frame=new DrawingGroup();
                frame.Children.Add(content.Drawing);
                frame.Children.Add(overlay.Drawing);
            }else if(preview!=null && drag.A==a && drag.Z==z && drag.Target==target && drag.Swap==null){
                frame=preview.surface.content.Drawing;
            }
        }
        FinishBlock();
        if(host.Waiting && frame!=null){
            pendingFrame=frame;
            CursorLayer();
        }
    }
    // 连续滚动合并为一次提交，避免每一格都重建时间轴和生成撤销记录。
    readonly DispatcherTimer durationTimer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(500)};
    internal bool WheelPending {get{return durationTimer.IsEnabled;}}
    sealed class WheelGroup {
        public bool Collapse;
        public long Delta,Until;
    }
    // 新分组须等上一组回写后的真实时长，异步重建期间不丢弃切换 Shift 的第一格。
    readonly LinkedList<WheelGroup> wheelGroups=new LinkedList<WheelGroup>();
    TimelineItem wheelItem;
    Point durationPoint;
    long durationUntil;
    bool WheelDuration(Point p,int delta){
        var item=host.Selected;
        bool queued=wheelGroups.Count!=0 && !WheelPending;
        if(queued){
            if((p-durationPoint).Length>4)return false;
        }else if(p.Y<host.Header || p.X<Label || !host.CanWheelDuration(item) || AtPoint(p).FirstOrDefault()!=item)return false;
        long now=clock.ElapsedMilliseconds;
        durationPoint=p;
        durationUntil=now+300;
        if(!queued && wheelItem!=item){ClearWheel();wheelItem=item;}
        bool collapse=ShiftPressed;
        var group=wheelGroups.Count==0?null:wheelGroups.Last.Value;
        if(group==null || group.Collapse!=collapse || group.Until<=now){
            group=new WheelGroup{Collapse=collapse};
            wheelGroups.AddLast(group);
        }
        group.Delta+=delta;
        group.Until=now+500;
        if(!queued)ResumeWheel();
        return true;
    }
    internal void ClearWheel(){
        durationTimer.Stop();
        wheelGroups.Clear();
        wheelItem=null;
    }
    internal void ResumeWheel(){
        if(host.Waiting || wheelGroups.Count==0)return;
        var item=host.Selected;
        if(item==null || !host.CanWheelDuration(item) || item.Key!=wheelItem.Key ||
            item.Kind!=wheelItem.Kind || item.Start!=wheelItem.Start || item.Target!=wheelItem.Target ||
            item.Segment!=wheelItem.Segment){
            ClearWheel();
            return;
        }
        wheelItem=item;
        durationTimer.Stop();
        long remaining=wheelGroups.First.Value.Until-clock.ElapsedMilliseconds;
        if(wheelGroups.Count>1 || remaining<=0){
            CommitWheelDuration();
            return;
        }
        durationTimer.Interval=TimeSpan.FromMilliseconds(remaining);
        durationTimer.Start();
        CursorLayer();
    }
    internal void CommitWheelDuration(){
        durationTimer.Stop();
        if(wheelGroups.Count==0)return;
        var group=wheelGroups.First.Value;
        wheelGroups.RemoveFirst();
        var item=wheelItem;
        if(wheelGroups.Count==0)wheelItem=null;
        CursorLayer();
        if(!IsMouseCaptured && IsVisible)host.ChangeDuration(item,group.Delta/120,group.Collapse);
        if(!host.Waiting)ResumeWheel();
    }
    void WheelAt(Point p,int delta){
        if(WheelDuration(p,delta))return;
        if(host.Partial && host.Selected!=null && AtPoint(p).FirstOrDefault()==host.Selected){
            host.LoadingHint();return;
        }
        // 时长提交时选区会短暂消失，缩短后指针也可能刚好落在块外。
        // 同一串滚轮事件不能从修改时长切换成滚动视口。
        long now=clock.ElapsedMilliseconds;
        if(p.Y>=host.Header && now<durationUntil && (p-durationPoint).Length<=4){
            durationUntil=now+300;
            return;
        }
        durationUntil=0;
        if(host.Waiting)return;
        var view=host.RootView;
        if(p.Y<TimelineHost.TickHeight || !view.Scrollable)view.ScrollHorizontal(delta);
        else view.ScrollVertical(view.TopOffset-delta/120.0*Row);
    }
    protected override void OnMouseWheel(MouseWheelEventArgs e){
        e.Handled=true;
        if(IsMouseCaptured)return;
        if((Keyboard.Modifiers&ModifierKeys.Control)!=0){
            if(!host.Partial)host.ZoomBy(Math.Pow(1.25,e.Delta/120.0));
        }else if(Keyboard.Modifiers==ModifierKeys.None)WheelAt(e.GetPosition(this),e.Delta);
        else if(Keyboard.Modifiers==ModifierKeys.Shift)WheelDuration(e.GetPosition(this),e.Delta);
    }
    protected override void OnKeyUp(KeyEventArgs e){
        base.OnKeyUp(e);
        if(ResizingKey && (e.Key==Key.LeftShift || e.Key==Key.RightShift))CursorLayer();
    }
    protected override void OnKeyDown(KeyEventArgs e){
        if(host.IsBranch && host.ReadOnly){e.Handled=true;return;}
        if(ResizingKey && !e.IsRepeat && (e.Key==Key.LeftShift || e.Key==Key.RightShift))CursorLayer();
        if(host.Partial && !IsMouseCaptured)return;
        if(host.Waiting || IsMouseCaptured){
            if(e.Key==Key.Escape)Stop();
            e.Handled=true;return;
        }
        var mods=Keyboard.Modifiers;
        if(e.Key==Key.X && (mods==ModifierKeys.Control || mods==(ModifierKeys.Control|ModifierKeys.Shift)))
            host.CutSelection(ShiftPressed);
        else if(e.Key==Key.Y && mods==ModifierKeys.Control)host.Shortcut("^y");
        else if(e.Key==Key.Delete && host.Selected!=null && (mods==ModifierKeys.None || mods==ModifierKeys.Shift))
            host.DeleteSelection(ShiftPressed);
        else if(mods!=ModifierKeys.None)return;
        else if(e.Key==Key.Home)Seek(0);
        else if(e.Key==Key.End)Seek(host.Time(host.DurationWidth,out segment));
        else if(e.Key==Key.Escape){Stop();host.CancelCut();host.Pick(null,1);Seek(cursor);}
        else if(e.Key==Key.Left||e.Key==Key.Right){
            Seek(Math.Max(0,cursor+(e.Key==Key.Left?-1:1)));
        }else return;
        e.Handled=true;
    }
}
