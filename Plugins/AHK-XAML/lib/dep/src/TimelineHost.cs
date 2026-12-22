using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;

// Only presentation state lives here. The owning Border and all handlers belong to one editor.
internal sealed partial class TimelineHost : Grid
{
    internal static void Dispatch(Border slot, string command, string value, Action<string,Action<ImageSource>> requestIcon, Action<string> send)
    {
        var host = slot.Child as TimelineHost;
        if (command == "TL_DISPOSE")
        {
            if (host != null) {
                host.Relieve();host.DetachOwner();
            }
            slot.Child=null;
            return;
        }
        if(command=="TL_LOADING"){
            var parts=value.Split('|');
            long rev;
            if(parts.Length!=2 || !long.TryParse(parts[0],out rev))return;
            if(host!=null){
                if(rev<=host.revision)return;
                host.surface.Stop();host.Waiting=true;host.IsEnabled=false;host.revision=rev;
            }else{
                var panel=new Grid{Height=263,IsHitTestVisible=false};
                for(int i=0;i<6;i++)panel.Children.Add(new Border{VerticalAlignment=VerticalAlignment.Top,
                    Height=1,Margin=new Thickness(0,88+30*i,0,0),Background=Brushes.Gray,Opacity=.22});
                var headerBand=new Border{Height=39,Margin=new Thickness(0,5,0,0),VerticalAlignment=VerticalAlignment.Top};
                headerBand.SetResourceReference(Border.BackgroundProperty,"TitleBarColor");
                panel.Children.Add(headerBand);
                var loadingText=new TextBlock{Text=Decode(parts[1]),Margin=new Thickness(8,12,8,0)};
                loadingText.SetResourceReference(TextBlock.ForegroundProperty,"TextMain");
                panel.Children.Add(loadingText);
                slot.Child=panel;
            }
            return;
        }
        // The bridge scopes each packet to one editor window. Reject truncated snapshots.
        if(command=="TL_RANGE"){
            long duration;
            var range=value.Split('|');
            if(host!=null && host.Partial && range.Length==2 && range[0]==host.Revision &&
               long.TryParse(range[1],out duration) && duration>=host.total){
                host.pageTotal=duration;
                host.LayoutTracks();
            }
            return;
        }
        if (command == "TL_RESET" || command == "TL_PREFIX" || command == "TL_PAGE")
        {
            // Validate the count before replacing the view, without retaining an array of all rows.
            int end = value.IndexOf('\n'), lines = 0;
            for(int pos=end;pos>=0;pos=value.IndexOf('\n',pos+1))lines++;
            var header = (end<0?value:value.Substring(0,end)).Split('|');
            int count;
            // 4 timing fields, 27 view strings, 3 variations, count, 3 editor settings, 35 action strings, 49 track strings, 10 scope fields 25 path strings and 44 batch strings and 58 signal strings.
            if (header.Length != 259 || !int.TryParse(header[34],out count)) return;
            List<TimelineItem> series=null;
            if(command=="TL_RESET" && end>=0 && end+1<value.Length && value[end+1]=='~'){
                long duration;
                if(!long.TryParse(header[1],out duration) || header[2]!="0" ||
                   !ReadSeries(value,end+2,count,duration,out series))return;
            }else if(lines!=count)return;
            if (host == null) slot.Child = host = new TimelineHost(slot, header, requestIcon, send);
            bool page=command=="TL_PAGE";
            if(page && (!host.Partial || host.Revision!=header[0] || host.pageTotal==0))return;
            host.LoadProjection(value, header, command!="TL_RESET",page,series);
        }
        else if(host!=null && command=="TL_SPAN")host.ResizeSpan(value.Split('|'));
        else if (host!=null && command=="TL_RESULT") host.Result(value);
        else if (host!=null && command=="TL_DONE" && value==host.Revision){host.Waiting=false;host.surface.EndFrame();}
        else if (host!=null && command=="TL_KEYS") host.KeysPicked(value);
        else if (host!=null && command=="TL_KEY") host.Shortcut(value);
        else if (host!=null && command=="TL_INPUT") host.InputCompleted(value);
        else if (host!=null && command=="TL_CANCEL") host.surface.Stop();
        else if (command == "TL_SELECT" && host != null)
            host.SelectTree(value.Split('|'));
    }

    readonly Border slot;
    readonly Action<string> send;
    internal readonly TimelineSurface surface;
    const double MinZoom=.2,MaxZoom=3;
    readonly Slider zoomSlider=new Slider{Minimum=100*MinZoom,Maximum=100*MaxZoom,Value=100,Width=140,
        VerticalAlignment=VerticalAlignment.Center,IsMoveToPointEnabled=true,SmallChange=1,LargeChange=10,
        AutoToolTipPlacement=AutoToolTipPlacement.BottomRight,AutoToolTipPrecision=0};
    readonly ScrollBar horizontal = new ScrollBar { Orientation = Orientation.Horizontal, Height = 13 };
    readonly ScrollBar vertical = new ScrollBar { Orientation = Orientation.Vertical, Width = 14 };
    readonly string[] words;
    readonly Dictionary<string, TimelineItem> byId = new Dictionary<string, TimelineItem>();
    readonly List<TimelineItem> items = new List<TimelineItem>();
    readonly List<TimelineItem> extents=new List<TimelineItem>();
    internal readonly List<List<TimelineItem>> Lanes = new List<List<TimelineItem>>();
    internal readonly List<TimelineItem> Notes = new List<TimelineItem>(), Gaps = new List<TimelineItem>();
    readonly List<double> gapMaxRight=new List<double>();
    long revision, total, pageTotal;
    string floats;
    double requestedHeight, scale = 1;
    bool busy, revealing;
    internal double Zoom { get { return scale; } }
    internal double Left { get { return horizontal.Value; } }
    internal double TopOffset { get { return vertical.Value; } }
    internal double DurationWidth { get; private set; }
    internal bool Scrollable {get{return vertical.Maximum>0.5;}}
    internal const int TickHeight=22;
    internal double Header { get { return TickHeight+(Notes.Count>0?20:0); } }
    internal const double Labels = 78, Lane = 30;
    internal string Word(int n) { return words[n]; }
    internal TimelineItem Selected;
    internal string Revision { get { return revision.ToString(CultureInfo.InvariantCulture); } }

    static string Decode(string s) { return s.Replace("%26","&").Replace("%7C","|").Replace("%3A",":").Replace("%25","%"); }

