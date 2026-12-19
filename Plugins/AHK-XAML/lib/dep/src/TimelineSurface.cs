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
        visuals=new VisualCollection(this){content,hoverLayer,overlay};
        timer.Tick+=delegate {
            if(!IsMouseCaptured || pan)return;
            if(drag!=null && drag.Moved && drag.Op=="move"){
                HoverPath(last);
                if(last.Y<0)return;
            }
            if(last.Y<host.Header+8 || last.Y>ActualHeight-8)
                host.Scroll(host.Left,host.TopOffset+(last.Y<host.Header+8?-10:10));
            if(stroke!=null && stroke.Mode==StrokeMode.Sort)return;
            double dx=last.X<Label+10?-16:last.X>ActualWidth-10?16:0;
            if(dx!=0){
                if(stroke!=null){host.DragScroll(dx);MoveStroke(last);}
                else if(drag!=null){host.DragScroll(dx);MoveBlock(last);}
                else{host.Scroll(host.Left+dx,host.TopOffset);MoveCursor(last);}
            }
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
    internal void Stop(){
        proposed=null;parentOpen=false;breadcrumbSince=-1;hoverId=null;timer.Stop();stroke=null;drag=null;host.CancelPreview();
        if(IsMouseCaptured)ReleaseMouseCapture();
        ClearHover();CursorLayer();
    }
    internal void ClearLayers(){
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
    static Brush ColorFor(TimelineItem b){
        if(b.Mark=="repeat"||b.Mark=="up")return Brushes.Firebrick;
        if(b.Mark=="call")return Brushes.MediumSlateBlue;
        switch(b.Kind){
            case "key":return Brushes.SteelBlue;
            case "joy":return Brushes.BlueViolet;
            case "mouse":return Brushes.Teal;
            case "wait":return Brushes.SlateBlue;
            case "point":return Brushes.SeaGreen;
            case "search":return Brushes.Chocolate;
            case "container":case "branch":return Brushes.SlateBlue;
            case "comment":return Brushes.DarkCyan;
            case "unknown":return Brushes.DarkGoldenrod;
            default:return Brushes.SlateGray;
        }
    }
    internal void Refresh(){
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
            Text(dc,host.Word(24)+" ms",7,11,Label-10,ink);
            DrawRulerGaps(dc,w);
            Ruler(dc,w,h);
            double y=TimelineHost.TickHeight;
            if(host.Notes.Count>0){DrawRow(dc,host.Notes,y,20,host.Word(9)); y+=20;}
            dc.PushClip(new RectangleGeometry(new Rect(0,host.Header,w,h-host.Header)));
            for(int i=(int)(host.TopOffset/Row);i<host.Lanes.Count;i++){
                y=host.Header+i*Row-host.TopOffset;
                if(y>=h)break;
                var path=host.VisibleRows[i].Path;
                if(path!=null)DrawPath(dc,path,y);
                else DrawRow(dc,host.Lanes[i],y,Row,host.Title(i));
            }
            dc.Pop();
        }
        CursorLayer();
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
    void Ruler(DrawingContext dc,double w,double h){
        dc.PushClip(new RectangleGeometry(new Rect(Label,0,w-Label,h)));
        // Anchor all ticks at t=0. Scrolling changes only the viewport, never the tick origin.
        double pixels=Math.Max(40,(Math.Floor(Math.Log10(Math.Max(1,host.Inverse(host.Left+w))))+1)*font*.65+9);
        long minor=TickInterval(host.Zoom);
        double lastLabelEnd=Label-4;
        var labels=host.Points.Count>0?new List<Rect>():null;
        int subdivisions=1;
        while(subdivisions*minor*host.Zoom<pixels)
            subdivisions=subdivisions==1?2:subdivisions==2?5:subdivisions*2;
        double step=(double)minor*subdivisions;
        var grid=new Pen(ink,1);
        double tick=Math.Floor(Math.Max(0,host.Inverse(host.Left))/step)*step;
        // Skip dense ticks in a compressed interval in one inverse lookup.
        for(int i=0;i<w+4 && tick<long.MaxValue;i++){
            double px=Offset+host.Project((long)tick,false);
            if(px>=w)break;
            for(int k=1;k<subdivisions;k++){
                double mark=Offset+host.Project((long)(tick+k*minor),false);
                if(mark-px<4)continue;
                dc.PushOpacity(.38);dc.DrawLine(grid,new Point(mark,16),new Point(mark,22));dc.Pop();
            }
            string label=tick.ToString("0",CultureInfo.InvariantCulture);
            tick=Math.Max(tick+step,Math.Ceiling(host.Inverse(px-Offset+12)/step)*step);
            if(px<Label-.01)continue;
            dc.PushOpacity(.075);dc.DrawLine(grid,new Point(px,0),new Point(px,h));dc.Pop();
            dc.PushOpacity(.55);dc.DrawLine(grid,new Point(px,15),new Point(px,22));dc.Pop();
            double width=font*label.Length*.64+5;
            double left=Math.Max(Label,Math.Min(px+3,w-width));
            if(left>=lastLabelEnd+3){
                Text(dc,label,left,10,width,ink);
                if(labels!=null)labels.Add(new Rect(left,0,width,16));
                lastLabelEnd=left+width-4;
            }
        }
        // Local offsets never add waits to the macro or change the next real timestamp.
        lastLabelEnd=Label-4;
        int nextLabel=0;
        for(int i=First(host.Points,host.Left);i<host.Points.Count;i++){
            var b=host.Points[i];
            double x=b.X+Offset+9;
            if(x>w)break;
            dc.PushOpacity(.4);dc.DrawLine(grid,new Point(x,16),new Point(x,22));dc.Pop();
            long n=host.PointOffset(b);
            if(n==0 || x-8<lastLabelEnd)continue;
            string local="+"+n;
            double width=font*local.Length*.64+4;
            while(nextLabel<labels.Count && labels[nextLabel].Right<x-8)nextLabel++;
            if(nextLabel<labels.Count && labels[nextLabel].Left<x-8+width)continue;
            Text(dc,local,x-8,9,width,ink);
            lastLabelEnd=x-8+width;
        }
        foreach(var cut in host.ScaleCuts(host.Left,host.Left+w-Label))
            Text(dc,"//",(cut.X+cut.R)/2+Offset-5,17,14,accent);
        dc.Pop();
    }
    struct RulerGapHit {
        internal TimelineItem Block;
        internal double Start,End,ProjectedEnd;
    }
    readonly List<RulerGapHit> rulerGapHits=new List<RulerGapHit>();
    TimelineItem RulerGapAt(Point p){
        if(p.X<Label || p.Y<0 || p.Y>=TimelineHost.TickHeight)return null;
        TimelineItem randomTail=null;
        foreach(var gap in rulerGapHits){
            if(p.X<gap.Start)break;
            if(p.X<=gap.End)return gap.Block;
            if(p.X<=gap.ProjectedEnd)randomTail=gap.Block;
        }
        return randomTail;
    }
    void DrawRulerGaps(DrawingContext dc,double width){
        rulerGapHits.Clear();
        if(host.Gaps.Count==0 || width<=Label)return;
        const double top=0,height=TimelineHost.TickHeight;
        var pen=new Pen(ink,1);
        dc.PushClip(new RectangleGeometry(new Rect(Label,top,width-Label,height)));
        int first=host.FirstRulerGap(host.Left-4);
        for(int i=first;i<host.Gaps.Count;i++){
            var gap=host.Gaps[i];
            double start=gap.X+Offset;
            if(start>=width)break;
            double end=Math.Max(start+3,gap.Right+Offset);
            double projectedEnd=Math.Max(end,host.GapRight(gap)+Offset);
            if(projectedEnd<Label)continue;
            rulerGapHits.Add(new RulerGapHit{Block=gap,Start=start,End=end,ProjectedEnd=projectedEnd});
            bool selected=host.Chosen(gap);
            var rect=new Rect(Math.Max(Label,start),top,Math.Min(width,projectedEnd)-Math.Max(Label,start),height);
            if(rect.Width<=0)continue;
            dc.PushOpacity(selected?.25:.085);
            dc.DrawRectangle(selected?accent:ink,null,rect);
            dc.Pop();
            if(gap.Mark=="random")DrawRange(dc,gap,rect);
            if(selected)dc.DrawRectangle(null,new Pen(accent,1),rect);
            if(start>=Label){
                dc.PushOpacity(.3);
                dc.DrawLine(pen,new Point(start,rect.Top),new Point(start,rect.Bottom));
                dc.Pop();
            }
        }
        dc.Pop();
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
    void DrawRow(DrawingContext dc,List<TimelineItem> list,double y,double height,string name){
        Text(dc,name,7,y+height/2,Label-10,ink);
        dc.PushOpacity(.065);dc.DrawLine(new Pen(ink,1),new Point(0,y+height),new Point(ActualWidth,y+height));dc.Pop();
        dc.PushClip(new RectangleGeometry(new Rect(Label,y,ActualWidth-Label,height)));
        double previous=-10;
        foreach(int pass in new[]{0,1}){
            if(pass==1&&host.Selected==null)break;
            for(int i=First(list,host.Left-8);i<list.Count;i++){
                var b=list[i];
                double x=b.X+Offset;
                if(x>ActualWidth)break;
                bool selected=host.Chosen(b);
                if(selected!=(pass==1))continue;
                double width=Math.Max(b.End==b.Start?3:5,b.Right-b.X);
                if(b.Mark=="random")width=Math.Max(8,host.At(b.Start+b.High,b.Segment)-b.X);
                if(b.Mark=="axis" && b.OpenEnd)width+=28;
                if(b.Kind=="point" || b.Kind=="motion" || b.Mark=="axis" || b.Kind=="wheel")width=Math.Max(10,width);
                if(b.Diamond)width=18;
                if(b.Dynamic && b.Start==b.End)width=Math.Max(88,width);
                if(b.Paths.Count>0 && b.Start==b.End)width=Math.Max(58,width);
                double blockHeight=height;
                hits.Add(new HitRegion(new Rect(x-2,y,Math.Max(width+4,8),blockHeight),b));
                // Keep every hit target, but avoid stacking thousands of subpixel glyphs.
                if(!b.Diamond && !selected && x<previous+1 && b.Right-b.X<=5 && !b.Dynamic && b.Paths.Count==0
                    && b.Mark!="random")continue;
                previous=x;
                double left=Math.Max(Label-5,x),right=Math.Min(ActualWidth+5,x+width);
                if(right<=left)continue;
                Rect rect=new Rect(left,y+2,right-left,blockHeight-4);
                var border=new Pen(selected?accent:ColorFor(b),selected?2:1);
                if(!selected && (b.Mark=="open"||b.Mark=="uncertain"||b.Dynamic))border.DashStyle=DashStyles.Dash;
                if(border.CanFreeze && !selected)border.Freeze();
                dc.PushOpacity((b.Flags&16)!=0||b.Kind=="disabled"?.38:b.Dynamic?.85:1);
                if(b.Diamond){
                    var diamond=new StreamGeometry();
                    using(var g=diamond.Open()){
                        double cy=y+height/2;
                        g.BeginFigure(new Point(x+9,cy-11),true,true);
                        g.LineTo(new Point(x+18,cy),true,false);g.LineTo(new Point(x+9,cy+11),true,false);g.LineTo(new Point(x,cy),true,false);
                    }
                    dc.DrawGeometry(ColorFor(b),border,diamond);dc.Pop();
                    CommandFace(dc,new Rect(x+1,y+height/2-8,16,16),b.IconKey,"");
                    continue;
                }
                dc.DrawRoundedRectangle(ColorFor(b),null,rect,3,3);dc.Pop();
                dc.DrawRoundedRectangle(null,border,rect,3,3);
                if(b.Retry>=0 || b.Timeout>=0 || b.Mark=="call")
                    dc.DrawRectangle(Brushes.White,null,new Rect(rect.Right-4,rect.Top+3,2,rect.Height-6));
                if(b.Mark=="random")DrawRange(dc,b,rect);
                else DrawSegments(dc,b,rect,selected);
                if(b.Samples!=null)DrawSignal(dc,b,rect);
                double faceLeft=Math.Max(Label,left);
                if(host.CanExpand(b) && x+19>Label){
                    Text(dc,host.OpenPaths.Contains(b.Paths[0].Path)?"▼":"▶",x+3,y+height/2,16,Brushes.White);
                    faceLeft=x+19;
                }
                double faceRight=b.TimedKey?DrawKeyTiming(dc,b,rect,faceLeft,right):right;
                if(faceRight>faceLeft)CommandFace(dc,new Rect(faceLeft,rect.Top,faceRight-faceLeft,rect.Height),b.IconKey,host.Face(b));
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
                if(selected && right-left>=12)
                    dc.DrawEllipse(Brushes.White,new Pen(accent,1.5),new Point(right-5,y+height/2),3,3);
            }
        }
        dc.Pop();
    }
    double DrawKeyTiming(DrawingContext dc,TimelineItem block,Rect rect,double faceLeft,double right){
        foreach(var cut in host.ScaleCuts(Math.Max(block.X,rect.Left-Offset),Math.Min(block.Right,right-Offset))){
            if(cut.CompressedWidth>=100)continue;
            double left=Math.Max(rect.Left,cut.X+Offset);
            double end=Math.Min(right,cut.R+Offset);
            if(end<=left)continue;
            dc.PushOpacity(.18);
            dc.DrawRectangle(Brushes.Black,null,new Rect(left,rect.Top,end-left,rect.Height));
            dc.Pop();
            double center=(cut.X+cut.R)/2+Offset;
            if(center-4>=left && center+4<=end){
                var pen=new Pen(Brushes.White,1);
                for(int i=-3;i<=1;i+=4)
                    dc.DrawLine(pen,new Point(center+i,rect.Bottom-2),new Point(center+i+2,rect.Bottom-6));
            }
        }
        // Show the duration only when the true right edge and enough space for the key are visible.
        double edge=block.Right+Offset;
        if(edge>ActualWidth || edge-faceLeft<64)return right;
        string duration=(block.End-block.Start).ToString(CultureInfo.InvariantCulture)+" ms";
        var text=new FormattedText(duration,CultureInfo.CurrentUICulture,FlowDirection.LeftToRight,face,
            Math.Min(font,13),Brushes.White,dpi);
        double x=edge-10-text.Width;
        if(x-faceLeft<24)return right;
        dc.DrawText(text,new Point(x,rect.Top+(rect.Height-text.Height)/2));
        return x-3;
    }
    void CursorLayer(){
        double x=host.At(cursor,segment)+Offset,a=host.At(anchor,origin)+Offset;
        host.Status(cursor,anchor,cursor,segment!=0,origin!=segment);
        using(var dc=overlay.RenderOpen()){
            if(ActualWidth>Label&&accent!=null){
                dc.PushClip(new RectangleGeometry(new Rect(Label,0,ActualWidth-Label,ActualHeight)));
                dc.PushOpacity(.16);dc.DrawRectangle(accent,null,new Rect(Math.Min(a,x),0,Math.Abs(a-x),ActualHeight));dc.Pop();
                dc.DrawLine(new Pen(accent,1.5),new Point(x,0),new Point(x,ActualHeight));
                StrokeLayer(dc);DrawGesture(dc);DrawDrop(dc);dc.Pop();PaintParents(dc);
            }
        }
    }
    internal void Seek(long t){
        cursor=anchor=t;segment=origin=host.SegmentAt(t);
        host.Reveal(host.At(t,segment),-1);CursorLayer();
    }
    void MoveCursor(Point p){
        cursor=host.Time(p.X-Offset,out segment);
        if(!range){anchor=cursor;origin=segment;}
        CursorLayer();
    }
    IEnumerable<TimelineItem> AtPoint(Point p){
        return hits.Where(h=>h.Item1.Contains(p)&&(p.Y>=host.Header||h.Item2.Track<0))
            .Select(h=>h.Item2).OrderByDescending(b=>b==host.Selected).ThenBy(b=>b.Kind=="gap").ThenBy(b=>b.Order);
    }
    void ClearHover(){
        if(hoverBlock!=null){using(hoverLayer.RenderOpen()){}}
        hoverBlock=null;hoverAction=null;ToolTip=null;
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
                if(!h.Item1.Contains(p) || (p.Y<host.Header && h.Item2.Track>=0))continue;
                if(hit.Item2==null || h.Item2==host.Selected || (hit.Item2.Kind=="gap" && h.Item2.Kind!="gap") || ((h.Item2.Kind=="gap")== (hit.Item2.Kind=="gap") && h.Item2.Order<hit.Item2.Order))hit=h;
                if(hit.Item2==host.Selected)break;
            }
        }
        var b=hit.Item2;
        if(b==null){
            var gap=RulerGapAt(p);
            if(gap!=null){
                if(hoverBlock!=gap){
                    if(hoverBlock!=null)ClearHover();
                    hoverBlock=gap;
                    ToolTip=host.Describe(gap)+(host.CanEditRulerGap(gap)?"\n"+host.EditWord(0):"");
                }
                Cursor=host.CanEditRulerGap(gap)?Cursors.Hand:Cursors.Arrow;
                return;
            }
            if(hoverBlock!=null)ClearHover();
            var row=RowAt(p);
            if(row!=null && row.Path!=null && !host.Waiting){
                Cursor=Cursors.Hand;
                ToolTip="↳ "+row.Path.Caption+" · "+row.Path.Duration+" ms"+(row.Path.Unknown>0?" + ?":"");
                return;
            }
            ToolTip=row!=null && p.X<Label?(row.Locked?host.T(44)+" · ":"")+row.Key+" "+row.Target:
                p.Y<22 && !host.Partial?"Ctrl + "+host.S(49)+"  ·  "+host.S(34)+"\nShift + "+host.S(49)+"  ·  ↔":null;
            Cursor=Cursors.Arrow;
            return;
        }
        bool expand=host.CanExpand(b) && p.X-Offset-b.X<19 && !host.Waiting;
        string op=expand?"expand":Handle(b,p.X-Offset);
        if(b==hoverBlock && op==hoverAction)return;
        hoverBlock=b;hoverAction=op;
        Cursor=expand?Cursors.Hand:op==""?Cursors.Arrow:op=="row"?Cursors.SizeNS:op=="move"?Cursors.SizeAll:Cursors.SizeWE;
        string hint=expand?host.P(9):host.Locked(b)?host.T(44):
            op=="left"||op=="downEdge"?host.EditWord(13):op=="right"||op=="upEdge"?host.EditWord(14):
            op=="gap"?host.EditWord(6):op=="pause"?host.EditWord(11):op=="lower"?host.P(0):
            op=="upper"?host.P(2):op=="origin"?host.EditWord(13):op=="display"?host.S(43):
            op=="times"?host.P(18):op=="timeout"?host.P(7):op=="retry"?host.P(6):"";
        ToolTip=host.Describe(b)+(hint==""?"":"\n"+(op!="" && !expand?"↔  ":"")+hint);
        using(var dc=hoverLayer.RenderOpen()){
            if(op=="")return;
            var area=hit.Item1;
            double left=Math.Max(Label,area.Left+2),right=Math.Min(ActualWidth,area.Right-2);
            if(right<=left)return;
            var glow=new SolidColorBrush(Colors.White){Opacity=.9};
            if(SystemParameters.ClientAreaAnimation && !SystemParameters.HighContrast)
                glow.BeginAnimation(Brush.OpacityProperty,new DoubleAnimation(.2,.9,TimeSpan.FromMilliseconds(95)){FillBehavior=FillBehavior.Stop});
            dc.PushClip(new RectangleGeometry(new Rect(Label,b.Track<0?0:host.Header,ActualWidth-Label,ActualHeight)));
            if(op=="move" || op=="row" || expand){
                dc.DrawRoundedRectangle(null,new Pen(glow,1.5),new Rect(left,area.Top+3,right-left,area.Height-6),3,3);
                if(op=="move" && b.Editable && right-left>=26){
                    var grip=new Pen(glow,1.5);
                    double center=area.Top+area.Height/2;
                    if(area.Left+2>=Label)dc.DrawLine(grip,new Point(left+3,center-4),new Point(left+3,center+4));
                    if(area.Right-2<=ActualWidth)dc.DrawLine(grip,new Point(right-3,center-4),new Point(right-3,center+4));
                }
            }else{
                double x=op=="left"||op=="downEdge"||op=="origin"?left+2:
                    op=="lower"?host.At(b.Start+b.Low,b.Segment)+Offset:op=="pause"?p.X:right-2;
                x=Math.Max(left,Math.Min(right,x));
                dc.DrawLine(new Pen(glow,2.5),new Point(x,area.Top+5),new Point(x,area.Bottom-5));
            }
            dc.Pop();
        }
    }
    protected override void OnMouseDown(MouseButtonEventArgs e){
        ClearHover();
        var p=e.GetPosition(this);
        if(host.Partial){
            e.Handled=true;
            if(!host.Waiting && !IsMouseCaptured && e.ChangedButton==MouseButton.Left &&
               Keyboard.Modifiers==ModifierKeys.None && e.ClickCount==1){
                var first=AtPoint(p).FirstOrDefault();
                if(first!=null){Focus();last=p;BeginBlock(first,p,1);}
            }
            return;
        }
        if(!host.Waiting && !IsMouseCaptured && (e.ChangedButton==MouseButton.Right ||
            (e.ChangedButton==MouseButton.Left && e.ClickCount==2))){
            var gap=RulerGapAt(p);
            if(gap!=null){
                Focus();
                if(e.ChangedButton==MouseButton.Right)host.Actions(gap);
                else host.EditRulerGap(gap);
                e.Handled=true;
                return;
            }
        }
        if(host.Waiting || IsMouseCaptured || PathDown(p,e.ChangedButton,e.ClickCount) || StartStroke(p,e.ChangedButton,e.ClickCount)){e.Handled=true;return;}
        if(e.ChangedButton==MouseButton.Right && p.X>=Label){
            Stop();if(p.Y<22 && !HasRange)Seek(host.Time(p.X-Offset,out segment));host.Actions(AtPoint(p).FirstOrDefault());e.Handled=true;return;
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
                var menu=new ContextMenu {ItemsSource=targets.Select(b=>"#"+b.Order+"  "+host.Describe(b))};
                VirtualizingPanel.SetIsVirtualizing(menu,true);
                menu.AddHandler(MenuItem.ClickEvent,new RoutedEventHandler(delegate(object sender,RoutedEventArgs args){
                    int index=menu.ItemContainerGenerator.IndexFromContainer(args.OriginalSource as MenuItem);
                    if(index>=0 && index<targets.Count)host.Pick(targets[index],1);
                }));
                menu.IsOpen=true;return;
            }
            range=p.Y<22&&Math.Abs(p.X-Offset-host.At(cursor,segment))>5;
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
            else if(pan)host.Scroll(host.Left+last.X-p.X,host.TopOffset+last.Y-p.Y);
            else MoveCursor(p);
        }else{
            UpdateHover(p);
        }
        last=p;
    }
    protected override void OnLostMouseCapture(MouseEventArgs e){
        proposed=null;parentOpen=false;breadcrumbSince=-1;timer.Stop();
        pan=range=false;stroke=null;drag=null;Cursor=null;
        host.CancelPreview();host.EndDragScroll();CursorLayer();
    }
    protected override void OnMouseUp(MouseButtonEventArgs e){
        if(!IsMouseCaptured)return;
        if(stroke!=null && e.ChangedButton==MouseButton.Left)FinishStroke(e.GetPosition(this));
        else if(drag!=null && e.ChangedButton==MouseButton.Left){
            MoveBlock(e.GetPosition(this));
            FinishBlock();
        }else {
            Stop();
        }
        e.Handled=true;
    }
    protected override void OnMouseWheel(MouseWheelEventArgs e){
        if(IsMouseCaptured){e.Handled=true;return;}
        double delta=e.Delta/120.0;
        if(host.Partial && (Keyboard.Modifiers&ModifierKeys.Control)!=0){e.Handled=true;return;}
        if((Keyboard.Modifiers&ModifierKeys.Control)!=0)host.ZoomBy(Math.Pow(1.25,delta),Math.Max(0,e.GetPosition(this).X-Label));
        else if((Keyboard.Modifiers&ModifierKeys.Shift)!=0||!host.Scrollable)host.Scroll(host.Left-delta*60,host.TopOffset);
        else host.Scroll(host.Left,host.TopOffset-delta*Row);
        e.Handled=true;
    }
    protected override void OnKeyDown(KeyEventArgs e){
        if(host.Partial && !IsMouseCaptured)return;
        if(host.Waiting || IsMouseCaptured){
            if(e.Key==Key.Escape)Stop();
            e.Handled=true;return;
        }
        var mods=Keyboard.Modifiers;
        if((mods&ModifierKeys.Control)!=0){
            if(e.Key==Key.A)host.Choose(host.Keys,false);
            else if(e.Key==Key.D)host.Duplicate();
            else if(e.Key==Key.X && HasRange)host.RangeAction("cut");
            else if(e.Key==Key.X && host.Selected!=null && host.Movable(host.Selected))host.Edit(host.Selected,"cut",0,0,false);
            else if(e.Key==Key.V && (mods&ModifierKeys.Shift)!=0)host.OpenTimelineOptions();
            else return;
        }
        else if(e.Key==Key.Delete && host.Selected!=null)host.DeleteSelection();
        else if(e.Key==Key.Enter && host.Selected!=null && !host.ReadOnly && !host.Locked(host.Selected))host.Pick(host.Selected,2);
        else if(e.Key==Key.Home)Seek(0);
        else if(e.Key==Key.End)Seek(host.Time(host.DurationWidth,out segment));
        else if(e.Key==Key.Escape){Stop();host.Pick(null,1);Seek(cursor);}
        else if(e.Key==Key.Left||e.Key==Key.Right){
            int step=(mods&ModifierKeys.Shift)!=0?10:1;
            Seek(Math.Max(0,cursor+(e.Key==Key.Left?-step:step)));
        }else return;
        e.Handled=true;
    }
}
