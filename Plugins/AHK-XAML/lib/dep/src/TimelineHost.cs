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
    // 隐藏时间轴时释放整份投影，仅在当前编辑器的容器中保留视口。
    static readonly DependencyProperty SavedViewProperty=DependencyProperty.RegisterAttached(
        "SavedView",typeof(Tuple<LeftAnchor,double>),typeof(TimelineHost));

    internal static void Dispatch(Border slot, string command, string value, Action<string,Action<ImageSource>> requestIcon, Action<string> send)
    {
        var host = slot.Child as TimelineHost;
        if(host!=null && host.branchViews.Count!=0){
            if(command=="TL_BRANCH"){host.BranchCommand(value);return;}
            if(command=="TL_CUT")host.ShareBranchCut(host,value);
            if(command=="TL_LOADING")foreach(var child in host.branchViews.Values)child.surface.Stop();
            if(command=="TL_KEY" || command=="TL_CANCEL" || command=="TL_SELECT"){
                foreach(var child in host.branchViews.Values)
                    Dispatch(child.slot,command,value,requestIcon,child.send);
            }
        }
        if (command == "TL_DISPOSE")
        {
            if (host != null) {
                slot.SetValue(SavedViewProperty,Tuple.Create(host.viewport,host.scale));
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
            var branches=command=="TL_RESET"?ExtractBranches(ref value):null;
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
            if(host==null){
                host=new TimelineHost(slot,header,requestIcon,send);
                var saved=slot.GetValue(SavedViewProperty) as Tuple<LeftAnchor,double>;
                if(saved!=null){
                    host.viewport=saved.Item1;
                    host.scale=saved.Item2;
                    slot.ClearValue(SavedViewProperty);
                }
                slot.Child=host;
            }
            bool page=command=="TL_PAGE";
            if(page && (!host.Partial || host.Revision!=header[0] || host.pageTotal==0))return;
            if(!page && long.Parse(header[0])>=host.revision)host.branchPackets=branches;
            host.LoadProjection(value, header, command!="TL_RESET",page,series);
        }
        else if(host!=null && command=="TL_SPAN")host.ResizeSpan(value.Split('|'));
        else if (host!=null && command=="TL_RESULT") host.Result(value);
        else if (host!=null && command=="TL_DONE" && value==host.Revision){
            host.Waiting=false;
            if(!host.surface.WheelPending)host.surface.ClearWheel();
            host.surface.EndFrame();
        }
        else if (host!=null && command=="TL_CUT") host.MarkCut(value);
        else if (host!=null && command=="TL_KEY_PICKED") host.KeyPicked(value);
        else if (host!=null && command=="TL_KEY") host.Shortcut(value);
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
    internal readonly List<TimelineItem> Gaps = new List<TimelineItem>();
    readonly List<double> gapMaxRight=new List<double>();
    long revision, total, pageTotal;
    double requestedHeight, scale = 1;
    bool busy;
    internal double Zoom { get { return scale; } }
    internal double Left { get { return horizontal.Value; } }
    internal double TopOffset { get { return vertical.Value; } }
    internal double DurationWidth { get; private set; }
    internal bool Scrollable {get{return vertical.Maximum>0.5;}}
    internal const int TickHeight=22;
    internal double Header { get { return TickHeight; } }
    internal const double Labels = 78, Lane = 30;
    internal string Word(int n) { return words[n]; }
    internal TimelineItem Selected;
    internal string Revision { get { return revision.ToString(CultureInfo.InvariantCulture); } }

    static string Decode(string s) { return s.Replace("%26","&").Replace("%7C","|").Replace("%3A",":").Replace("%25","%"); }
    static string DecodeTreeText(string value){
        return Decode(value.Replace("%0D","\r").Replace("%0A","\n"));
    }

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
            bar.Width=Math.Max(624,toolbar.ActualWidth-12);
        };
        toolbar.SetResourceReference(Border.BackgroundProperty,"TitleBarColor");
        projectionBar=bar;Add(toolbar,1);
        TrackTools(bar,h);
        var zoom=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};
        zoom.Children.Add(FoldTool("\uE738",S(34)+" −",delegate{ ZoomBy(.8); }));
        zoomSlider.ToolTip=S(34)+"  ·  Ctrl + "+S(49);
        System.Windows.Automation.AutomationProperties.SetName(zoomSlider,S(34));
        zoomSlider.ValueChanged+=delegate{
            if(!busy && surface!=null)ZoomBy(zoomSlider.Value/(100*scale));
        };
        zoom.Children.Add(zoomSlider);
        zoom.Children.Add(FoldTool("\uE710",S(34)+" +",delegate{ ZoomBy(1.25); }));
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
        horizontal.PreviewMouseWheel+=delegate(object sender,MouseWheelEventArgs e){
            if(Keyboard.Modifiers!=ModifierKeys.None)return;
            ScrollHorizontal(e.Delta);
            e.Handled=true;
        };
        horizontal.ValueChanged+=delegate{
            if(busy || restoringLeft)return;
            // 仅用户调整横向滚动条时更新基准，编辑和缩放始终复用该时刻。
            viewport=CaptureLeft();
            surface.Refresh();
            if(Partial && pageTotal>0 && !TimelineBusy){
                long from=(long)Inverse(Left), to=(long)Inverse(Left+surface.ActualWidth-Labels);
                if(items.Count==0 || from<items[0].Start || Math.Min(pageTotal,to)>total)
                    send("P,"+Revision+","+from+","+to);
            }
        };
        vertical.ValueChanged+=delegate{if(!busy)surface.Refresh();};
        surface.SizeChanged+=delegate{LayoutTracks();};
        Loaded+=delegate{ DetachOwner();owner=Window.GetWindow(this);if(owner!=null){owner.SizeChanged+=WindowSize;owner.Deactivated+=Deactivate;owner.Closed+=OwnerClosed;}ResizePanel(); };
        Unloaded+=delegate{ DetachOwner();surface.ClearWheel();surface.Stop(); };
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
        if(IsBranch){Height=Header+Lane;return;}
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
        CloseBranches();
        surface.Stop();
        Waiting=false;
        foreach(var r in autoRows)r.Blocks.Clear();
        groupSelection.Clear();cutItems.Clear();
        spans.Clear();blockedSeams.Clear();offsets.Clear();atomSlots.Clear();expandedCuts.Clear();scaleDirty=true;
        items.Clear();extents.Clear();byId.Clear();Breaks.Clear();Gaps.Clear();gapMaxRight.Clear();Lanes.Clear();Selected=null;
        surface.ClearLayers();
    }
    internal bool Partial;
    internal bool TimelineBusy {get{return Partial && (surface.IsMouseCaptured || surface.WheelPending || Waiting);}}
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
            if((f.Length!=10 && f.Length!=11) || f[0].Length!=1 || "DGCU".IndexOf(f[0][0])<0 ||
               !long.TryParse(f[2],out ms) || ms<0 || !int.TryParse(f[3],out flags) ||
               !long.TryParse(f[7],out n) || !long.TryParse(f[8],out pause) || !long.TryParse(f[9],out hold))return false;
            actions[i]=f[0][0];keys[i]=f[1];
            if((actions[i]=='U'||actions[i]=='D') && ms!=0)return false;
            samples[i]=new TimelineItem {Kind=actions[i]=='G'?"gap":"key",Mark="",End=ms,Flags=flags,
                Label=Decode(f[4]),Key=Decode(f[5]),Target=Decode(f[6]),Count=n,Pause=pause,Hold=hold,
                TreeText=f.Length==11?DecodeTreeText(f[10]):null};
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
                Label=sample.Label,TreeText=sample.TreeText,Key=sample.Key,Target=sample.Target,Count=sample.Count,Pause=sample.Pause,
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
        Partial=partial;projectionBar.IsEnabled=!partial;
        revision=next;IsEnabled=true;
        var old=new Dictionary<string,TimelineItem>(byId);
        string openId=inlineId;
        TimelineItem openItem=null;
        if(openId!=null)old.TryGetValue(openId,out openItem);
        var focusedBranch=branchViews.Count==0?null:branchViews.Values.FirstOrDefault(c=>c.surface.IsKeyboardFocused);
        int focusedIndex=focusedBranch==null || openItem==null?-1:openItem.Paths.IndexOf(focusedBranch.branchPath);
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
                    Icon=original.Icon,Mark=original.Mark,Label=original.Label,TreeText=original.TreeText,Order=i,Flags=original.Flags,Count=original.Count,
                    Pause=original.Pause,Key=original.Key,Target=original.Target};
                item.Hold=item.Count>1?original.Hold:item.End-item.Start;
                binding="";
            }else{
                if(f.Length<20 || f.Length>22)continue;
                item=new TimelineItem { Id=f[0],Pair=f[1],Kind=f[2],Start=long.Parse(f[3]),End=long.Parse(f[4]),
                    Segment=int.Parse(f[5]),Last=int.Parse(f[6]),Mark=share(f[7]),Label=share(Decode(f[8])),Order=i,Flags=int.Parse(f[9]),Count=long.Parse(f[10]),Hold=long.Parse(f[11]),Pause=long.Parse(f[12]),Key=share(Decode(f[13])),Target=share(Decode(f[14])) };
                if(f.Length>=21)item.Icon=share(f[20]);
                if(f.Length==22)item.TreeText=share(DecodeTreeText(f[21]));
                ReadPaths(item,f);ReadSignal(item,f[19]);
                binding=f[15];
            }
            if(item.Boundary)Breaks.Add(item);
            TrackExtent(item);
            TimelineItem previous;
            int lane;
            if(binding.StartsWith("@") && int.TryParse(binding.Substring(1),out lane) && lane>=0 && lane<=4096)
                {item.PasteLane=lane;item.Pinned=true;}
            else if(old.TryGetValue(binding==""?item.Id:binding,out previous)){
                if(InlineOpen(previous))openId=item.Id;
                item.AutoRow=previous.AutoRow;item.Pinned=previous.Pinned;
                if((item.Diamond && previous.Diamond) || (item.TimedKey && previous.TimedKey)){
                    item.AtomColumn=previous.AtomColumn;
                    if(item.Start==previous.Start)item.Dock=previous.Dock;
                }
                if(dropRow!=null && previous.Id==dropId){
                    item.AutoRow=dropRow;item.Pinned=true;item.AtomColumn=dropColumn;item.Dock=dropDock;
                }
                TimelineRow destination;
                if(groupDrops.TryGetValue(previous.Id,out destination)){
                    item.AutoRow=destination;item.Pinned=true;
                }
                item.Track=autoRows.IndexOf(item.AutoRow);
                if(!item.IsInlineOwner && !previous.IsInlineOwner && item.Paths.Count!=0 && Expanded(previous))
                    OpenPaths.Add(item.Paths[0].Path);
            }else if(dropRow!=null && dropId==null && (item.Editable || item.Diamond) && item.Kind!="gap")
                {item.AutoRow=dropRow;item.Pinned=true;}
            items.Add(item);byId[item.Id]=item;
            if(item.Pair.Length!=0)byId[item.Pair]=item;
        }
        foreach(string entry in h[157].Split(';')){
            var parts=entry.Split(':');
            TimelineItem repeated;
            long hold,pause;
            if(parts.Length==3 && byId.TryGetValue(parts[0],out repeated) && repeated.Count>1 &&
               long.TryParse(parts[1],out hold) && long.TryParse(parts[2],out pause) && hold>=0 && pause>=0 && hold+pause>0){
                repeated.BaseHold=hold;repeated.BasePause=pause;
            }
        }
        foreach(string entry in h[158].Split(';')){
            var parts=entry.Split(':');
            TimelineItem paired;
            int stop;
            if(parts.Length==2 && byId.TryGetValue(parts[0],out paired) && int.TryParse(parts[1],out stop))
                paired.ReleaseOrder=stop;
        }
        if(!Life && restore && !Partial && !IsBranch)RestoreLayout(replay?h[129].Substring(1):h[129]);
        // 撤销会重建树节点。仅在原位置仍是同一条指令时恢复临时行，无需保存展开状态。
        if(openItem!=null){
            TimelineItem restored;
            if(replay)
                restored=items.FirstOrDefault(b=>b.Mark==openItem.Mark && b.Label==openItem.Label &&
                    b.Paths.Count>0 && b.Paths[0].Path==openItem.Paths[0].Path);
            else byId.TryGetValue(openId,out restored);
            openId=restored!=null && restored.Mark==openItem.Mark && restored.Paths.Count>0 &&
                restored.Paths[0].OwnerSerial==openItem.Paths[0].OwnerSerial?restored.Id:null;
        }
        calls.IsEnabled=!IsBranch && items.Any(b=>b.IsMacroCall && CanExpand(b));
        RestoreInline(openId);
        Rebuild(false);
        if(openItem!=null || openId!=null)send("O,"+Revision+","+(inlineId??""));
        RestoreBranchFocus(focusedBranch,focusedIndex);
        if(!Partial && (replay || !restore || h[129]==""))SaveLayout(h[129]);
        long seek=long.Parse(h[37]);if(seek>=0)surface.Seek(seek);
    }

    void ResizeSpan(string[] f){
        TimelineItem key,gap=null;
        long next,a,z,left,right,cursor;
        if((f.Length!=9 && f.Length!=11) || f[0]!=Revision || !long.TryParse(f[1],out next) || next<=revision ||
           !byId.TryGetValue(f[2],out key) || (f[3]!="" && !byId.TryGetValue(f[3],out gap)) ||
           !long.TryParse(f[4],out a) || !long.TryParse(f[5],out z) ||
           !long.TryParse(f[6],out left) || !long.TryParse(f[7],out right) ||
           !long.TryParse(f[8],out cursor) || z<=a || key.Kind!="key" || (gap==null?!Partial:right<left || gap.Kind!="gap"))return;
        revision=next;cutItems.Clear();
        surface.Stop();CancelPreview();Waiting=false;surface.EndFrame();
        long shift=gap==null?z-key.End:0;
        key.Start=a;key.End=z;key.Hold=z-a;
        if(f.Length==11)key.TreeText=DecodeTreeText(f[9]);
        if(gap!=null){
            gap.Start=left;gap.End=right;gap.Hold=right-left;gap.Label=gap.Hold+" ms";
            if(f.Length==11)gap.TreeText=DecodeTreeText(f[10]);
            gap.X=At(left,gap.Segment);gap.Right=At(right,gap.Last);
        }
        groupSelection.Clear();Selected=key;
        key.X=At(a,key.Segment);key.Right=At(z,key.Last);
        if(shift!=0){
            foreach(var b in items){
                if(b.Order>key.Order){b.Start+=shift;b.End+=shift;}
                else if(b.Pair!="" && b.Start<=a && b.End>=z-shift && b.Order<key.Order)b.End+=shift;
            }
            total+=shift;
            Rebuild(false);
        }else if(spans.Count!=0 || z-a<ShortLimit || right-left<ShortLimit || z-a>CompressionLimitMs || right-left>CompressionLimitMs){scaleDirty=true;LayoutTracks();}
        else {IndexGapExtents();surface.Refresh();}
        if(cursor>=0)surface.Seek(cursor);
        surface.ResumeWheel();
    }

    bool Filter(TimelineItem b){
        return b.Kind=="disabled";
    }
    // 特殊原子占用独立指令轨，跨轨共享禁止落点的区间，不能借作普通间隔。
    internal readonly List<TimelineItem> Barriers=new List<TimelineItem>();
    readonly List<TimelineItem> timestamps=new List<TimelineItem>();
    readonly HashSet<long> barrierEdges=new HashSet<long>();
    void Rebuild(bool tidy){
        scaleDirty=true;Lanes.Clear();Gaps.Clear();
        Barriers.Clear();timestamps.Clear();barrierEdges.Clear();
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
            if(b.IsBarrier){
                Barriers.Add(b);
                barrierEdges.Add(b.Start);barrierEdges.Add(b.End);
                if(b.Mark=="waitStamp")timestamps.Add(b);
            }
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
        if(IsBranch)FlattenBranch(ordered);
        else BuildRows(tidy,ordered);
        if(Selected!=null&&Filter(Selected))Selected=null;
        ResizePanel();LayoutTracks();
    }
    internal readonly List<TimelineItem> Breaks=new List<TimelineItem>();
    // Unknown durations separate editing segments without adding fictional time to the ruler.
    void TrackExtent(TimelineItem item){
        if(item.Mark=="random" || item.Mark=="randvar" || item.Paths.Count>0)extents.Add(item);
    }
    double DisplayDuration(){
        double end=total;
        foreach(var b in extents){
            if(b.Mark=="random" || b.Mark=="randvar")end=Math.Max(end,b.Start+(double)b.High);
            if(!b.IsInlineOwner && CanExpand(b) && Expanded(b))
                foreach(var path in b.Paths)end=Math.Max(end,b.Start+(double)b.Extra+(double)path.Duration*b.Cycles);
        }
        return end;
    }
    // Piecewise projection. A slot at a single timestamp has visual width but no execution time.
    internal const long CompressionLimitMs=400;
    internal const long CompressionEdgeMs=150;
    internal const long CompressionMiddleMs=CompressionLimitMs-2*CompressionEdgeMs;
    internal const double MinBlockWidth=30;
    const double ShortLimit=MinBlockWidth/MinZoom;
    // 固定列宽只参与坐标映射，不改变指令时长。
    struct SlotOffset {
        internal double Fixed,Inset;
        internal int Columns,ShortDuration;
        internal double Width {get{return Fixed+Columns*MinBlockWidth-Inset;}}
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
    readonly List<int> blockedSeams=new List<int>();
    bool scaleDirty=true;
    long firstCentered=long.MaxValue;
    double leadingSpace;
    readonly HashSet<long> expandedCuts=new HashSet<long>();
    readonly Dictionary<TimelineItem,SlotOffset> offsets=new Dictionary<TimelineItem,SlotOffset>();
    readonly Dictionary<long,int> atomSlots=new Dictionary<long,int>();
    internal void BuildScale(){
        if(scaleDirty){
            scaleDirty=false;
            IndexScale();
        }
        // Zoom only updates the sparse transform, never re-sorts event boundaries.
        // 0 ms 附近的菱形也要完整显示，留白不计入宏时长。
        leadingSpace=Math.Max(0,MinBlockWidth/2-firstCentered*scale);
        double previous=0;
        double x=leadingSpace;
        for(int i=0;i<spans.Count;i++){
            var s=spans[i];
            if(s.Gap!=null){
                // 仅拖入间隔标尺时临时等比定位，整段显示宽度不变。
                s.Proportional=s.Gap==surface.DraggedOverGap;
                long edge=s.Proportional?0:CompressionEdgeMs;
                s.A=s.Origin+edge;
                s.Z=s.Origin+s.Full-edge;
                s.CompressedWidth=s.Proportional?CompressionLimitMs:CompressionMiddleMs;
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
        // 临时等比刻度不改变间隔两端的位置。按新的映射还原左端时刻会把标尺从指针下移走。
        if(surface.DraggedOverGap==null)RestoreLeft(viewport);
    }
    // 分页只读视图仍依赖公共刻度反查下一页的时间范围。
    bool ExpandOnScale(TimelineItem b){
        return b.End>b.Start && b.End-b.Start<ShortLimit && !b.InsideHold &&
            (Partial || (!b.TimedKey && b.Kind!="gap"));
    }
    // 同时刻的原子共用一段零时长映射。首轨占整格，其他轨道的两端只占半格。
    void IndexAtoms(List<TimelineItem> run,Dictionary<TimelineRow,int> columns,SortedDictionary<long,SlotOffset> points){
        if(run.Count==0)return;
        long time=run[0].Start;
        SlotOffset width;
        points.TryGetValue(time,out width);
        int count=0,topFirst=-1,topLast=-1;
        foreach(var b in run){
            int column=0;
            if(b.AutoRow!=null)columns.TryGetValue(b.AutoRow,out column);
            // 旧布局可能用相对锚点标记右邻列。只迁移同一时刻的列，不把显示偏移当作等待。
            int manual=b.AtomColumn;
            if(b.Dock.Anchor==time && b.Dock.Columns>0)manual=Math.Max(manual,b.Dock.Columns);
            b.AtomColumn=Math.Min(manual,count);
            column=Math.Max(column,b.AtomColumn);
            if(b.AutoRow!=null)columns[b.AutoRow]=column+1;
            if(b.Track==0){
                if(topFirst<0)topFirst=column;
                topLast=column;
            }
            count=Math.Max(count,column+1);
            offsets[b]=new SlotOffset{Fixed=width.Fixed,Columns=column};
        }
        // A 边界前、B 边界后的原子都要预留完整列，禁止居中覆盖特殊原子。
        bool atBarrier=barrierEdges.Contains(time);
        double inset=topFirst==0 || atBarrier?0:MinBlockWidth/2;
        if(inset>0){
            // 单个下轨原子可手动对准边界的左尖、中心或右尖，不增加公共宽度。
            double shift=run.Count==1 && run[0].Dock.Columns==0 && run[0].Dock.Alignment!=0
                ?run[0].Dock.Inset:inset;
            if(shift>0)firstCentered=Math.Min(firstCentered,time);
            foreach(var b in run){
                var slot=offsets[b];slot.Inset=shift;offsets[b]=slot;
            }
        }
        double extra=count*MinBlockWidth-inset-(atBarrier || topLast==count-1?0:MinBlockWidth/2);
        if(extra>0){
            width.Fixed+=extra;
            points[time]=width;
        }
        atomSlots[time]=count;
        columns.Clear();run.Clear();
    }
    // 同轨连续短键可能将特殊原子单独挤到右边，造成跨轨重叠。
    // 按最小缩放筛选会碰撞的短键串，仅这些键的最小宽度需加入公共映射。
    void IndexBarrierKeys(HashSet<long> anchors){
        if(Barriers.Count==0)return;
        foreach(var row in autoRows){
            double edge=0;
            int first=0;
            for(int i=0;i<row.Blocks.Count;i++){
                var b=row.Blocks[i];
                if(b.IsBarrier){
                    if(edge>b.Start){
                        for(int k=first;k<i;k++){
                            var key=row.Blocks[k];
                            if(key.TimedKey && key.End-key.Start<ShortLimit)anchors.Add(key.Start);
                        }
                    }
                    edge=0;
                    continue;
                }
                if(edge<=b.Start){first=i;edge=b.Start;}
                edge+=Math.Max(ShortLimit,b.End-b.Start);
            }
        }
    }
    void IndexScale(){
        spans.Clear();blockedSeams.Clear();offsets.Clear();atomSlots.Clear();
        firstCentered=long.MaxValue;
        long mainStart=-1,mainEnd=-1;
        bool compress=false,slots=false,shortBlocks=false;
        var atomTimes=new HashSet<long>();
        foreach(var b in items){
            if(Filter(b))continue;
            if(b.End-b.Start>CompressionLimitMs)compress=true;
            if((b.Mark=="random" || b.Mark=="randvar") && (b.High>CompressionLimitMs || b.Low>CompressionLimitMs))compress=true;
            if(b.Mark=="main" && b.End>b.Start){
                mainStart=b.Start;mainEnd=b.End;
            }
            if(b.Diamond)atomTimes.Add(b.Start);
            if(b.Start==b.End)slots=true;
            else if(ExpandOnScale(b))shortBlocks=true;
        }
        if(Partial)compress=false;
        IndexBarrierKeys(atomTimes);
        if(!compress && !slots && !shortBlocks && atomTimes.Count==0 && mainStart<0)return;
        var points=new SortedDictionary<long,SlotOffset>();
        var longGaps=new Dictionary<long,TimelineItem>();
        var columns=new Dictionary<TimelineRow,int>();
        var run=new List<TimelineItem>();
        var seams=new HashSet<long>();
        foreach(var b in items){
            if(Filter(b))continue;
            if(run.Count>0 && (b.Start!=run[0].Start || b.Segment!=run[0].Segment || (!b.Diamond && b.Start==b.End)))
                IndexAtoms(run,columns,points);
            if(b.Diamond){run.Add(b);continue;}
            if(slots && (b.IsBlockedGap || b.IsBarrier)){
                seams.Add(b.BlockedStart);
                if(!points.ContainsKey(b.BlockedStart))points.Add(b.BlockedStart,new SlotOffset());
            }
            // 相邻的极短按键也要在映射里占满自身宽度，避免同轨顺排挤进原子列。
            if(ExpandOnScale(b) || (b.TimedKey && b.End-b.Start<ShortLimit &&
                (atomTimes.Contains(b.Start) || atomTimes.Contains(b.End)))){
                if(!points.ContainsKey(b.Start))points.Add(b.Start,new SlotOffset());
                SlotOffset end;
                points.TryGetValue(b.End,out end);
                int duration=(int)(b.End-b.Start);
                if(end.ShortDuration==0 || duration<end.ShortDuration)end.ShortDuration=duration;
                points[b.End]=end;
            }
            if((compress || mainStart>=0) && !b.InsideHold && !b.Diamond){
                if(b.Kind=="gap" && b.End-b.Start>CompressionLimitMs)longGaps[b.Start]=b;
                if(!points.ContainsKey(b.Start))points.Add(b.Start,new SlotOffset());
                if(!points.ContainsKey(b.End))points.Add(b.End,new SlotOffset());
                if(b.Mark=="random" || b.Mark=="randvar" || b.Mark=="randomWait"){
                    // 固定部分和随机部分分别按连续跨度判断折叠。
                    if(b.Low>0 && b.Low<b.High){
                        long boundary=b.Start+b.Low;
                        if(!points.ContainsKey(boundary))points.Add(boundary,new SlotOffset());
                        if(b.Kind=="gap" && b.High-b.Low>CompressionLimitMs)longGaps[boundary]=b;
                    }
                    if(!points.ContainsKey(b.Start+b.High))
                        points.Add(b.Start+b.High,new SlotOffset());
                }
            }
            if(b.Start==b.End){
                SlotOffset width;
                points.TryGetValue(b.Start,out width);
                offsets[b]=width;
                width.Fixed+=SlotWidth(b);points[b.Start]=width;
            }
        }
        IndexAtoms(run,columns,points);
        long previous=0;
        foreach(var p in points){
            bool main=previous==mainStart && p.Key==mainEnd;
            if(main || (compress && p.Key-previous>CompressionLimitMs)){
                TimelineItem gap;
                if(!longGaps.TryGetValue(previous,out gap) || p.Key>gap.End)gap=null;
                bool compressible=p.Key-previous>CompressionLimitMs && (gap!=null || (!expandedCuts.Contains(previous) && surface.ExpandedKey!=previous));
                long edge=compressible?CompressionEdgeMs:0;
                spans.Add(new SpanMap{Gap=gap,A=previous+edge,Z=p.Key-edge,Origin=previous,Full=p.Key-previous,Minimum=main && !compressible?80:0,
                    CompressedWidth=compressible?CompressionMiddleMs:0});
            }else if(p.Value.ShortDuration>0)
                spans.Add(new SpanMap{A=previous,Z=p.Key,ShortDuration=p.Value.ShortDuration});
            if(p.Value.Fixed>0)
                spans.Add(new SpanMap{A=p.Key,Z=p.Key,Minimum=p.Value.Fixed});
            if(seams.Contains(p.Key)){
                blockedSeams.Add(spans.Count);
                spans.Add(new SpanMap{A=p.Key,Z=p.Key});
            }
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
        double linear=(s.Z-s.A)*scale;
        if(s.CompressedWidth<=0)return Math.Max(s.Minimum,linear);
        return Math.Max(s.Minimum,Math.Min(linear,s.CompressedWidth*scale));
    }
    bool WouldCompress(SpanMap s){
        return s.Gap==null && s.Full>CompressionLimitMs;
    }
    double SlotWidth(TimelineItem b){
        return b.IsWait || b.Diamond || !b.Slot?MinBlockWidth:b.Mark=="main"?100:88;
    }
    internal int PointColumn(TimelineItem b){return offsets[b].Columns;}
    internal double At(long ms,int segment){return Project(ms,true);}
    internal double Project(double ms,bool after){
        int l=0,r=spans.Count;
        while(l<r){int i=(l+r)/2;if(spans[i].A<ms || (after && spans[i].A==ms))l=i+1;else r=i;}
        if(l==0)return leadingSpace+ms*scale;
        var s=spans[l-1];
        if(ms>=s.Z)return s.R+(ms-s.Z)*scale;
        return s.X+(s.R-s.X)*(ms-s.A)/(s.Z-s.A);
    }
    internal bool InAtomSpace(double x){
        if(atomSlots.Count==0)return false;
        double time=Inverse(x);
        return time==(long)time && atomSlots.ContainsKey((long)time) && x>Project(time,false) && x<Project(time,true);
    }
    internal double Inverse(double x){
        int l=0,r=spans.Count;
        while(l<r){int i=(l+r)/2;if(spans[i].X<=x)l=i+1;else r=i;}
        if(l==0)return Math.Max(0,x-leadingSpace)/scale;
        var s=spans[l-1];
        return x>=s.R?s.Z+(x-s.R)/scale:s.A+(x-s.X)*(s.Z-s.A)/(s.R-s.X);
    }
    internal bool FoldAt(double x,out SpanMap span,bool moving=false){
        int l=0,r=spans.Count;
        while(l<r){int i=(l+r)/2;if(spans[i].X<=x)l=i+1;else r=i;}
        span=l==0?default(SpanMap):spans[l-1];
        return span.Gap!=null && x<span.R && (moving ? !span.Gap.IsBlockedGap : !span.Proportional);
    }
    internal bool InFoldMarker(double x,SpanMap span){
        return Math.Abs(x-(span.X+span.R)/2)<CompressionMiddleMs*scale/2;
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
    internal bool LocalResize {get{return Partial || items.Count>2048;}}
    internal void ReindexDrag(){
        scaleDirty=true;
        LayoutTracks();
    }
    internal bool ToggleCut(long origin){
        if(Partial || origin<0)return false;
        if(!expandedCuts.Add(origin))expandedCuts.Remove(origin);
        scaleDirty=true;
        LayoutTracks();
        return true;
    }
    internal int SegmentAt(long time){
        int l=0,r=Breaks.Count;
        while(l<r){int mid=(l+r)/2;if(Breaks[mid].End<=time)l=mid+1;else r=mid;}
        return l==0?0:Breaks[l-1].Segment+1;
    }
    // 等到指定时刻只重置显示刻度，不打断跨越等待的按键配对和编辑。
    int NextStampIndex(long time){
        int lo=0,hi=timestamps.Count;
        while(lo<hi){
            int m=(lo+hi)/2;
            if(timestamps[m].End<=time)lo=m+1;else hi=m;
        }
        return lo;
    }
    internal long NextTimestamp(long time){
        int i=NextStampIndex(time);
        return i<timestamps.Count?timestamps[i].End:long.MaxValue;
    }
    internal long TimestampOrigin(int segment,long time=long.MaxValue){
        int i=NextStampIndex(time)-1;
        if(i>=0 && timestamps[i].Segment==segment)return timestamps[i].End;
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
    // 边界前的菱形可能比剩余等待更宽。只补显示宽度，反查整段留白仍为同一时刻。
    bool ReserveAtomSpace(){
        if(blockedSeams.Count==0)return false;
        bool changed=false;
        foreach(var row in autoRows)foreach(var b in row.Blocks){
            if(!b.Diamond)continue;
            int l=0,r=blockedSeams.Count;
            while(l<r){
                int mid=(l+r)/2;
                if(spans[blockedSeams[mid]].A<b.Start)l=mid+1;else r=mid;
            }
            if(l==blockedSeams.Count)continue;
            int index=blockedSeams[l];
            var seam=spans[index];
            if(b.Right<=seam.X+seam.Minimum)continue;
            seam.Minimum=b.Right-seam.X;
            spans[index]=seam;
            changed=true;
        }
        return changed;
    }
    internal void LayoutTracks(){
        if(busy||surface==null)return;
        busy=true;
        try{
            double w=Math.Max(1,surface.ActualWidth-Labels);
            double duration=DisplayDuration();
            double tail=Breaks.Count>0 && Breaks[Breaks.Count-1].End>=duration?88:0;
            foreach(int index in blockedSeams){
                var seam=spans[index];seam.Minimum=0;spans[index]=seam;
            }
            BuildScale();
            PositionBlocks(duration,tail);
            if(ReserveAtomSpace()){
                BuildScale();
                PositionBlocks(duration,tail);
            }
            IndexGapExtents();
            if(Partial && pageTotal>0)DurationWidth=Math.Max(DurationWidth,Project(pageTotal,true));
            foreach(var child in branchViews.Values){
                child.scale=scale;
                child.LayoutTracks();
                DurationWidth=Math.Max(DurationWidth,child.branchPath.Owner.X+child.DurationWidth);
            }
            horizontal.Maximum=Math.Max(Left,DurationWidth<=w?0:DurationWidth-w+80);
            horizontal.ViewportSize=w;horizontal.SmallChange=32;horizontal.LargeChange=w*.9;
            double height=Math.Max(1,surface.ActualHeight-Header);
            vertical.Maximum=Math.Max(0,Lanes.Count*Lane-height);
            vertical.Visibility=!IsBranch && Scrollable?Visibility.Visible:Visibility.Collapsed;
            vertical.Margin=new Thickness(0,Header,0,0);vertical.ViewportSize=height;
            vertical.SmallChange=Lane;vertical.LargeChange=height;
            zoomSlider.Value=100*scale;
        }finally{busy=false;}
        surface.Refresh();
    }
    void PositionBlocks(double duration,double tail){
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
                else if(b.TimedKey || (b.Kind=="gap" && !atomSlots.ContainsKey(b.End)))b.Right=Math.Max(b.Right,b.X+MinBlockWidth);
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
                if(!b.Diamond && b.DrawAsAtom && (b.Dock.Columns!=0 || b.Dock.Alignment!=0)){
                    // 短按键占用整列，放大后回到实际刻度。
                    long aligned=b.Dock.Alignment==3?b.End:b.Dock.Alignment==2?b.Start+(b.End-b.Start)/2:b.Start;
                    double x=At(b.Dock.Columns==0?b.Dock.Anchor:aligned,b.Segment);
                    if(b.Dock.Columns!=0 && Math.Abs((aligned-b.Dock.Anchor)*scale)<=Math.Abs(b.Dock.Columns)*MinBlockWidth)
                        x=At(b.Dock.Anchor,b.Segment)+b.Dock.Columns*MinBlockWidth;
                    else if(b.Dock.Alignment==0)x=b.X;
                    x-=b.Dock.Inset;
                    b.X=Math.Max(0,x);b.Right=b.X+MinBlockWidth;
                }
                if(b.X<edge){b.Right+=edge-b.X;b.X=edge;}
                edge=b.Right;
            }
            DurationWidth=Math.Max(DurationWidth,edge);
        }
    }
    internal void ZoomBy(double factor){
        if(IsBranch){branchParent.ZoomBy(factor);return;}
        scale=Math.Max(MinZoom,Math.Min(MaxZoom,scale*factor));
        LayoutTracks();
    }
    LeftAnchor viewport;
    internal double LeftTime {get{return IsBranch?Inverse(Left):viewport.Time;}}
    bool restoringLeft;
    // 编辑时固定视口左侧的时间。同一时刻可能占多列，需保留列内的相对位置。
    struct LeftAnchor {
        internal double Time,Fraction,LeadingInset;
    }
    LeftAnchor CaptureLeft(){
        if(Left<=0)return default(LeftAnchor);
        if(Left<=leadingSpace)return new LeftAnchor{LeadingInset=Left};
        double time=Inverse(Left);
        double start=Project(time,false),width=Project(time,true)-start;
        return new LeftAnchor{Time=time,Fraction=width>0?Math.Max(0,Math.Min(1,(Left-start)/width)):0};
    }
    void RestoreLeft(LeftAnchor anchor){
        double x=anchor.Time==0 && anchor.Fraction==0?Math.Min(anchor.LeadingInset,leadingSpace):Project(anchor.Time,false);
        if(anchor.Fraction>0)x+=anchor.Fraction*(Project(anchor.Time,true)-x);
        // 删除或缩短末尾指令后也允许保留原视口。
        if(IsBranch)x=Math.Max(0,branchParent.Left-branchPath.Owner.X);
        if(x>horizontal.Maximum)horizontal.Maximum=x;
        if(Math.Abs(x-Left)<=1e-6)return;
        restoringLeft=true;
        try{horizontal.Value=x;}
        finally{restoringLeft=false;}
    }
    internal void ScrollHorizontal(int delta){
        horizontal.Value=Math.Max(0,Math.Min(horizontal.Maximum,Left-delta/120.0*60));
    }
    internal void ScrollVertical(double y){
        vertical.Value=Math.Max(0,Math.Min(vertical.Maximum,y));
    }
    internal void RevealLane(int lane){
        double h=surface.ActualHeight-Header;
        double y=TopOffset;
        if(lane>=0&&(lane*Lane<y||(lane+1)*Lane>y+h))y=lane*Lane-h/2;
        ScrollVertical(y);
    }
    void RefreshSelection(){
        surface.Refresh();
    }
    void SelectTree(string[] ids){
        if(ids[0]!=Revision)return;
        groupSelection.Clear();Selected=null;
        bool multiple=ids.Length>1 && ids[1]=="+";
        foreach(string id in ids.Skip(1)){
            TimelineItem b;
            if(!byId.TryGetValue(id,out b) || Filter(b) || (b.Kind!="gap" && b.Track<0))continue;
            if(Selected==null){
                Selected=b;
                RevealLane(b.Track);
            }
            if(!multiple)break;
            if(b.Kind!="gap")groupSelection.Add(b.Id);
        }
        RefreshSelection();
        surface.ResumeWheel();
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
    // 映射宽度只用于定位。显示时剔除变量占位，数值范围按中点取整。
    internal string KeyDuration(long start,long end,int segment,bool detail=false){
        long upper=end-start,spread=0;
        bool variable=false,loopOrCall=false,waitVariable=false,waitUnknown=false,waitRange=false;
        for(int i=FirstRulerGap(At(start,segment));i<Gaps.Count;i++){
            var g=Gaps[i];
            if(g.Start>=end)break;
            if(g.Segment!=segment || g.End<=start)continue;
            if(g.Mark=="variable" || g.Mark=="randvar"){
                if(g.Start>=start && g.End<=end){
                    variable=true;upper-=g.End-g.Start;
                }
            }else if(g.Mark=="random" && g.Start>=start && g.End<=end){
                spread+=g.High-g.Low;
            }
        }
        // 各临时轨道的占位都要扣除。触发与当前宏并行，不增加按住时间。
        for(int i=FirstBarrier(start);i<Barriers.Count;i++){
            var b=Barriers[i];
            if(b.Start>=end)break;
            if(b.Segment!=segment || b.Start<start || b.End>end)continue;
            if(b.Mark=="fixedWait")continue;
            if(b.Mark=="randomWait"){
                spread+=b.High-b.Low;waitRange=true;
                continue;
            }
            if(b.Mark=="loop" || b.Mark=="call")loopOrCall=true;
            else if(b.Mark=="search")variable=true;
            else if(b.Mark=="variableWait")waitVariable=true;
            else if(b.Mark!="trigger")waitUnknown=true;
            upper-=b.End-b.Start;
        }
        string number=spread==0?upper.ToString():loopOrCall?(upper-spread)+"~"+upper:
            detail || waitRange?(upper-spread)+"–"+upper:"≈"+(upper-spread/2);
        if(!waitVariable && !waitUnknown)return number+(loopOrCall || variable?"+ms":" ms");
        return number+(loopOrCall?"+ms":" ms")+(waitVariable?" + "+P(17):"")+
            (waitUnknown?" + "+S(50):"")+(variable && !loopOrCall?" + ?":"");
    }
    int FirstBarrier(long start){
        int low=0,high=Barriers.Count;
        while(low<high){
            int mid=(low+high)/2;
            if(Barriers[mid].End<=start)low=mid+1;else high=mid;
        }
        return low;
    }
    internal bool InBarrier(long time,int segment){
        int i=FirstBarrier(time);
        return i<Barriers.Count && Barriers[i].Start<time && Barriers[i].Segment==segment;
    }
    internal bool InBlockedGap(long time,int segment){
        if(InBarrier(time,segment))return true;
        for(int i=0;i<Gaps.Count;i++){
            var gap=Gaps[i];
            if(gap.Segment!=segment)continue;
            if(gap.BlockedStart>=time)break;
            if(gap.IsBlockedGap && time<gap.BlockedEnd)return true;
        }
        return false;
    }
    internal string HoverText(TimelineItem b){return b.TreeText??Describe(b);}
    internal string Describe(TimelineItem b){
        if(b.IsInlineOwner)return Face(b)+(string.IsNullOrEmpty(b.InlineTip)?"":" · "+b.InlineTip);
        string msg=b.Mark=="open"?Word(15):b.Mark=="repeat"?Word(16):b.Mark=="up"?Word(17):
            b.Dynamic||b.Mark=="uncertain"?Word(18):(b.End-b.Start)+" ms";
        if(b.TimedKey && !b.Diamond && !b.Dynamic)msg=KeyDuration(b.Start,b.End,b.Segment,true);
        long origin=TimestampOrigin(b.Segment,b.Start);
        if(b.Diamond){
            string tag=!b.BranchEdge && (b.Mark=="open" || b.Mark=="repeat" || b.Mark=="up")?(" \u00B7 "+msg):"";
            return Face(b)+tag+" \u00B7 "+(origin>=0 ? "+"+(b.Start-origin) : b.Start.ToString())+" ms";
        }
        if(IsLifecycleMain(b))return Word(0)+" · "+T(44)+" · "+(b.End-b.Start)+" ms";
        if(b.IsWait)return Face(b)+(string.IsNullOrEmpty(b.WaitTip)?"":"\n"+b.WaitTip);
        if(b.Mark=="random")return b.Low+"–"+b.High+" ms";
        if(b.Mark=="randvar" || b.Mark=="variable")return b.Label;
        if(b.Retry>=0)msg+=" · "+P(6)+" "+b.Retry+" ms";
        return Face(b)+" · "+msg+(origin>=0 ? " · +"+(b.Start-origin)+" ms" : "");
    }
}

internal sealed partial class TimelineItem
{
    internal TimelineItem PreviewCopy(){return (TimelineItem)MemberwiseClone();}
    internal string Id,Pair,Mark,Label,Icon,TreeText;
    // 紧凑庝列仅坫普通按键与间隔，丝增加逝条图标传输。
    internal string IconKey {get{return Icon??(Kind=="gap"?"Icon1":Kind=="key"?"Icon2":null);}}
    // Protocol names stay at the boundary. Store only one byte per command kind.
    static readonly string[] KindNames={"unknown","gap","key","mouse","joy","axis","motion","wheel",
        "disabled","point","branch","container","search","wait"};
    byte kindCode;
    internal string Kind {
        get{return KindNames[kindCode];}
        set{kindCode=(byte)Math.Max(0,Array.IndexOf(KindNames,value));}
    }
    internal long Start,End,Count,Hold,Pause;
    internal long BaseHold=-1,BasePause=-1;
    internal long RatioHold {get{return BaseHold<0?Hold:BaseHold;}}
    internal long RatioPause {get{return BasePause<0?Pause:BasePause;}}
    internal long RatioSpan {get{return RatioHold*Count+RatioPause*(Count-1);}}
    internal long RepeatValue(long span,long value){
        double ratio=(double)span/Math.Max(1,RatioSpan);
        return (long)Math.Round(value*ratio,MidpointRounding.AwayFromZero);
    }
    internal string Key,Target;
    internal TimelineRow AutoRow;
    internal bool Pinned,InsideHold;
    internal TimelineDock Dock;
    internal int AtomColumn;
    internal int Flags;
    internal bool Editable {get{return (Flags&1)!=0;}}
    internal bool LowVar {get{return (Flags&128)!=0;}}
    internal bool HighVar {get{return (Flags&256)!=0;}}
    // 随机上下限只描述耗时，起点至上限之间的整段等待都不可拆分。
    internal bool BranchEdge {get{return (Flags&512)!=0;}}
    internal bool IsBlockedGap {get{return Kind=="gap" && (Mark=="random" || Mark=="variable" || Mark=="randvar");}}
    internal long BlockedStart {get{return Start;}}
    internal long BlockedEnd {get{return Mark=="random" || Mark=="randvar"?Math.Max(End,Start+High):End;}}
    internal int Segment,Last,Order,ReleaseOrder,Track=-1,PasteLane=-1;
    internal double X,Right;
    internal bool Compact {get{return Right-X<=TimelineHost.MinBlockWidth+.00001;}}
    internal bool DrawAsAtom {get{return Diamond || (Compact && TimedKey);}}
    internal bool Boundary {get{return Kind=="unknown"||Kind=="search"||Kind=="branch"||(Flags&8)!=0;}}
    internal bool Dynamic {get{return Boundary;}}
    internal bool TimedKey {get{return End>Start && Key!="" && (Kind=="key" || Kind=="joy" || Kind=="mouse");}}
    internal bool Diamond {
        get {
            return Start==End && Mark!="axis" && Mark!="main" && Paths.Count==0 && !Dynamic
                && (Kind=="point" || Kind=="motion" || Kind=="wheel" || Kind=="key" || Kind=="mouse" || Kind=="joy");
        }
    }
    internal bool Slot {get{return Start==End && (Diamond || Dynamic || IsWait || Mark=="main" || Paths.Count>0);}}
    internal long Low,High,Extra,Cycles,Retry=-1;
    internal int Choice;
    // Leaf events have no branch metadata. Only allocate writable lists for containers.
    static readonly Tuple<long,long>[] noPauses=new Tuple<long,long>[0];
    static readonly TimelinePath[] noPaths=new TimelinePath[0];
    internal IList<Tuple<long,long>> Pauses=noPauses;
    internal IList<TimelinePath> Paths=noPaths;
}