    readonly Action<string,Action<ImageSource>> requestIcon;
    readonly Dictionary<string,ImageSource> icons=new Dictionary<string,ImageSource>(StringComparer.Ordinal);
    bool iconRefreshPending;
    internal ImageSource CommandIcon(string key){
        if(string.IsNullOrEmpty(key))return null;
        ImageSource image;
        if(icons.TryGetValue(key,out image))return image;
        icons[key]=null;
        // 与逻辑树共享解砝缓存。仅为已进入视坣的指令坖图，坌一批异步回调坪針绘一次。
        bool immediate=true;
        requestIcon(key,source=>{
            icons[key]=source;
            if(immediate || source==null || iconRefreshPending || slot.Child!=this)return;
            iconRefreshPending=true;
            Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Background,new Action(()=>{
                iconRefreshPending=false;
                if(slot.Child==this && IsVisible)surface.Refresh();
            }));
        });
        immediate=false;
        return icons[key];
    }

    TimelineHost(Border parent, string[] h, Action<string,Action<ImageSource>> loadIcon, Action<string> notify)
    {
        previewHeader=h;
        requestIcon=loadIcon;
        slot = parent;
        SetResourceReference(BackgroundProperty,"BgColor");
        SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty,"TextMain");
        send = notify;
        words = h.Skip(4).Take(27).Select(Decode).ToArray();
        TextElementFont(h[3]);
        ClipToBounds = true;
        foreach (double size in new double[]{5,39,0,13})
            RowDefinitions.Add(new RowDefinition { Height = size == 0 ? new GridLength(1,GridUnitType.Star) : new GridLength(size) });
        ColumnDefinitions.Add(new ColumnDefinition());
        ColumnDefinitions.Add(new ColumnDefinition { Width=GridLength.Auto });
        var grip = new Thumb {Cursor=Cursors.SizeNS, Height=5};
        grip.SetResourceReference(Control.BackgroundProperty, "OutlineStroke");
        grip.DragDelta += delegate(object s, DragDeltaEventArgs e) {
            requestedHeight = Math.Max(140,ActualHeight-e.VerticalChange);
            ResizePanel();
        };
        Add(grip,0);
        var bar = new DockPanel {LastChildFill=true, Margin=new Thickness(6,0,6,0)};
        var toolbar=new Border{Child=new Viewbox{Child=bar,StretchDirection=StretchDirection.DownOnly}};
        toolbar.SizeChanged+=delegate{
            home.Width=Math.Max(80,Math.Min(150,toolbar.ActualWidth-450));
            scopeTitle.MaxWidth=home.Width-30;
            bar.Width=Math.Max(518,toolbar.ActualWidth-12);
        };
        toolbar.SetResourceReference(Border.BackgroundProperty,"TitleBarColor");
        projectionBar=bar;Add(toolbar,1);
        TrackTools(bar,h);
        var zoom=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};
        zoom.Children.Add(FoldTool("\uE738",S(34)+" −",delegate{ ZoomBy(.8,0); }));
        zoomSlider.ToolTip=S(34)+"  ·  Ctrl + "+S(49);
        System.Windows.Automation.AutomationProperties.SetName(zoomSlider,S(34));
        zoomSlider.ValueChanged+=delegate{
            if(!busy && surface!=null)ZoomBy(zoomSlider.Value/(100*scale),0);
        };
        zoom.Children.Add(zoomSlider);
        zoom.Children.Add(FoldTool("\uE710",S(34)+" +",delegate{ ZoomBy(1.25,0); }));
        DockPanel.SetDock(zoom,Dock.Right);
        bar.Children.Add(zoom);
        bar.Children.Add(feedback);
        feedbackTimer.Tick+=delegate{ClearMessage();};
        surface = new TimelineSurface(this);
        Add(surface,2,0,1);
        Add(vertical,2,1,1);
        horizontal.Margin = new Thickness(Labels,0,0,0);
        horizontal.SetResourceReference(StyleProperty,"RmtSbHorizontal");
        vertical.SetResourceReference(StyleProperty,"RmtSbVertical");
        Add(horizontal,3,0,1);
        horizontal.ValueChanged+=delegate{
            if(busy)return;
            surface.Refresh();
            if(Partial && pageTotal>0 && !TimelineBusy && !revealing){
                long from=(long)Inverse(Left), to=(long)Inverse(Left+surface.ActualWidth-Labels);
                if(items.Count==0 || from<items[0].Start || Math.Min(pageTotal,to)>total)
                    send("P,"+Revision+","+from+","+to);
            }
        };
        vertical.ValueChanged+=delegate{if(!busy)surface.Refresh();};
        surface.SizeChanged+=delegate{LayoutTracks();};
        Loaded+=delegate{ DetachOwner();owner=Window.GetWindow(this);if(owner!=null){owner.SizeChanged+=WindowSize;owner.Deactivated+=Deactivate;owner.Closed+=OwnerClosed;}ResizePanel(); };
        Unloaded+=delegate{ DetachOwner();surface.Stop(); };
    }
    Window owner;
    void OwnerClosed(object sender,EventArgs e){
        DetachOwner();
        Relieve();
    }
    void DetachOwner(){
        if(owner==null)return;
        owner.SizeChanged-=WindowSize;owner.Deactivated-=Deactivate;owner.Closed-=OwnerClosed;owner=null;
    }

    void TextElementFont(string raw) {
        double fs;
        if(double.TryParse(raw,NumberStyles.Float,CultureInfo.InvariantCulture,out fs))
            System.Windows.Documents.TextElement.SetFontSize(this,Math.Max(10,fs-1));
    }
    void Deactivate(object sender,EventArgs e){surface.Stop();}
    void WindowSize(object sender,SizeChangedEventArgs e){ ResizePanel(); }
    void ResizePanel(){
        var parent=slot.Parent as Grid;
        double max=parent!=null && parent.ActualHeight>0?Math.Max(0,parent.ActualHeight-65):360;
        Height=Math.Min(max,requestedHeight>0?requestedHeight:59+Header+5*Lane);
    }
    void Add(UIElement child,int row,int col=0,int span=2) {
        SetRow(child,row);SetColumn(child,col);SetColumnSpan(child,span); Children.Add(child);
    }
    Button Tool(object content,string tip,Action action) {
        var b=new Button {Content=content,ToolTip=tip,Width=Double.NaN,Margin=new Thickness(2,0,2,0)};
        b.SetResourceReference(StyleProperty,"RmtFoldToolBtn");
        System.Windows.Automation.AutomationProperties.SetName(b,tip);
        b.Click+=delegate{action();};
        return b;
    }

    static void DivideTools(Panel group){
        var line=new Border{Width=1,Height=19,Margin=new Thickness(7,0,7,0)};
        line.SetResourceReference(Border.BackgroundProperty,"ControlBorder");
        group.Children.Add(line);
    }

    void Relieve(){
        surface.Stop();accept=null;
        Waiting=false;
        foreach(var r in autoRows)r.Blocks.Clear();
        groupSelection.Clear();conflict=null;
        spans.Clear();offsets.Clear();atomSlots.Clear();Points.Clear();expandedCuts.Clear();scaleDirty=true;
        items.Clear();extents.Clear();byId.Clear();Breaks.Clear();Notes.Clear();Gaps.Clear();gapMaxRight.Clear();Lanes.Clear();Selected=null;
        surface.ClearLayers();
    }
    internal bool Partial;
    internal bool TimelineBusy {get{return Partial && (surface.IsMouseCaptured || Waiting);}}
    DockPanel projectionBar;
    // A compact root contains only fixed waits, clicks and balanced single keys.
    // Validate it before clearing the current view, including release positions and total time.
    static bool ReadSeries(string packet,int start,int count,long duration,out List<TimelineItem> result){
        result=null;
        int end=packet.IndexOf('\n',start);
        long idBase;
        start=AhkWpfEngine.SeriesStart(packet,start,end,out idBase);
        if(start<0)return false;
        if(end<=start || count<1 || count>end-start)return false;
        var rows=packet.Substring(end+1).Split('\n');
        if(rows.Length>2048)return false;
        var samples=new TimelineItem[rows.Length];
        var actions=new char[rows.Length];
        var keys=new string[rows.Length];
        for(int i=0;i<rows.Length;i++){
            var f=rows[i].Split('|');
            int flags;
            long ms,n,pause,hold;
            if(f.Length!=10 || f[0].Length!=1 || "DGCU".IndexOf(f[0][0])<0 ||
               !long.TryParse(f[2],out ms) || ms<0 || !int.TryParse(f[3],out flags) ||
               !long.TryParse(f[7],out n) || !long.TryParse(f[8],out pause) || !long.TryParse(f[9],out hold))return false;
            actions[i]=f[0][0];keys[i]=f[1];
            if((actions[i]=='U'||actions[i]=='D') && ms!=0)return false;
            samples[i]=new TimelineItem {Kind=actions[i]=='G'?"gap":"key",Mark="",End=ms,Flags=flags,
                Label=Decode(f[4]),Key=Decode(f[5]),Target=Decode(f[6]),Count=n,Pause=pause,Hold=hold};
        }
        var held=new Dictionary<string,TimelineItem>(StringComparer.Ordinal);
        result=new List<TimelineItem>(count);
        long time=0;
        for(int pos=start;pos<end;pos++){
            int code=packet[pos]-256;
            if(code<0 || code>=rows.Length)return false;
            var sample=samples[code];
            string id="n"+(idBase+pos-start+1).ToString(CultureInfo.InvariantCulture);
            string key=keys[code];
            TimelineItem item;
            if(actions[code]=='U'){
                if(!held.TryGetValue(key,out item))return false;
                held.Remove(key);item.Pair=id;item.End=time;item.Hold=time-item.Start;
                continue;
            }
            if(sample.End>duration-time || result.Count==count)return false;
            item=new TimelineItem {Id=id,Pair="",Kind=sample.Kind,Mark="",Start=time,End=time+sample.End,
                Label=sample.Label,Key=sample.Key,Target=sample.Target,Count=sample.Count,Pause=sample.Pause,
                Hold=sample.Hold,Flags=sample.Flags,Order=result.Count+1};
            if(actions[code]=='D'){
                if(held.ContainsKey(key))return false;
                held.Add(key,item);
            }
            result.Add(item);time=item.End;
        }
        return time==duration && held.Count==0 && result.Count==count;
    }

    void LoadProjection(string packet,string[] h,bool partial,bool page,List<TimelineItem> series){
        long next=long.Parse(h[0],CultureInfo.InvariantCulture);
        if(next<revision)return;
        if(partial && !page && next==revision && !Waiting && items.Count>0)return;
        if(!page)pageTotal=0;
        bool wasPartial=Partial;
        double pageTime=wasPartial && next==revision?Inverse(Left):-1;
        Partial=partial;projectionBar.IsEnabled=!partial;
        revision=next;IsEnabled=true;
        var old=new Dictionary<string,TimelineItem>(byId);
        // Projection-local interning avoids pinning user strings across editor sessions.
        var wordsInUse=new Dictionary<string,string>(StringComparer.Ordinal);
        Func<string,string> share=delegate(string text){
            string cached;
            if(wordsInUse.TryGetValue(text,out cached))return cached;
            if(wordsInUse.Count<2048)wordsInUse.Add(text,text);
            return text;
        };
        var expanded=expandedCuts.ToArray();
        Relieve();
        TextElementFont(h[3]);
        total=long.Parse(h[1],CultureInfo.InvariantCulture);
        floats=string.Join(" / ",h.Skip(31).Take(3).Select(v=>v+"%"));
        bool restore=Life!=(h[130]!="") || scope!=h[122].Split(';')[0] || old.Count==0 || wasPartial;
        bool replay=h[129].StartsWith("!",StringComparison.Ordinal);
        if(replay)restore=true;
        if(restore)old.Clear();
        else expandedCuts.UnionWith(expanded);
        ReadScope(h);
        int offset=packet.IndexOf('\n');
        if(series!=null && items.Capacity<series.Count)items.Capacity=series.Count;
        for(int i=1;series!=null?i<=series.Count:offset>=0;i++){
            TimelineItem item;
            string binding="";
            string[] f=null;
            if(series==null){
                int start=offset+1;
                offset=packet.IndexOf('\n',start);
                f=packet.Substring(start,(offset<0?packet.Length:offset)-start).Split('|');
            }
            if(series!=null)item=series[i-1];
            else if(f.Length==5 && f[0].StartsWith("!",StringComparison.Ordinal)){
                int source;
                if(!int.TryParse(f[0].Substring(1),out source) || source<1 || source>items.Count)
                    throw new FormatException("Invalid timeline template");
                var original=items[source-1];
                item=new TimelineItem {Id=f[1],Pair=f[2],Kind=original.Kind,Start=long.Parse(f[3]),End=long.Parse(f[4]),
                    Icon=original.Icon,Mark=original.Mark,Label=original.Label,Order=i,Flags=original.Flags,Count=original.Count,
                    Pause=original.Pause,Key=original.Key,Target=original.Target};
                item.Hold=item.End-item.Start;
                binding="";
            }else{
                if(f.Length!=20 && f.Length!=21)continue;
                item=new TimelineItem { Id=f[0],Pair=f[1],Kind=f[2],Start=long.Parse(f[3]),End=long.Parse(f[4]),
                    Segment=int.Parse(f[5]),Last=int.Parse(f[6]),Mark=share(f[7]),Label=share(Decode(f[8])),Order=i,Flags=int.Parse(f[9]),Count=long.Parse(f[10]),Hold=long.Parse(f[11]),Pause=long.Parse(f[12]),Key=share(Decode(f[13])),Target=share(Decode(f[14])) };
                if(f.Length==21)item.Icon=share(f[20]);
                ReadPaths(item,f);ReadSignal(item,f[19]);
                binding=f[15];
            }
            if(Life && item.Kind=="comment")item.Kind="point";
            if(item.Boundary)Breaks.Add(item);
            TrackExtent(item);
            TimelineItem previous;
            int lane;
            if(binding.StartsWith("@") && int.TryParse(binding.Substring(1),out lane) && lane>=0 && lane<=4096)
                {item.Track=lane;item.Pinned=true;}
            else if(old.TryGetValue(binding==""?item.Id:binding,out previous)){
                item.AutoRow=previous.AutoRow;item.Pinned=previous.Pinned;
                if((item.Diamond && previous.Diamond) || (item.TimedKey && previous.TimedKey)){
                    item.AtomColumn=previous.AtomColumn;
                    if(item.Start==previous.Start)item.Dock=previous.Dock;
                }
                if(dropRow!=null && previous.Id==dropId){
                    item.AutoRow=dropRow;item.Pinned=true;item.AtomColumn=dropColumn;item.Dock=dropDock;
                }
                item.Track=autoRows.IndexOf(item.AutoRow);
                if(item.Paths.Count!=0 && previous.Paths.Count!=0 && OpenPaths.Contains(previous.Paths[0].Path))
                    OpenPaths.Add(item.Paths[0].Path);
            }else if(dropRow!=null && dropId==null && (item.Editable || item.Diamond) && item.Kind!="gap")
                {item.AutoRow=dropRow;item.Pinned=true;}
            items.Add(item);byId[item.Id]=item;
            if(item.Pair.Length!=0)byId[item.Pair]=item;
        }
        if(!Life && restore && !Partial)RestoreLayout(replay?h[129].Substring(1):h[129]);
        Rebuild(false);
        if(pageTime>=0){
            long ms=(long)pageTime;
            double x=Project(ms,false);
            if(pageTime>ms)x+=(pageTime-ms)*(Project(ms+1,false)-x);
            Scroll(x,TopOffset);
        }
        if(!Partial && (replay || !restore || h[129]==""))SaveLayout(h[129]);
        long seek=long.Parse(h[37]);if(seek>=0)surface.Seek(seek);
    }

    void ResizeSpan(string[] f){
        TimelineItem key,gap;
        long next,a,z,left,right,cursor;
        if(f.Length!=9 || f[0]!=Revision || !long.TryParse(f[1],out next) || next<=revision ||
           !byId.TryGetValue(f[2],out key) || !byId.TryGetValue(f[3],out gap) ||
           !long.TryParse(f[4],out a) || !long.TryParse(f[5],out z) ||
           !long.TryParse(f[6],out left) || !long.TryParse(f[7],out right) ||
           !long.TryParse(f[8],out cursor) || z<=a || right<=left || key.Kind!="key" || gap.Kind!="gap")return;
        revision=next;
        surface.Stop();CancelPreview();Waiting=false;surface.EndFrame();
        key.Start=a;key.End=z;key.Hold=z-a;
        gap.Start=left;gap.End=right;gap.Hold=right-left;gap.Label=gap.Hold+" ms";
        groupSelection.Clear();Selected=key;
        key.X=At(a,key.Segment);key.Right=At(z,key.Last);
        gap.X=At(left,gap.Segment);gap.Right=At(right,gap.Last);
        if(spans.Count!=0 || z-a<ShortLimit || right-left<ShortLimit || z-a>CompressionLimitMs || right-left>GapLimitMs){scaleDirty=true;LayoutTracks();}
        else {IndexGapExtents();surface.Refresh();}
        if(cursor>=0)surface.Seek(cursor);
    }

    bool Filter(TimelineItem b){
        return b.Kind=="disabled";
    }
    void Rebuild(bool tidy){
        scaleDirty=true;Lanes.Clear();Notes.Clear();Gaps.Clear();
        var free=new SortedSet<int>();
        var occupied=new SortedSet<Tuple<int,long,int>>();
        // Both lane allocation and row assignment need exactly the same stable order.
        List<TimelineItem> ordered=items;
        for(int i=1;i<items.Count;i++){
            var a=items[i-1];var b=items[i];
            if(a.Segment<b.Segment)continue;
            if(a.Segment==b.Segment){
                if(a.Start<b.Start)continue;
                if(a.Start==b.Start && (a.Slot || (!b.Slot && (a.Last>b.Last || (a.Last==b.Last && a.End>=b.End)))))continue;
            }
            ordered=items.OrderBy(x=>x.Segment).ThenBy(x=>x.Start).ThenByDescending(x=>x.Slot).ThenByDescending(x=>x.Slot?0:x.Last).ThenByDescending(x=>x.End).ToList();
            break;
        }
        long heldUntil=-1;
        int heldSegment=-1;
        foreach(var b in ordered){
            if(Filter(b))continue;
            if(heldSegment!=b.Segment){heldUntil=-1;heldSegment=b.Segment;}
            // 点击拆成按下、间隔和松开后，内部等待不再独立扩张全局刻度。
            b.InsideHold=b.Kind=="gap" && b.End>b.Start && b.End<=heldUntil;
            if(b.TimedKey)heldUntil=Math.Max(heldUntil,b.End);
            if(b.Kind=="gap"){b.Track=-1;Gaps.Add(b);continue;}
            if(b.Kind=="comment"){Notes.Add(b);continue;}
            while(occupied.Count!=0){
                var first=occupied.Min;
                if(first.Item1>b.Segment || (first.Item1==b.Segment&&first.Item2>b.Start))break;
                occupied.Remove(first);free.Add(first.Item3);
            }
            int preferred;
            if(tidy||b.Track<0||free.Contains(b.Track)==false && b.Track<Lanes.Count){
                preferred=free.Count>0?free.Min:Lanes.Count;
            }else preferred=b.Track;
            while(Lanes.Count<=preferred){free.Add(Lanes.Count);Lanes.Add(new List<TimelineItem>());}
            b.Track=preferred;free.Remove(preferred);
            Lanes[preferred].Add(b);
            occupied.Add(Tuple.Create(b.Last+(b.Dynamic?1:0),b.End,preferred));
        }
        while(Lanes.Count<1)Lanes.Add(new List<TimelineItem>());
        BuildRows(tidy,ordered);
        if(Selected!=null&&Filter(Selected))Selected=null;
        ResizePanel();LayoutTracks();
    }
    internal readonly List<TimelineItem> Breaks=new List<TimelineItem>();
    // Unknown durations separate editing segments without adding fictional time to the ruler.
    void TrackExtent(TimelineItem item){
        if(item.Display>0 || item.Mark=="random" || item.Mark=="randvar" || item.Paths.Count>0)extents.Add(item);
    }
    double DisplayDuration(){
        double end=total;
        foreach(var b in extents){
            if(b.Display>0)end=Math.Max(end,b.End);
            if(b.Mark=="random" || b.Mark=="randvar")end=Math.Max(end,b.Start+(double)b.High);
            if(CanExpand(b) && OpenPaths.Contains(b.Paths[0].Path))
                foreach(var path in b.Paths)end=Math.Max(end,b.Start+(double)b.Extra+(double)path.Duration*b.Cycles);
        }
        return end;
    }
    // Piecewise projection. A slot at a single timestamp has visual width but no execution time.
    internal const long GapLimitMs=300;
    const double GapFoldWidth=40;
    internal const long CompressionLimitMs=400;
    internal const long CompressionEdgeMs=150;
    internal const long CompressionMiddleMs=CompressionLimitMs-2*CompressionEdgeMs;
    internal const int AtomLabelStepMs=30;
    internal const double MinBlockWidth=30;
    const double ShortLimit=MinBlockWidth/MinZoom;
    // 固定列宽只参与坐标映射，不改变指令时长。
    struct SlotOffset {
        internal double Fixed;
        internal int Columns,ShortDuration;
        internal double Width {get{return Fixed+Columns*MinBlockWidth;}}
    }
    internal struct SpanMap {
        internal long Origin,Full;
        internal double A,Z;
        internal TimelineItem Gap;
        internal bool Proportional;
        internal double X,R,Minimum,CompressedWidth;
        internal int ShortDuration;
    }
    readonly List<SpanMap> spans=new List<SpanMap>();
    bool scaleDirty=true;
    readonly HashSet<long> expandedCuts=new HashSet<long>();
    readonly Dictionary<TimelineItem,SlotOffset> offsets=new Dictionary<TimelineItem,SlotOffset>();
    readonly Dictionary<long,int> atomSlots=new Dictionary<long,int>();
    internal readonly List<TimelineItem> Points=new List<TimelineItem>();
    internal void BuildScale(){
        if(scaleDirty){
            scaleDirty=false;
            IndexScale();
        }
        // Zoom only updates the sparse transform, never re-sorts event boundaries.
        double previous=0;
        double x=0;
        for(int i=0;i<spans.Count;i++){
            var s=spans[i];
            if(s.Gap!=null){
                // The marker stays fixed in DIPs. The two linear edges share the rest.
                s.Proportional=surface.MovingBlock || s.Gap==Selected || (s.Gap.Mark!="" && s.Origin>=s.Gap.BlockedStart);
                double edge=s.Proportional?0:(GapLimitMs-GapFoldWidth/scale)/2;
                s.A=s.Origin+edge;
                s.Z=s.Origin+s.Full-edge;
                s.CompressedWidth=s.Proportional?GapLimitMs*scale:GapFoldWidth;
            }
            s.X=x+(s.A-previous)*scale;
            s.R=s.X+SpanWidth(s);
            // 只补齐当前指令缺少的宽度，跨轨重叠的宽度不重复计算。
            if(s.ShortDuration>0 && s.ShortDuration*scale<MinBlockWidth){
                double start=s.Z-s.ShortDuration;
                double left=start==s.A?s.X:Project((long)start,true);
                s.R=Math.Max(s.R,left+MinBlockWidth);
            }
            spans[i]=s;
            previous=s.Z;
            x=s.R;
        }
    }
    // 分页只读视图仍依赖公共刻度反查下一页的时间范围。
    bool ExpandOnScale(TimelineItem b){
        return b.End>b.Start && b.End-b.Start<ShortLimit && !b.InsideHold &&
            (Partial || (!b.TimedKey && b.Kind!="gap"));
    }
    void IndexScale(){
        spans.Clear();offsets.Clear();atomSlots.Clear();Points.Clear();
        long mainStart=-1,mainEnd=-1;
        bool compress=false,slots=false,shortBlocks=false;
        foreach(var b in items){
            if(Filter(b))continue;
            if(b.End-b.Start>(b.Kind=="gap"?GapLimitMs:CompressionLimitMs))compress=true;
            if((b.Mark=="random" || b.Mark=="randvar") && (b.High>CompressionLimitMs || b.Low>CompressionLimitMs))compress=true;
            if(b.Mark=="main" && b.End>b.Start){
                mainStart=b.Start;mainEnd=b.End;
            }
            if(b.Start==b.End)slots=true;
            else if(ExpandOnScale(b))shortBlocks=true;
        }
        if(Partial)compress=false;
        if(!compress && !slots && !shortBlocks && mainStart<0)return;
        var points=new SortedDictionary<long,SlotOffset>();
        var longGaps=new Dictionary<long,TimelineItem>();
        // 同时刻按轨道分别排队，原子列只参与本轨布局。跨段或遇到边界块后重新计数。
        var columns=new Dictionary<TimelineRow,int>();
        long slotTime=-1;
        int slotSegment=-1;
        int slotBase=0;
        foreach(var b in items){
            if(Filter(b))continue;
            if(ExpandOnScale(b)){
                if(!points.ContainsKey(b.Start))points.Add(b.Start,new SlotOffset());
                SlotOffset end;
                points.TryGetValue(b.End,out end);
                int duration=(int)(b.End-b.Start);
                if(end.ShortDuration==0 || duration<end.ShortDuration)end.ShortDuration=duration;
                points[b.End]=end;
            }
            if((compress || mainStart>=0) && !b.InsideHold && !b.Diamond){
                if(b.Kind=="gap" && b.End-b.Start>GapLimitMs){
                    longGaps[b.Start]=b;
                    if((b.Mark=="random" || b.Mark=="randvar") && b.Low>0 && b.Low<b.High)
                        longGaps[b.Start+b.Low]=b;
                }
                if(!points.ContainsKey(b.Start))points.Add(b.Start,new SlotOffset());
                if(!points.ContainsKey(b.End))points.Add(b.End,new SlotOffset());
                if(b.Mark=="random" || b.Mark=="randvar"){
                    if(b.Low>0 && b.Low<b.High && !points.ContainsKey(b.Start+b.Low))
                        points.Add(b.Start+b.Low,new SlotOffset());
                    if(!points.ContainsKey(b.Start+b.High))
                        points.Add(b.Start+b.High,new SlotOffset());
                }
            }
            if(b.Start==b.End){
                SlotOffset width;
                points.TryGetValue(b.Start,out width);
                // 原子不能切开短按键的缩放区间，否则移动一颗原子会改变其他落点。
                if(b.Diamond)atomSlots.TryGetValue(b.Start,out width.Columns);
                if(b.Diamond && b.AutoRow!=null){
                    if(slotTime!=b.Start || slotSegment!=b.Segment){
                        slotTime=b.Start;slotSegment=b.Segment;slotBase=width.Columns;
                        columns.Clear();
                    }
                    int column;
                    columns.TryGetValue(b.AutoRow,out column);
                    // 手动跨轨靠右时保留列号。前面的原子移走后不留下空列。
                    if(b.AtomColumn>0){
                        b.AtomColumn=Math.Min(b.AtomColumn,width.Columns-slotBase);
                        column=Math.Max(column,b.AtomColumn);
                    }
                    columns[b.AutoRow]=column+1;
                    offsets[b]=new SlotOffset{Fixed=width.Fixed,Columns=slotBase+column};
                    // 每列只登记一次刻度。
                    if(slotBase+column>=width.Columns){
                        Points.Add(b);
                        atomSlots[b.Start]=slotBase+column+1;
                    }
                }else{
                    slotTime=-1;
                    offsets[b]=width;
                    if(b.Diamond){Points.Add(b);atomSlots[b.Start]=width.Columns+1;}
                    else{width.Fixed+=SlotWidth(b);points[b.Start]=width;}
                }
            }
        }
        long previous=0;
        foreach(var p in points){
            bool main=previous==mainStart && p.Key==mainEnd;
            TimelineItem gap;
            if(p.Key-previous>GapLimitMs && longGaps.TryGetValue(previous,out gap) && p.Key<=gap.End){
                spans.Add(new SpanMap{Origin=previous,Full=p.Key-previous,Gap=gap});
            }else if(main || (compress && p.Key-previous>CompressionLimitMs)){
                bool compressible=p.Key-previous>CompressionLimitMs && !expandedCuts.Contains(previous);
                // Keep 150 ms linear on each side and fold the middle into a 100 ms hatched band.
                long edge=compressible?CompressionEdgeMs:0;
                spans.Add(new SpanMap{A=previous+edge,Z=p.Key-edge,Origin=previous,Full=p.Key-previous,Minimum=main && !compressible?80:0,
                    CompressedWidth=compressible?CompressionMiddleMs:0});
            }else if(p.Value.ShortDuration>0)
                spans.Add(new SpanMap{A=previous,Z=p.Key,ShortDuration=p.Value.ShortDuration});
            if(p.Value.Fixed>0)
                spans.Add(new SpanMap{A=p.Key,Z=p.Key,Minimum=p.Value.Fixed});
            previous=p.Key;
        }
        if(expandedCuts.Count>0){
            var keep=new HashSet<long>();
            long start=0;
            foreach(var p in points){
                if(p.Key-start>CompressionLimitMs && expandedCuts.Contains(start))keep.Add(start);
                start=p.Key;
            }
            expandedCuts.IntersectWith(keep);
        }
    }
    double SpanWidth(SpanMap s){
        if(s.Gap!=null)return s.CompressedWidth;
        double linear=(s.Z-s.A)*scale;
        if(s.CompressedWidth<=0)return Math.Max(s.Minimum,linear);
        return Math.Max(s.Minimum,Math.Min(linear,s.CompressedWidth*scale));
    }
    bool WouldCompress(SpanMap s){
        return s.Gap==null && s.Full>CompressionLimitMs;
    }
    double SlotWidth(TimelineItem b){
        if(b.Mark=="waitStamp")return surface.TimestampWidth(Face(b));
        return b.Diamond || !b.Slot?MinBlockWidth:b.Mark=="main"?100:88;
    }
    internal int PointColumn(TimelineItem b){return offsets[b].Columns;}
    internal double At(long ms,int segment){return Project(ms,true);}
    internal double Project(long ms,bool after){
        int l=0,r=spans.Count;
        while(l<r){int i=(l+r)/2;if(spans[i].A<ms || (after && spans[i].A==ms))l=i+1;else r=i;}
        if(l==0)return ms*scale;
        var s=spans[l-1];
        if(ms>=s.Z)return s.R+(ms-s.Z)*scale;
        return s.X+(s.R-s.X)*(ms-s.A)/(s.Z-s.A);
    }
    internal double Inverse(double x){
        int l=0,r=spans.Count;
        while(l<r){int i=(l+r)/2;if(spans[i].X<=x)l=i+1;else r=i;}
        if(l==0)return x/scale;
        var s=spans[l-1];
        return x>=s.R?s.Z+(x-s.R)/scale:s.A+(x-s.X)*(s.Z-s.A)/(s.R-s.X);
    }
    internal bool FoldAt(double x,out SpanMap span,bool moving=false){
        int l=0,r=spans.Count;
        while(l<r){int i=(l+r)/2;if(spans[i].X<=x)l=i+1;else r=i;}
        span=l==0?default(SpanMap):spans[l-1];
        return span.Gap!=null && x<span.R && (!span.Proportional ||
            (moving && (span.Gap.Mark=="" || span.Origin<span.Gap.BlockedStart)));
    }
    internal bool InFoldMarker(double x,SpanMap span){
        return Math.Abs(x-(span.X+span.R)/2)<GapFoldWidth/2;
    }
    internal bool Compressed(long start,long end){
        int left=0,right=spans.Count;
        while(left<right){
            int middle=(left+right)/2;
            if(spans[middle].Z<=start)left=middle+1;
            else right=middle;
        }
        for(int i=left;i<spans.Count && spans[i].A<Math.Max(start+1,end);i++){
            var span=spans[i];
            if(IsCompressed(span))return true;
        }
        return false;
    }
    internal bool Compressed(TimelineItem b){
        return Compressed(b.Start,b.Mark=="random" || b.Mark=="randvar"?b.Start+b.High:b.End);
    }
    bool IsCompressed(SpanMap span){
        return span.CompressedWidth>0 && span.R-span.X<(span.Z-span.A)*scale;
    }
    internal IEnumerable<SpanMap> ScaleCuts(double from,double to){
        int l=0,r=spans.Count;
        while(l<r){int i=(l+r)/2;if(spans[i].R<from)l=i+1;else r=i;}
        for(;l<spans.Count && spans[l].X<to;l++){
            var s=spans[l];
            if(IsCompressed(s))yield return s;
        }
    }
    internal IEnumerable<SpanMap> FoldMarks(double from,double to){
        int l=0,r=spans.Count;
        while(l<r){int i=(l+r)/2;if(spans[i].R<from)l=i+1;else r=i;}
        for(;l<spans.Count && spans[l].X<to;l++){
            var s=spans[l];
            if(IsCompressed(s) || (expandedCuts.Contains(s.Origin) && WouldCompress(s)))yield return s;
        }
    }
    internal bool CutExpanded(SpanMap s){
        return s.Gap==null && expandedCuts.Contains(s.Origin);
    }
    internal bool ToggleCut(long origin){
        if(Partial || origin<0)return false;
        int segment;
        long time=Time(Left,out segment);
        if(!expandedCuts.Add(origin))expandedCuts.Remove(origin);
        scaleDirty=true;
        LayoutTracks();
        Scroll(At(time,segment),TopOffset);
        return true;
    }
    internal int SegmentAt(long time){
        int l=0,r=Breaks.Count;
        while(l<r){int mid=(l+r)/2;if(Breaks[mid].End<=time)l=mid+1;else r=mid;}
        return l==0?0:Breaks[l-1].Segment+1;
    }
    internal long TimestampOrigin(int segment){
        return segment>0 && segment<=Breaks.Count && Breaks[segment-1].Mark=="waitStamp" ? Breaks[segment-1].End : -1;
    }
    internal long Time(double x,out int segment){
        double t=Inverse(x);
        long ms=t>=long.MaxValue?long.MaxValue:Math.Max(0,(long)Math.Round(t));
        segment=SegmentAt(ms);
        return ms;
    }
    internal double GapRight(TimelineItem gap){
        // Do not include the following command's slot in a range or its drag handle.
        return gap.Mark=="random" || gap.Mark=="randvar"?Math.Max(gap.Right,Project(gap.Start+gap.High,false)):gap.Right;
    }
    void IndexGapExtents(){
        gapMaxRight.Clear();
        double right=0;
        foreach(var gap in Gaps){
            right=Math.Max(right,GapRight(gap));
            gapMaxRight.Add(right);
        }
    }
    internal int FirstRulerGap(double left){
        int low=0,high=gapMaxRight.Count;
        while(low<high){
            int mid=(low+high)/2;
            if(gapMaxRight[mid]<left)low=mid+1;
            else high=mid;
        }
        return low;
    }
    internal void LayoutTracks(){
        if(busy||surface==null)return;
        busy=true;
        try{
            double w=Math.Max(1,surface.ActualWidth-Labels);
            double duration=DisplayDuration();
            double tail=Breaks.Count>0 && Breaks[Breaks.Count-1].End>=duration?88:0;
            scaledGap=SelectedGapForScale();
            BuildScale();
            DurationWidth=Project(duration>=long.MaxValue?long.MaxValue:(long)duration,true)+tail;
            foreach(var b in items){
                if(b.Start==b.End && !Filter(b)){
                    b.X=offsets[b].Width+Project(b.Start,false);
                    b.Right=b.X+SlotWidth(b);
                }else{
                    b.X=At(b.Start,b.Segment);
                    b.Right=b.End>b.Start?Project(b.End,false):b.X;
                    // 短按键和拆分后的等待仅补足自身宽度，不扩张公共刻度。
                    if(b.TimedKey && (b.End-b.Start)*scale<=MinBlockWidth)b.Right=b.X+MinBlockWidth;
                    else if(b.TimedKey || b.Kind=="gap")b.Right=Math.Max(b.Right,b.X+MinBlockWidth);
                    if(b.TimedKey && b.AtomColumn>0 && b.Compact){
                        int count;
                        if(atomSlots.TryGetValue(b.Start,out count)){
                            b.AtomColumn=Math.Min(b.AtomColumn,count+1);
                            b.X+=(b.AtomColumn-1)*MinBlockWidth;
                            b.Right=b.X+MinBlockWidth;
                        }else b.AtomColumn=0;
                    }
                }
            }
            // 原子与其他轨道并行。仅同轨发生碰撞时顺排，保持每条指令的宽度。
            foreach(var row in autoRows){
                double edge=0;
                foreach(var b in row.Blocks){
                    if(b.Dock.Columns!=0 && b.DrawAsAtom){
                        double x=At(b.Dock.Anchor,b.Segment)+b.Dock.Columns*MinBlockWidth;
                        // 放大到参考按键超过一列后，沿用真实起止刻度。
                        if(Math.Abs((b.Start-b.Dock.Anchor)*scale)<=Math.Abs(b.Dock.Columns)*MinBlockWidth){
                            b.X=Math.Max(0,x);b.Right=b.X+MinBlockWidth;
                        }
                    }
                    if(b.X<edge){b.Right+=edge-b.X;b.X=edge;}
                    edge=b.Right;
                }
                DurationWidth=Math.Max(DurationWidth,edge);
            }
            for(int i=1;i<Points.Count;i++){
                if(Points[i-1].X<=Points[i].X)continue;
                Points.Sort((a,b)=>a.X.CompareTo(b.X));
                break;
            }
            IndexGapExtents();
            if(Partial && pageTotal>0)DurationWidth=Math.Max(DurationWidth,Project(pageTotal,true));
            horizontal.Maximum=DurationWidth<=w?0:DurationWidth-w+80;
            horizontal.ViewportSize=w;horizontal.SmallChange=32;horizontal.LargeChange=w*.9;
            double height=Math.Max(1,surface.ActualHeight-Header);
            vertical.Maximum=Math.Max(0,Lanes.Count*Lane-height);
            vertical.Visibility=Scrollable?Visibility.Visible:Visibility.Collapsed;
            vertical.Margin=new Thickness(0,Header,0,0);vertical.ViewportSize=height;
            vertical.SmallChange=Lane;vertical.LargeChange=height;
            zoomSlider.Value=100*scale;
        }finally{busy=false;}
        surface.Refresh();
    }
    internal void ZoomBy(double factor,double focus){
        double x=Left+focus;
        int segment;long ms=Time(x,out segment);
        // 同刻多列反算得到同一个时刻，缩放时还要保留指针在列内的位置。
        double start=Project(ms,false),end=At(ms,segment);
        double fraction=end>start?Math.Max(0,Math.Min(1,(x-start)/(end-start))):1;
        scale=Math.Max(MinZoom,Math.Min(MaxZoom,scale*factor));LayoutTracks();
        double anchor=At(ms,segment);
        if(fraction<1)anchor-=(anchor-Project(ms,false))*(1-fraction);
        Scroll(anchor-focus,TopOffset);
    }
    bool extendedForDrag;
    internal void EndDragScroll(){
        if(!extendedForDrag)return;
        extendedForDrag=false;
        LayoutTracks();
    }
    internal void DragScroll(double dx){
        if(dx>0 && Left+dx>horizontal.Maximum){
            extendedForDrag=true;
            horizontal.Maximum=Left+dx;
        }
        Scroll(Left+dx,TopOffset);
    }
    internal void Scroll(double x,double y){
        horizontal.Value=Math.Max(0,Math.Min(horizontal.Maximum,x));
        vertical.Value=Math.Max(0,Math.Min(vertical.Maximum,y));
    }
    internal void Reveal(double x,int lane){
        double w=surface.ActualWidth-Labels,h=surface.ActualHeight-Header;
        double y=TopOffset;
        if(lane>=0&&(lane*Lane<y||(lane+1)*Lane>y+h))y=lane*Lane-h/2;
        Scroll(x<Left||x>=Left+w?x-w/3:Left,y);
    }
    // Selection changes only the mapping inside a gap. Both endpoints stay fixed.
    TimelineItem scaledGap;
    void RefreshSelection(){
        if(scaledGap!=SelectedGapForScale())LayoutTracks();
        else surface.Refresh();
    }
    TimelineItem SelectedGapForScale(){
        return Selected!=null && Selected.Kind=="gap" && Selected.End-Selected.Start>GapLimitMs?Selected:null;
    }
    void SelectTree(string[] ids){
        if(ids[0]!=Revision)return;
        groupSelection.Clear();Selected=null;
        bool multiple=ids.Length>1 && ids[1]=="+";
        foreach(string id in ids.Skip(1)){
            TimelineItem b;
            if(!byId.TryGetValue(id,out b) || Filter(b) || (b.Kind!="gap" && b.Kind!="comment" && b.Track<0))continue;
            if(Selected==null){
                Selected=b;
                revealing=true;
                try{Reveal(b.Pair==id?b.Right:b.X,b.Track);}
                finally{revealing=false;}
            }
            if(!multiple)break;
            if(b.Kind!="gap")groupSelection.Add(b.Id);
        }
        RefreshSelection();
    }
    internal void Pick(TimelineItem b,int count,bool preserve=false){
        if(b!=null)surface.ClearRange();
        if(preserve && groupSelection.Count>1){Selected=b;PublishSelection();return;}
        if(!preserve)groupSelection.Clear();
        Selected=b;RefreshSelection();
        send(Revision+","+(b==null?",":b.Id+","+b.Pair)+","+count);
    }
    internal string Face(TimelineItem b){
        if(!Life || b.Mark=="main")return b.Label;
        return b.Label+" · "+(b.Id.StartsWith("pre")?Word(22):Word(23));
    }
    internal bool InBlockedGap(long time,int segment){
        for(int i=0;i<Gaps.Count;i++){
            var gap=Gaps[i];
            if(gap.Segment!=segment)continue;
            if(gap.Mark!="variable" && gap.Mark!="randvar" && gap.Mark!="random")continue;
            long end=gap.Mark=="random" || gap.Mark=="randvar"?Math.Max(gap.End,gap.Start+gap.High):gap.End;
            if(time>gap.BlockedStart && time<end)return true;
        }
        return false;
    }
    internal string Describe(TimelineItem b){
        string msg=b.Mark=="open"?Word(15):b.Mark=="repeat"?Word(16):b.Mark=="up"?Word(17):
            b.Dynamic||b.Mark=="uncertain"?Word(18):(b.End-b.Start)+" ms";
        long origin=TimestampOrigin(b.Segment);
        if(b.Diamond){
            string tag=b.Mark=="open" || b.Mark=="repeat" || b.Mark=="up"?(" \u00B7 "+msg):"";
            return Face(b)+tag+" \u00B7 "+(origin>=0 ? "+"+(b.Start-origin) : b.Start.ToString())+" ms";
        }
        if(IsLifecycleMain(b))return Word(0)+" · "+T(44)+" · "+(b.End-b.Start)+" ms";
        if(b.Mark=="fixedWait" || b.Mark=="display")return Face(b);
        if(b.Mark=="random")return b.Low+"–"+b.High+" ms";
        if(b.Mark=="randvar" || b.Mark=="variable")return b.Label;
        if(b.Mark=="call")msg+=" · "+P(18)+" ×"+b.Cycles;
        if(b.Retry>=0)msg+=" · "+P(6)+" "+b.Retry+" ms";
        if(b.Timeout>=0 && b.Mark!="wait")msg+=" · "+P(7)+" "+(b.Timeout==0?"∞":b.Timeout+" ms");
        return Face(b)+" · "+msg+(origin>=0 ? " · +"+(b.Start-origin)+" ms" : "");
    }
}

