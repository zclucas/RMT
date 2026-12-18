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
        playback.Tick+=PlayTick;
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
        proposed=null;parentOpen=false;breadcrumbSince=-1;hoverId=null;timer.Stop();playback.Stop();stroke=null;drag=null;host.CancelPreview();
        if(IsMouseCaptured)ReleaseMouseCapture();
        ClearHover();CursorLayer();
    }
    internal void ClearLayers(){
        ClearHover();
        hits.Clear();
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
            Text(dc,"ms",8,11,Label-10,ink);
            Ruler(dc,w,h);
            double y=22;
            if(host.Notes.Count>0){DrawRow(dc,host.Notes,y,20,host.Word(9)); y+=20;}
            if(host.ShowGaps)DrawRow(dc,host.Gaps,y,20,host.Word(8));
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
    void Ruler(DrawingContext dc,double w,double h){
        dc.PushClip(new RectangleGeometry(new Rect(Label,0,w-Label,h)));
        double step=60000;
        foreach(int n in new[]{1,5,10,50,100,500,1000,5000,10000,60000})
            if(n*host.Zoom>=68){step=n;break;}
        while(step*host.Zoom<68)step*=2;
        double x=host.Left;
        int i=First(host.Breaks,x);
        long baseline=0;
        for(int j=i-1;j>=0;j--)if(host.Breaks[j].Dynamic){baseline=host.Breaks[j].Start;break;}
        var grid=new Pen(ink,1);
        while(x+Offset<w){
            var b=i<host.Breaks.Count?host.Breaks[i]:null;
            double limit=b==null?w:b.X+Offset;
            int s;
            long t=host.Time(x,out s);
            double tick=Math.Ceiling((t-baseline)/step)*step;
            for(double px=x+(tick-(t-baseline))*host.Zoom+Offset;px<Math.Min(limit,w);px+=step*host.Zoom,tick+=step){
                dc.PushOpacity(.12);dc.DrawLine(grid,new Point(px,0),new Point(px,h));dc.Pop();
                string label=(s>0?"+":"")+tick.ToString("0");
                if(limit-px<12+font*label.Length*.55 && limit==w)
                    Text(dc,label,px-9-font*label.Length*.55,11,8+font*label.Length*.55,ink);
                else Text(dc,label,px+3,11,Math.Min(100,limit-px-3),ink);
            }
            if(b==null||limit>w)break;
            dc.PushOpacity(.1);dc.DrawRectangle(ColorFor(b),null,new Rect(limit,0,b.Right-b.X,h));dc.Pop();
            Text(dc,b.Dynamic?"?":"// "+b.Label,limit+4,11,b.Right-b.X-5,ink);
            if(b.Dynamic)baseline=b.Start;
            x=b.Right;i++;
        }
        dc.Pop();
    }
    void DrawRow(DrawingContext dc,List<TimelineItem> list,double y,double height,string name){
        Text(dc,name,7,y+height/2,Label-10,ink);
        dc.PushOpacity(.12);dc.DrawLine(new Pen(ink,1),new Point(0,y+height),new Point(ActualWidth,y+height));dc.Pop();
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
                if(b.Mark=="random")width=Math.Max(8,b.High*host.Zoom);
                if(b.Mark=="axis" && b.OpenEnd)width+=28;
                if(b.Kind=="point" || b.Kind=="motion" || b.Mark=="axis" || b.Kind=="wheel")width=Math.Max(10,width);
                if(b.Paths.Count>0)width=Math.Max(58,width);
                hits.Add(new HitRegion(new Rect(x-2,y,Math.Max(width+4,8),height),b));
                // Keep every hit target, but avoid stacking thousands of subpixel glyphs.
                if(!selected && x<previous+1 && b.Right-b.X<=5 && !b.Dynamic && b.Paths.Count==0
                    && b.Mark!="random" && !host.Active(b) && !host.Breakpoints.Contains(b.Id)
                    && !host.Breakpoints.Contains(b.Pair))continue;
                previous=x;
                double left=Math.Max(Label-5,x),right=Math.Min(ActualWidth+5,x+width);
                if(right<=left)continue;
                Rect rect=new Rect(left,y+2,right-left,height-4);
                var border=new Pen(host.Active(b)?Brushes.Gold:selected?accent:ColorFor(b),host.Active(b)?3:selected?2:1);
                if(b.Mark=="open"||b.Mark=="uncertain"||b.Dynamic)border.DashStyle=DashStyles.Dash;
                if(border.CanFreeze && !selected)border.Freeze();
                dc.PushOpacity((b.Flags&16)!=0||b.Kind=="disabled"?.38:b.Dynamic?.85:1);
                if(b.Kind=="point" && b.Display==0){
                    var diamond=new StreamGeometry();
                    using(var g=diamond.Open()){
                        double cy=y+height/2;
                        g.BeginFigure(new Point(x+4,cy-7),true,true);
                        g.LineTo(new Point(x+10,cy),true,false);g.LineTo(new Point(x+4,cy+7),true,false);g.LineTo(new Point(x-2,cy),true,false);
                    }
                    dc.DrawGeometry(ColorFor(b),border,diamond);dc.Pop();
                    if(host.Breakpoints.Contains(b.Id))dc.DrawEllipse(Brushes.Crimson,new Pen(Brushes.White,1),new Point(x,y+5),4,4);
                    continue;
                }
                dc.DrawRoundedRectangle(ColorFor(b),null,rect,3,3);dc.Pop();
                dc.DrawRoundedRectangle(null,border,rect,3,3);
                if(b.Retry>=0 || b.Timeout>=0 || b.Mark=="call")
                    dc.DrawRectangle(Brushes.White,null,new Rect(rect.Right-4,rect.Top+3,2,rect.Height-6));
                string prefix=b.Mark=="up"?"↑ ":b.Mark=="repeat"?"! ":b.Mark=="random"?"≈ ":b.Dynamic?"? ":"";
                if(b.Paths.Count>0)prefix=(host.OpenPaths.Contains(b.Paths[0].Path)?"▼ ":"▶ ")+prefix;
                if(b.Mark=="random")DrawRange(dc,b,rect);
                else DrawSegments(dc,b,rect,selected);
                Text(dc,prefix+((b.Flags&2)!=0?"↗ ":"")+b.Label,left+5,y+height/2,right-left-8-(b.Mark=="motion" && b.End>b.Start?Math.Min(82,width*.4):0),Brushes.White);
                if(b.Samples!=null)DrawSignal(dc,b,rect);
                if(b.Mark=="open" && x+width<=ActualWidth && width>16){
                    var arrow=new Pen(Brushes.White,1.5){DashStyle=DashStyles.Dash};
                    double center=y+height/2;
                    dc.DrawLine(arrow,new Point(Math.Max(right-32,left+5),center),new Point(right-4,center));
                    Text(dc,"›",right-9,center,10,Brushes.White);
                }
                if(host.Breakpoints.Contains(b.Id))dc.DrawEllipse(Brushes.Crimson,new Pen(Brushes.White,1),new Point(x,y+5),4,4);
                if(host.Breakpoints.Contains(b.Pair))dc.DrawEllipse(Brushes.Crimson,new Pen(Brushes.White,1),new Point(x+width,y+5),4,4);
                if(selected)dc.DrawLine(new Pen(Brushes.White,2),new Point(left,y+4),new Point(right,y+4));
            }
        }
        dc.Pop();
    }
    void CursorLayer(){
        double x=host.At(cursor,segment)+Offset,a=host.At(anchor,origin)+Offset;
        host.Status(cursor,anchor,cursor,segment!=0,origin!=segment);
        using(var dc=overlay.RenderOpen()){
            if(ActualWidth>Label&&accent!=null){
                dc.PushClip(new RectangleGeometry(new Rect(Label,0,ActualWidth-Label,ActualHeight)));
                dc.PushOpacity(.16);dc.DrawRectangle(accent,null,new Rect(Math.Min(a,x),0,Math.Abs(a-x),ActualHeight));dc.Pop();
                dc.DrawLine(new Pen(host.Debugging?Brushes.SeaGreen:host.Recording?Brushes.IndianRed:accent,1.5),new Point(x,0),new Point(x,ActualHeight));
                StrokeLayer(dc);DrawGesture(dc);DrawDrop(dc);dc.Pop();PaintParents(dc);
            }
        }
    }
    internal void Seek(long t){
        cursor=anchor=t;segment=origin=0;
        foreach(var b in host.Breaks)if(b.Dynamic&&b.Start<t)segment=origin=b.Segment+1;
        host.Reveal(host.At(t,segment),-1);CursorLayer();
    }
    void MoveCursor(Point p){
        cursor=host.Time(p.X-Offset,out segment);
        if(!range){anchor=cursor;origin=segment;}
        CursorLayer();Inspect();
    }
    IEnumerable<TimelineItem> AtPoint(Point p){
        return hits.Where(h=>h.Item1.Contains(p)&&(p.Y>=host.Header||h.Item2.Track<0))
            .Select(h=>h.Item2).OrderByDescending(b=>b==host.Selected).ThenBy(b=>b.Order);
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
        if(p.X>=Label && p.Y>=22){
            foreach(var h in hits){
                if(!h.Item1.Contains(p) || (p.Y<host.Header && h.Item2.Track>=0))continue;
                if(hit.Item2==null || h.Item2==host.Selected || h.Item2.Order<hit.Item2.Order)hit=h;
                if(hit.Item2==host.Selected)break;
            }
        }
        var b=hit.Item2;
        if(b==null){
            if(hoverBlock!=null)ClearHover();
            var row=RowAt(p);
            if(row!=null && row.Path!=null && !host.Debugging && !host.Recording && !host.Waiting){
                Cursor=Cursors.Hand;
                ToolTip="↳ "+row.Path.Caption+" · "+row.Path.Duration+" ms"+(row.Path.Unknown>0?" + ?":"");
                return;
            }
            ToolTip=row!=null && p.X<Label?(row.Locked?host.T(44)+" · ":"")+row.Key+" "+row.Target:
                p.Y<22 && !host.Partial?"Ctrl + "+host.S(49)+"  ·  "+host.S(34)+"\nShift + "+host.S(49)+"  ·  ↔":null;
            Cursor=host.ToolMode==TimelineTool.Draw && row!=null && !row.Locked && p.X>=Label &&
                !host.ReadOnly && !host.Partial && !host.Debugging && !host.Recording?Cursors.Cross:Cursors.Arrow;
            return;
        }
        bool tool=!host.Partial && !host.ReadOnly && !host.Waiting && !host.Debugging && !host.Recording &&
            b.Track>=0 && (host.ToolMode==TimelineTool.Erase || host.ToolMode==TimelineTool.Split);
        bool expand=b.Paths.Count>0 && p.X-Offset-b.X<19 && !host.Debugging && !host.Recording && !host.Waiting;
        string op=expand?"expand":tool?(host.Movable(b)?"tool":""):Handle(b,p.X-Offset);
        if(b==hoverBlock && op==hoverAction)return;
        hoverBlock=b;hoverAction=op;
        Cursor=expand?Cursors.Hand:op=="tool"?Cursors.Cross:op==""?Cursors.Arrow:op=="move"?Cursors.SizeAll:Cursors.SizeWE;
        string hint=expand?host.P(9):host.Locked(b)?host.T(44):op=="tool"?host.T((int)host.ToolMode+2):
            op=="left"||op=="downEdge"?host.EditWord(13):op=="right"||op=="upEdge"?host.EditWord(14):
            op=="gap"?host.EditWord(6):op=="pause"?host.EditWord(11):op=="lower"?host.P(0):
            op=="upper"?host.P(2):op=="origin"?host.EditWord(13):op=="display"?host.S(43):
            op=="times"?host.P(18):op=="timeout"?host.P(7):op=="retry"?host.P(6):"";
        ToolTip=host.Describe(b)+(hint==""?"":"\n"+(op!="" && !expand && !tool?"↔  ":"")+hint);
        using(var dc=hoverLayer.RenderOpen()){
            if(op=="")return;
            var area=hit.Item1;
            double left=Math.Max(Label,area.Left+2),right=Math.Min(ActualWidth,area.Right-2);
            if(right<=left)return;
            var glow=new SolidColorBrush(Colors.White){Opacity=.9};
            if(SystemParameters.ClientAreaAnimation && !SystemParameters.HighContrast)
                glow.BeginAnimation(Brush.OpacityProperty,new DoubleAnimation(.2,.9,TimeSpan.FromMilliseconds(95)){FillBehavior=FillBehavior.Stop});
            dc.PushClip(new RectangleGeometry(new Rect(Label,b.Track<0?0:host.Header,ActualWidth-Label,ActualHeight)));
            if(op=="move" || expand || op=="tool"){
                dc.DrawRoundedRectangle(null,new Pen(glow,1.5),new Rect(left,area.Top+3,right-left,area.Height-6),3,3);
                if(op=="move" && b.Editable && right-left>=26){
                    var grip=new Pen(glow,1.5);
                    double center=area.Top+area.Height/2;
                    if(area.Left+2>=Label)dc.DrawLine(grip,new Point(left+3,center-4),new Point(left+3,center+4));
                    if(area.Right-2<=ActualWidth)dc.DrawLine(grip,new Point(right-3,center-4),new Point(right-3,center+4));
                }
            }else{
                double x=op=="left"||op=="downEdge"||op=="origin"?left+2:
                    op=="lower"?b.X+Offset+b.Low*host.Zoom:op=="pause"?p.X:right-2;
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
        if(!host.Recording && host.CanBreak && e.ChangedButton==MouseButton.Left && (Keyboard.Modifiers&ModifierKeys.Control)!=0){
            var hit=AtPoint(p).FirstOrDefault();
            if(hit!=null && hit.Kind!="disabled" && (hit.Flags&16)==0 && (Math.Abs(p.X-Offset-hit.X)<=6 || hit.Pair!="" && Math.Abs(p.X-Offset-hit.Right)<=6)){
                host.DSend("bp",Math.Abs(p.X-Offset-hit.X)<=6?hit.Id:hit.Pair);e.Handled=true;return;
            }
        }
        if(host.Debugging && e.ChangedButton==MouseButton.Right){host.Actions(AtPoint(p).FirstOrDefault());e.Handled=true;return;}
        if(host.Recording||host.Debugging){if(e.ChangedButton==MouseButton.Middle)BeginGesture(p,e.ChangedButton,1);e.Handled=true;return;}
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
            if(p.Y<22&&clicks==2){host.Fit();return;}
            var gap=p.Y<22?host.Breaks.Find(b=>!b.Dynamic&&p.X-Offset>=b.X&&p.X-Offset<b.Right):null;
            if(gap!=null&&p.Y<22){
                host.Expanded.Add(gap.Id);host.LayoutTracks();Seek(gap.Start);return;
            }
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
            if(p.Y>=22)host.Pick(null,1);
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
            bool inspect=!pan;
            Stop();if(inspect)Inspect();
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
        if(host.Recording||host.Debugging)return;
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
            else if(e.Key==Key.V && (mods&ModifierKeys.Shift)!=0)host.Actions(null);
            else return;
        }
        else if(e.Key==Key.Delete && host.Selected!=null && (mods&ModifierKeys.Shift)!=0){
            if(host.Locked(host.Selected))host.Message(host.T(44),2);
            else if(!host.ReadOnly && host.Movable(host.Selected))host.Edit(host.Selected,"delete",0,0,false);
        }
        else if(e.Key==Key.Enter && host.Selected!=null && !host.ReadOnly && !host.Locked(host.Selected))host.Pick(host.Selected,2);
        else if(e.Key==Key.Space){
            Play("space");
        }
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
