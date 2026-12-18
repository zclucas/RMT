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
    internal static void Dispatch(Border slot, string command, string value, Action<string> send)
    {
        var host = slot.Child as TimelineHost;
        if (command == "TL_DISPOSE")
        {
            if (host != null) {
                host.Relieve();host.surface.ResetPlayer();host.DetachOwner();
                if(host.measurements!=null)host.measurements.Close();
                host.FreezeEditor(false,false);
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
                host.status.Text=Decode(parts[1]);
            }else{
                var panel=new Grid{Height=263,IsHitTestVisible=false};
                for(int i=0;i<6;i++)panel.Children.Add(new Border{VerticalAlignment=VerticalAlignment.Top,
                    Height=1,Margin=new Thickness(0,88+30*i,0,0),Background=Brushes.Gray,Opacity=.22});
                panel.Children.Add(new TextBlock{Text=Decode(parts[1]),Margin=new Thickness(8,12,8,0)});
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
            if (host == null) slot.Child = host = new TimelineHost(slot, header, send);
            bool page=command=="TL_PAGE";
            if(page && (!host.Partial || host.Revision!=header[0] || host.pageTotal==0))return;
            host.LoadProjection(value, header, command!="TL_RESET",page,series);
        }
        else if(host!=null && command=="TL_FORM")host.FormIcons=value.Split('|');
        else if(host!=null && command=="TL_SPAN")host.ResizeSpan(value.Split('|'));
        else if (host!=null && command.StartsWith("TL_D_",StringComparison.Ordinal)) host.DebugPacket(command,value);
        else if (host!=null && command.StartsWith("TL_REC_",StringComparison.Ordinal)) host.RecordPacket(command,value);
        else if (host!=null && command=="TL_RESULT") host.Result(value);
        else if (host!=null && command=="TL_DONE" && value==host.Revision) host.Waiting=false;
        else if (host!=null && command=="TL_KEYS") host.KeysPicked(value);
        else if (host!=null && command=="TL_KEY") host.Shortcut(value);
        else if (host!=null && command=="TL_CANCEL") host.surface.Stop();
        else if (command == "TL_SELECT" && host != null)
            host.SelectTree(value.Split('|'));
    }

    internal string[] FormIcons=new string[0];
    internal static void AddField(Panel row,string glyph,string label,double size,Control input){
        var group=new StackPanel{Orientation=Orientation.Horizontal,Margin=new Thickness(6,0,2,0)};
        group.Children.Add(new TextBlock{Text=glyph,FontFamily=new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
            FontSize=size+3,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,2,0)});
        group.Children.Add(new TextBlock{Text=label,Width=size*5,TextTrimming=TextTrimming.CharacterEllipsis,
            VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,2,0)});
        input.Margin=new Thickness(0,3,0,3);
        if(input is TextBox)input.SetResourceReference(StyleProperty,"RmtSingleLineTextBox");
        group.Children.Add(input);
        row.Children.Add(group);
    }

    readonly Border slot;
    readonly Action<string> send;
    readonly TimelineSurface surface;
    readonly TextBlock status = new TextBlock(), zoomText = new TextBlock();
    readonly TextBox entry = new TextBox();
    readonly ScrollBar horizontal = new ScrollBar { Orientation = Orientation.Horizontal, Height = 13 };
    readonly ScrollBar vertical = new ScrollBar { Orientation = Orientation.Vertical, Width = 14 };
    readonly ContextMenu menu = new ContextMenu();
    readonly string[] words;
    readonly Dictionary<string, TimelineItem> byId = new Dictionary<string, TimelineItem>();
    readonly List<TimelineItem> items = new List<TimelineItem>();
    readonly List<TimelineItem> boundaries=new List<TimelineItem>(), extents=new List<TimelineItem>();
    internal readonly List<List<TimelineItem>> Lanes = new List<List<TimelineItem>>();
    internal readonly List<TimelineItem> Notes = new List<TimelineItem>(), Gaps = new List<TimelineItem>();
    internal readonly HashSet<string> Expanded = new HashSet<string>();
    readonly bool[] options = {true,true,true,false,false,false};
    long revision, total, pageTotal;
    int dynamicCount;
    string floats;
    double requestedHeight, scale = 1;
    bool fit = true, busy, revealing;
    internal double Zoom { get { return scale; } }
    internal double Left { get { return horizontal.Value; } }
    internal double TopOffset { get { return vertical.Value; } }
    internal double DurationWidth { get; private set; }
    internal bool Scrollable {get{return vertical.Maximum>0.5;}}
    internal bool ShowGaps { get { return options[0]; } }
    internal double Header { get { return 22 + (ShowGaps ? 20 : 0) + (Notes.Count > 0 ? 20 : 0); } }
    internal const double Labels = 78, Lane = 30;
    internal string Word(int n) { return words[n]; }
    internal TimelineItem Selected;
    internal string Revision { get { return revision.ToString(CultureInfo.InvariantCulture); } }

    static string Decode(string s) { return s.Replace("%26","&").Replace("%7C","|").Replace("%25","%"); }

    TimelineHost(Border parent, string[] h, Action<string> notify)
    {
        slot = parent;
        SetResourceReference(BackgroundProperty,"BgColor");
        SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty,"TextMain");
        send = notify;
        words = h.Skip(4).Take(27).Select(Decode).ToArray();
        TextElementFont(h[3]);
        ClipToBounds = true;
        foreach (double size in new double[]{5,29,0,13,22})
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
        projectionBar=bar;Add(bar,1);
        var more = Tool("•••", Word(7), delegate { menu.PlacementTarget = bar; menu.Placement=PlacementMode.MousePoint; menu.IsOpen=true; });
        DockPanel.SetDock(more,Dock.Right); bar.Children.Add(more);
        var group = new StackPanel {Orientation=Orientation.Horizontal};
        DockPanel.SetDock(group,Dock.Right);bar.Children.Add(group);
        SetupDebug(group);
        SetupRecord(group);
        SetupEditing(group,h);
        group.Children.Add(Tool("−","−",delegate{ ZoomBy(0.8,0); }));
        zoomText.Width=62; zoomText.TextAlignment=TextAlignment.Center;zoomText.VerticalAlignment=VerticalAlignment.Center;
        group.Children.Add(zoomText);
        group.Children.Add(Tool("+","+",delegate{ ZoomBy(1.25,0); }));
        group.Children.Add(Tool("↔",Word(6),delegate{ fit=true; LayoutTracks(); }));
        TrackTools(bar,h);
        surface = new TimelineSurface(this);
        Add(surface,2,0,1);
        Add(vertical,2,1,1);
        horizontal.Margin = new Thickness(Labels,0,0,0);
        Add(horizontal,3,0,1);
        status.Margin = new Thickness(8,0,6,0);status.VerticalAlignment=VerticalAlignment.Center;
        status.TextTrimming=TextTrimming.CharacterEllipsis;
        status.MouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) {
            if(e.ClickCount!=2)return;
            Number(Word(2),surface.CursorTime,t=>surface.Seek(Math.Min(total,t)));
        };
        Add(status,4);
        entry.Width=146;entry.HorizontalAlignment=HorizontalAlignment.Left;
        entry.SetResourceReference(StyleProperty,"RmtSingleLineTextBox");
        entry.Visibility=Visibility.Collapsed;entry.ToolTip=Word(2)+" (ms)";
        entry.LostKeyboardFocus += delegate {entry.Visibility=Visibility.Collapsed;};
        entry.KeyDown += delegate(object s,KeyEventArgs e){
            if(e.Key!=Key.Enter && e.Key!=Key.Escape)return;
            var done=accept;
            e.Handled=true;entry.Visibility=Visibility.Collapsed;surface.Focus();
            if(e.Key==Key.Enter && done!=null)done(entry.Text);
        };
        Add(entry,4);
        foreach (int word in new[]{8,10,9,11,12,19,20,21,22,23,13,14}) {
            int idx=Array.IndexOf(new[]{8,10,9,11,12,19},word);
            var mi=new MenuItem { Header=Word(word), IsCheckable=idx>=0, IsEnabled=word<20 };
            if (idx>=0)mi.IsChecked=options[idx];
            if (word==20)mi.IsCheckable=mi.IsChecked=true;
            if(word>=20){
                mi.IsEnabled=true;mi.IsCheckable=false;mi.IsChecked=false;
                int preview=word;
                mi.Click+=delegate{
                    if(preview==20)ToggleAll("trigger");
                    else if(preview==21)Request("hooks","",0,0,0,"");
                    else if(preview==22)ToggleAll("");
                    else Navigation();
                };
                menu.Items.Add(mi);
                continue;
            }
            int action=word;
            mi.Click+=delegate {
                if(idx>=0)options[idx]=mi.IsChecked;
                if(action==12)Expanded.Clear();
                if(action==14){
                    Expanded.Clear();requestedHeight=0;fit=true;
                    for(int i=0;i<options.Length;i++)((MenuItem)menu.Items[i]).IsChecked=options[i]=i<3;
                    horizontal.Value=vertical.Value=0;
                }
                if(action==14)ResetTracks();else Rebuild(action==13);
            };
            menu.Items.Add(mi);
        }
        menu.SetResourceReference(Control.BackgroundProperty,"BgColor");
        menu.SetResourceReference(Control.ForegroundProperty,"TextMain");
        horizontal.ValueChanged+=delegate{
            if(busy)return;
            surface.Refresh();
            if(Partial && pageTotal>0 && !TimelineBusy && !revealing){
                fit=false;
                long from=(long)(Left/scale), to=(long)((Left+surface.ActualWidth-Labels)/scale);
                if(items.Count==0 || from<items[0].Start || Math.Min(pageTotal,to)>total)
                    send("P,"+Revision+","+from+","+to);
            }
        };
        vertical.ValueChanged+=delegate{if(!busy)surface.Refresh();};
        surface.SizeChanged+=delegate{LayoutTracks();};
        Loaded+=delegate{ DetachOwner();owner=Window.GetWindow(this);if(owner!=null){owner.SizeChanged+=WindowSize;owner.Deactivated+=Deactivate;owner.Closed+=OwnerClosed;}ResizePanel(); };
        Unloaded+=delegate{ DetachOwner();surface.Stop();menu.IsOpen=false; };
    }
    Window owner;
    void OwnerClosed(object sender,EventArgs e){
        DetachOwner();
        Relieve();
        surface.ResetPlayer();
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
        double max=parent!=null && parent.ActualHeight>0?Math.Max(0,parent.ActualHeight-65):300;
        Height=Math.Min(max,requestedHeight>0?requestedHeight:71+Header+5*Lane);
    }
    void Add(UIElement child,int row,int col=0,int span=2) {
        SetRow(child,row);SetColumn(child,col);SetColumnSpan(child,span); Children.Add(child);
    }
    Button Tool(string text,string tip,Action action) {
        var b=new Button {Content=text,ToolTip=tip,MinWidth=30,Padding=new Thickness(5,0,5,0),Height=24,
            Margin=new Thickness(1,0,1,0),Background=Brushes.Transparent,BorderThickness=new Thickness(0),Cursor=Cursors.Hand};
        b.SetResourceReference(Control.ForegroundProperty,"TextMain");
        b.Click+=delegate{action();};return b;
    }

    void Relieve(){
        surface.Stop();menu.IsOpen=false;entry.Visibility=Visibility.Collapsed;
        Waiting=false;
        foreach(var r in autoRows)r.Blocks.Clear();
        foreach(var r in keyRows)r.Blocks.Clear();
        groupSelection.Clear();conflict=null;
        items.Clear();boundaries.Clear();extents.Clear();byId.Clear();Breaks.Clear();Notes.Clear();Gaps.Clear();Lanes.Clear();Selected=null;
        surface.ClearLayers();
        status.Text="";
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
        else fit=false;
        if(Partial && Selected!=null)fit=false;
        Partial=partial;projectionBar.IsEnabled=!partial;
        revision=next;IsEnabled=true;
        surface.ResetPlayer();
        if(estimateVersion!=Revision){InvalidateReport();Estimates.Clear();historyValues.Clear();estimateVersion=Revision;}
        var old=new Dictionary<string,TimelineItem>(byId);
        // Projection-local interning avoids pinning user strings across editor sessions.
        var wordsInUse=new Dictionary<string,string>(StringComparer.Ordinal);
        Func<string,string> share=delegate(string text){
            string cached;
            if(wordsInUse.TryGetValue(text,out cached))return cached;
            if(wordsInUse.Count<2048)wordsInUse.Add(text,text);
            return text;
        };
        Relieve();
        TextElementFont(h[3]);
        total=long.Parse(h[1],CultureInfo.InvariantCulture);
        dynamicCount=int.Parse(h[2],CultureInfo.InvariantCulture);
        floats=string.Join(" / ",h.Skip(31).Take(3).Select(v=>v+"%"));
        ReadScope(h);
        zoomText.ToolTip="Ctrl + "+S(49)+"  ·  "+S(34);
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
                    Mark=original.Mark,Label=original.Label,Order=i,Flags=original.Flags,Count=original.Count,
                    Pause=original.Pause,Key=original.Key,Target=original.Target};
                item.Hold=item.End-item.Start;
                binding="";
            }else{
                if(f.Length!=20)continue;
                item=new TimelineItem { Id=f[0],Pair=f[1],Kind=f[2],Start=long.Parse(f[3]),End=long.Parse(f[4]),
                    Segment=int.Parse(f[5]),Last=int.Parse(f[6]),Mark=share(f[7]),Label=share(Decode(f[8])),Order=i,Flags=int.Parse(f[9]),Count=long.Parse(f[10]),Hold=long.Parse(f[11]),Pause=long.Parse(f[12]),Key=share(Decode(f[13])),Target=share(Decode(f[14])) };
                ReadPaths(item,f);ReadSignal(item,f[19]);
                binding=f[15];
            }
            if(item.Boundary || (item.Kind=="gap" && item.Mark=="" && item.End-item.Start>5000))boundaries.Add(item);
            if(item.Display>0 || item.Mark=="random" || item.Paths.Count>0)extents.Add(item);
            TimelineItem previous;
            int lane;
            if(!ByKey && binding.StartsWith("@") && int.TryParse(binding.Substring(1),out lane) && lane>=0 && lane<=4096)
                item.Track=lane;
            else if(old.TryGetValue(binding==""?item.Id:binding,out previous)){
                item.AutoRow=previous.AutoRow;
                if(dropRow!=null && previous.Id==dropId)item.AutoRow=dropRow;
                item.Track=autoRows.IndexOf(item.AutoRow);
                if(Template==previous.Id)Template=item.Id;
                if(item.Paths.Count!=0 && previous.Paths.Count!=0 && OpenPaths.Contains(previous.Paths[0].Path))
                    OpenPaths.Add(item.Paths[0].Path);
            }else if(dropRow!=null && !ByKey && item.Editable && item.Kind!="gap")
                item.AutoRow=dropRow;
            items.Add(item);byId[item.Id]=item;
            if(item.Pair.Length!=0)byId[item.Pair]=item;
        }
        Signals();Rebuild(false);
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
        surface.Stop();surface.ResetPlayer();CancelPreview();Waiting=false;
        InvalidateReport();Estimates.Clear();historyValues.Clear();estimateVersion=Revision;
        key.Start=a;key.End=z;key.Hold=z-a;
        gap.Start=left;gap.End=right;gap.Hold=right-left;gap.Label=gap.Hold+" ms";
        groupSelection.Clear();Selected=key;
        // Crossing the long-gap threshold changes the time mapping for the whole viewport.
        if(boundaries.Contains(gap)!=(gap.Hold>5000)){
            boundaries.Clear();
            foreach(var b in items)
                if(b.Boundary || (b.Kind=="gap" && b.Mark=="" && b.End-b.Start>5000))boundaries.Add(b);
        }
        if(options[4])LayoutTracks();
        else{
            key.X=At(a,key.Segment);key.Right=At(z,key.Last);
            gap.X=At(left,gap.Segment);gap.Right=At(right,gap.Last);
            surface.Refresh();
        }
        if(cursor>=0)surface.Seek(cursor);
    }

    bool Filter(TimelineItem b){
        if(b.CollapsedSample)return true;
        if(b.Kind=="comment")return !options[2];
        if(b.Kind=="disabled")return !options[3];
        if(b.Kind=="gap")return !ShowGaps;
        return b.Kind=="point"&&!options[1];
    }
    void Rebuild(bool tidy){
        Lanes.Clear();Gaps.Clear();Notes.Clear();
        var keys=new Dictionary<string,int>();
        var free=new SortedSet<int>();
        var occupied=new SortedSet<Tuple<int,long,int>>();
        // Both lane allocation and row assignment need exactly the same stable order.
        List<TimelineItem> ordered=items;
        for(int i=1;i<items.Count;i++){
            var a=items[i-1];var b=items[i];
            if(a.Segment<b.Segment || (a.Segment==b.Segment && (a.Start<b.Start ||
                (a.Start==b.Start && (a.Last>b.Last || (a.Last==b.Last && a.End>=b.End))))))continue;
            ordered=items.OrderBy(x=>x.Segment).ThenBy(x=>x.Start).ThenByDescending(x=>x.Last).ThenByDescending(x=>x.End).ToList();
            break;
        }
        foreach(var b in ordered){
            if(Filter(b))continue;
            if(b.Kind=="gap"){Gaps.Add(b);continue;}
            if(b.Kind=="comment"){Notes.Add(b);continue;}
            while(occupied.Count!=0){
                var first=occupied.Min;
                if(first.Item1>b.Segment || (first.Item1==b.Segment&&first.Item2>b.Start))break;
                occupied.Remove(first);free.Add(first.Item3);
            }
            int preferred;
            string key=b.Kind+"|"+b.Label;
            if(tidy||b.Track<0||free.Contains(b.Track)==false && b.Track<Lanes.Count){
                if(!keys.TryGetValue(key,out preferred)||!free.Contains(preferred))
                    preferred=free.Count>0?free.Min:Lanes.Count;
            }else preferred=b.Track;
            while(Lanes.Count<=preferred){free.Add(Lanes.Count);Lanes.Add(new List<TimelineItem>());}
            b.Track=preferred;free.Remove(preferred);keys[key]=preferred;
            Lanes[preferred].Add(b);
            occupied.Add(Tuple.Create(b.Last+(b.Dynamic?1:0),b.End,preferred));
        }
        while(Lanes.Count<5)Lanes.Add(new List<TimelineItem>());
        BuildRows(tidy,ordered);
        if(Selected!=null&&Filter(Selected))Selected=null;
        ResizePanel();LayoutTracks();
    }
    internal readonly List<TimelineItem> Breaks=new List<TimelineItem>();
    // Logical gaps and unknown boundaries get their own invertible display spans.
    void Map(double z){
        Breaks.Clear();
        double end=0;long ms=0;
        foreach(var b in boundaries){
            if(!b.Boundary && !(options[4]&&b.Mark==""&&b.Kind=="gap"&&b.End-b.Start>5000&&!Expanded.Contains(b.Id)))continue;
            b.X=end+(b.Start-ms)*z;
            b.Right=b.X+(b.Dynamic?88+(b.End-b.Start)*z:Math.Min(106,(b.End-b.Start)*z));
            ms=b.End;end=b.Right;Breaks.Add(b);
        }
        DurationWidth=end+(total-ms)*z;
        foreach(var b in extents){
            if(b.Display>0)DurationWidth=Math.Max(DurationWidth,At(b.End,b.Segment,z));
            if(b.Mark=="random")DurationWidth=Math.Max(DurationWidth,At(b.Start,b.Segment,z)+b.High*z);
            if(b.Paths.Count>0 && OpenPaths.Contains(b.Paths[0].Path))
                foreach(var path in b.Paths)DurationWidth=Math.Max(DurationWidth,At(b.Start,b.Segment,z)+(b.Extra+(double)path.Duration*b.Cycles)*z+(b.Boundary?88:0));
        }
    }
    internal double At(long ms,int segment){return At(ms,segment,scale);}
    double At(long ms,int segment,double zoom){
        int l=0,r=Breaks.Count;
        while(l<r){
            int mid=(l+r)/2;var b=Breaks[mid];
            if(b.End<ms || (b.End==ms&&(!b.Dynamic||b.Segment<segment)))l=mid+1;
            else r=mid;
        }
        if(l<Breaks.Count){
            var b=Breaks[l];
            if(!b.Dynamic&&ms>b.Start)return b.X+(ms-b.Start)*(b.Right-b.X)/(b.End-b.Start);
        }
        return l==0?ms*zoom:Breaks[l-1].Right+(ms-Breaks[l-1].End)*zoom;
    }
    internal long Time(double x,out int segment){
        int l=0,r=Breaks.Count;
        while(l<r){int mid=(l+r)/2;if(Breaks[mid].Right<=x)l=mid+1;else r=mid;}
        var prev=l==0?null:Breaks[l-1];
        segment=prev==null?0:prev.Segment+(prev.Dynamic?1:0);
        if(l<Breaks.Count&&x>=Breaks[l].X){
            var b=Breaks[l];
            if(b.Dynamic)return b.Start+Math.Min(b.End-b.Start,Math.Max(0,(long)((x-b.X-88)/scale)));
            return b.Start+(long)Math.Round((x-b.X)/(b.Right-b.X)*(b.End-b.Start));
        }
        double t=(prev==null?0:prev.End)+(x-(prev==null?0:prev.Right))/scale;
        return t>=long.MaxValue?long.MaxValue:Math.Max(0,(long)Math.Round(t));
    }
    internal void LayoutTracks(){
        if(busy||surface==null)return;
        busy=true;
        try{
            double w=Math.Max(1,surface.ActualWidth-Labels);
            if(fit){
                scale=Math.Min(8,Math.Max(0.000000001,(w-16)/Math.Max(1,total)));
                if(total==0)scale=1;
                if(dynamicCount>0||extents.Any(b=>b.Display>0 || b.Mark=="random")||(options[4]&&boundaries.Count>0)||OpenPaths.Count!=0){
                    double lo=0.000000001,hi=8;
                    for(int i=0;i<32;i++){double mid=(lo+hi)*.5;Map(mid);if(DurationWidth>w-16)hi=mid;else lo=mid;}
                    scale=total==0||dynamicCount*88>=w-16?1:lo;
                }
            }
            Map(scale);
            foreach(var b in items){
                if(Breaks.Count==0){b.X=b.Start*scale;b.Right=b.End*scale;continue;}
                if(b.Dynamic)continue;
                b.X=At(b.Start,b.Segment);b.Right=At(b.End,b.Last);
            }
            if(Partial && pageTotal>0)DurationWidth=pageTotal*scale;
            horizontal.Maximum=Math.Max(0,DurationWidth-w+(fit && DurationWidth<=w?0:80));
            horizontal.ViewportSize=w;horizontal.SmallChange=32;horizontal.LargeChange=w*.9;
            double height=Math.Max(1,surface.ActualHeight-Header);
            vertical.Maximum=Math.Max(0,Lanes.Count*Lane-height);
            vertical.Visibility=Scrollable?Visibility.Visible:Visibility.Collapsed;
            vertical.Margin=new Thickness(0,Header,0,0);vertical.ViewportSize=height;
            vertical.SmallChange=Lane;vertical.LargeChange=height;
            zoomText.Text=(100*scale).ToString(scale<.01?"0.###":"0.#")+"%";
        }finally{busy=false;}
        surface.Refresh();
    }
    internal void ZoomBy(double factor,double focus){
        int segment;long ms=Time(Left+focus,out segment);
        fit=false;scale=Math.Max(0.000000001,Math.Min(32,scale*factor));LayoutTracks();
        Scroll(At(ms,segment)-focus,TopOffset);
    }
    internal void Fit(){fit=true;LayoutTracks();}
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
        surface.Refresh();
    }
    internal void Pick(TimelineItem b,int count,bool preserve=false){
        if(b!=null)surface.ClearRange();
        if(preserve && groupSelection.Count>1){Selected=b;PublishSelection();return;}
        if(!preserve)groupSelection.Clear();
        Selected=b;surface.Refresh();
        send(Revision+","+(b==null?",":b.Id+","+b.Pair)+","+count);
    }
    internal void Status(long cursor,long from,long to,bool relative,bool spansUnknown){
        string text=Word(2)+" "+cursor+" ms"+(relative?" + ?":"");
        if(from!=to||spansUnknown)text+="    "+Word(3)+" "+Math.Min(from,to)+"–"+Math.Max(from,to)+" ("+Math.Abs(to-from)+" ms"+(spansUnknown?" + ?":"")+")";
        text+="    "+Word(4)+" "+(Selected==null?0:Math.Max(1,groupSelection.Count))+"    "+Word(5)+" "+(Partial&&pageTotal>0?pageTotal:total)+" ms"+(dynamicCount>0?" + ?":"");
        if(Partial)text=Word(24)+" …    "+text+(pageTotal>0?"":" + …");
        if(Selected!=null)text+="    "+Describe(Selected);
        if(options[5])text+="    "+Word(19)+" "+floats;
        text+=Summary()+HiddenText()+RangeInfo(Math.Min(from,to),Math.Max(from,to));
        if(Debugging && liveText!="")text=liveText;
        status.Text=text;status.ToolTip=text;
    }
    internal string Describe(TimelineItem b){
        string msg=b.Mark=="open"?Word(15):b.Mark=="repeat"?Word(16):b.Mark=="up"?Word(17):
            b.Dynamic||b.Mark=="uncertain"?Word(18):(b.End-b.Start)+" ms";
        if(b.Mark=="fixedWait" || b.Mark=="display")return b.Label;
        if(b.Mark=="random")return b.Label+" · ≈ "+msg+" · "+Word(19)+" "+floats;
        if(b.Mark=="call")msg+=" · "+P(18)+" ×"+b.Cycles;
        if(b.Retry>=0)msg+=" · "+P(6)+" "+b.Retry+" ms";
        if(b.Timeout>=0 && b.Mark!="wait")msg+=" · "+P(7)+" "+(b.Timeout==0?"∞":b.Timeout+" ms");
        return b.Label+" · "+msg;
    }
}

internal sealed partial class TimelineItem
{
    internal string Id,Pair,Mark,Label;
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
    internal TimelineRow AutoRow,KeyRow;
    internal int Flags;
    internal bool Editable {get{return (Flags&1)!=0;}}
    internal int Segment,Last,Order,Track=-1;
    internal double X,Right;
    internal bool Boundary {get{return Kind=="unknown"||Kind=="search"||Kind=="branch"||(Flags&8)!=0;}}
    internal bool Dynamic {get{return Boundary;}}
    internal long Low,High,Extra,Cycles,Retry=-1,Timeout=-1;
    internal int Choice;
    internal long[] Lengths;
    // Leaf events have no branch metadata. Only allocate writable lists for containers.
    static readonly Tuple<long,long>[] noPauses=new Tuple<long,long>[0];
    static readonly TimelinePath[] noPaths=new TimelinePath[0];
    internal IList<Tuple<long,long>> Pauses=noPauses;
    internal IList<TimelinePath> Paths=noPaths;
}