internal sealed partial class TimelineItem
{
    internal string Id,Pair,Mark,Label,Icon;
    // 紧凑庝列仅坫普通按键与间隔，丝增加逝条图标传输。
    internal string IconKey {get{return Icon??(Kind=="gap"?"Icon1":Kind=="key"?"Icon2":null);}}
    // Protocol names stay at the boundary. Store only one byte per command kind.
    static readonly string[] KindNames={"unknown","gap","key","mouse","joy","axis","motion","wheel",
        "comment","disabled","point","branch","container","search","wait"};
    byte kindCode;
    internal string Kind {
        get{return KindNames[kindCode];}
        set{kindCode=(byte)Math.Max(0,Array.IndexOf(KindNames,value));}
    }
    internal long Start,End,Count,Hold,Pause;
    internal string Key,Target;
    internal TimelineRow AutoRow;
    internal bool Pinned,InsideHold;
    internal TimelineDock Dock;
    internal int AtomColumn;
    internal int Flags;
    internal bool Editable {get{return (Flags&1)!=0;}}
    internal bool LowVar {get{return (Flags&128)!=0;}}
    internal bool HighVar {get{return (Flags&256)!=0;}}
    internal long BlockedStart {get{return Mark=="random" || (Mark=="randvar" && !LowVar && HighVar)?Start+Low:Start;}}
    internal int Segment,Last,Order,Track=-1;
    internal double X,Right;
    internal bool Compact {get{return Right-X<=TimelineHost.MinBlockWidth+.00001;}}
    internal bool DrawAsAtom {get{return Diamond || (Compact && TimedKey);}}
    internal bool Boundary {get{return Kind=="unknown"||Kind=="search"||Kind=="branch"||(Flags&8)!=0;}}
    internal bool Dynamic {get{return Boundary;}}
    internal bool TimedKey {get{return End>Start && Key!="" && (Kind=="key" || Kind=="joy" || Kind=="mouse");}}
    internal bool Diamond {
        get {
            return Start==End && Display==0 && Mark!="axis" && Mark!="main" && Paths.Count==0 && !Dynamic
                && (Kind=="point" || Kind=="motion" || Kind=="wheel" || Kind=="key" || Kind=="mouse" || Kind=="joy" || Kind=="wait");
        }
    }
    internal bool Slot {get{return Start==End && (Diamond || Dynamic || Mark=="main" || Paths.Count>0);}}
    internal long Low,High,Extra,Cycles,Retry=-1,Timeout=-1;
    internal int Choice;
    internal long[] Lengths;
    // Leaf events have no branch metadata. Only allocate writable lists for containers.
    static readonly Tuple<long,long>[] noPauses=new Tuple<long,long>[0];
    static readonly TimelinePath[] noPaths=new TimelinePath[0];
    internal IList<Tuple<long,long>> Pauses=noPauses;
    internal IList<TimelinePath> Paths=noPaths;
}
