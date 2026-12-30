using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Input;

internal sealed partial class TimelineItem {
    internal string InlineTip;
}

internal sealed class TimelinePath {
    internal TimelineItem Owner;
    internal string Path,Caption,OwnerSerial;
    internal bool ReadOnly;
    internal int Unknown;
    internal long Duration;
    internal List<Tuple<long,long,string,string>> Blocks=new List<Tuple<long,long,string,string>>();
    // Separate overlapping holds without allocating one model per iteration.
    internal IEnumerable<TimelinePath> Tracks(){
        var rows=new List<TimelinePath>();
        foreach(var block in Blocks){
            var lane=rows.FirstOrDefault(r=>r.Blocks.Last().Item2<=block.Item1);
            if(lane==null){
                lane=(TimelinePath)MemberwiseClone();
                lane.Blocks=new List<Tuple<long,long,string,string>>();
                rows.Add(lane);
            }
            lane.Blocks.Add(block);
        }
        if(rows.Count==0)rows.Add(this);
        return rows;
    }
}
internal sealed partial class TimelineHost {

    // 临时分支复用完整的局部投影、编辑手势和吸附。父时间轴只负责摆放和转发。
    readonly Dictionary<string,TimelineHost> branchViews=new Dictionary<string,TimelineHost>();
    Dictionary<string,string> branchPackets;
    TimelineHost branchParent;
    TimelinePath branchPath;
    Canvas branchLayer;
    // 主宏的搜索、循环和宏操作共用一个展开位置，临时轨道不参与普通预览的展开状态。
    string inlineId;
    internal bool IsBranch {get{return branchParent!=null;}}
    internal TimelineHost BranchHost(string path){
        TimelineHost child;
        return path!=null && branchViews.TryGetValue(path,out child)?child:null;
    }
    internal bool InlineOpen(TimelineItem b){return b!=null && b.IsInlineOwner && b.Id==inlineId;}
    internal bool Expanded(TimelineItem b){
        return b.IsInlineOwner?InlineOpen(b):b.Paths.Count>0 && OpenPaths.Contains(b.Paths[0].Path);
    }
    static Dictionary<string,string> ExtractBranches(ref string value){
        int at=value.IndexOf("\n^",StringComparison.Ordinal);
        if(at<0)return null;
        var result=new Dictionary<string,string>();
        string root=value.Substring(0,at);
        while(at>=0){
            int start=value.IndexOf('\n',at+2);
            if(start<0)return null;
            string key=value.Substring(at+2,start-at-2);
            if(!key.StartsWith("r.",StringComparison.Ordinal) || key.IndexOf(',')>=0)return null;
            at=value.IndexOf("\n^",start,StringComparison.Ordinal);
            result[key]=value.Substring(start+1,(at<0?value.Length:at)-start-1);
        }
        value=root;return result;
    }
    void BranchCommand(string value){
        var f=value.Split(new[]{','},3);
        if(f.Length!=3)return;
        var child=BranchHost(f[0]);
        if(child==null || child.Revision!=Revision || !f[1].StartsWith("TL_",StringComparison.Ordinal))return;
        if(f[1]=="TL_CUT")ShareBranchCut(child,f[2]);
        Dispatch(child.slot,f[1],f[2],requestIcon,child.send);
    }
    void ShareBranchCut(TimelineHost from,string ids){
        string marker=ids==""?"":"otherScope";
        if(from!=this)MarkCut(marker);
        foreach(var child in branchViews.Values)
            if(child!=from)child.MarkCut(marker);
    }
    internal TimelineHost RootView {get{return branchParent??this;}}
    internal string LocalScope {get{return scope;}}
    internal bool HasBranches {get{return branchViews.Count!=0;}}
    void CloseBranches(){
        if(branchLayer==null)return;
        foreach(var c in branchViews.Values){
            c.Relieve();c.DetachOwner();c.surface.ClearWheel();c.feedbackTimer.Stop();
            c.TreeAt=null;c.pendingKey=null;c.branchParent=null;c.branchPath=null;
            c.slot.Child=null;
        }
        branchViews.Clear();branchLayer.Children.Clear();
        Children.Remove(branchLayer);branchLayer=null;
    }
    // 只还原重建前正在使用的时间轴焦点。模态窗口、树或文本框已接管时不干预。
    void RestoreBranchFocus(TimelineHost previous,int index){
        if(previous==null || index<0 || inlineId==null)return;
        var paths=byId[inlineId].Paths;
        if(index>=paths.Count)return;
        var next=BranchHost(paths[index].Path);
        if(next==null)return;
        Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded,new Action(delegate{
            if(next.branchParent!=this || owner==null || !owner.IsActive || !next.IsVisible || !next.IsEnabled)return;
            var focused=Keyboard.FocusedElement;
            if(focused==null || focused==previous.surface || focused==surface || focused==owner)
                next.surface.Focus();
        }));
    }
    void RestoreInline(string id){
        if(IsBranch)return;
        TimelineItem current=null;
        if(id!=null)byId.TryGetValue(id,out current);
        inlineId=current!=null && current.IsInlineOwner && CanExpand(current)?id:null;
        SetFoldState(calls,inlineId!=null && current.IsMacroCall);
    }
    void OpenInline(TimelineItem b){
        string next=b==null?null:b.Id;
        if(next==inlineId)return;
        CloseBranches();
        RestoreInline(next);
        send("O,"+Revision+","+(inlineId??""));
    }
    void BeginBranch(TimelinePath path){
        if(BranchHost(path.Path)!=null)return;
        string packet;
        if(branchPackets==null || !branchPackets.TryGetValue(path.Path,out packet))return;
        int cut=packet.IndexOf('\n');
        var h=(cut<0?packet:packet.Substring(0,cut)).Split('|');
        if(h.Length!=259 || h[0]!=Revision || h[122].Split(';')[0]!=path.Path)return;
        if(branchLayer==null){
            branchLayer=new Canvas{ClipToBounds=true};
            Add(branchLayer,2,0,1);
        }
        var panel=new Border();
        TimelineHost child=null;
        child=new TimelineHost(panel,h,requestIcon,msg=>{
            if(child!=null && child.branchParent!=null && !msg.StartsWith("L,",StringComparison.Ordinal))
                child.branchParent.send("B,"+path.Path+","+msg);
        });
        child.branchParent=this;child.branchPath=path;
        child.scale=scale;child.snapEnabled=snapEnabled;child.editMode=editMode;
        child.TreeAt=point=>TreeAt==null?"":TreeAt(child.surface.TranslatePoint(point,surface));
        foreach(int index in new[]{0,1,3})child.RowDefinitions[index].Height=new GridLength(0);
        foreach(UIElement element in child.Children)if(element!=child.surface)element.Visibility=Visibility.Collapsed;
        child.Height=child.Header+Lane;
        panel.Child=child;branchViews.Add(path.Path,child);
        branchLayer.Children.Add(panel);
        Dispatch(panel,"TL_RESET",packet,requestIcon,child.send);
        if(cutItems.Count>0)child.MarkCut("otherScope");
    }
    internal void PositionBranches(){
        if(branchLayer==null)return;
        foreach(var child in branchViews.Values){
            var owner=child.branchPath.Owner;
            int lane=VisibleRows.FindIndex(r=>r.Path==child.branchPath);
            double top=Header+lane*Lane-TopOffset;
            double left=Math.Max(0,owner.X-Left);
            double hidden=Math.Max(0,Header-top);
            var panel=child.slot;
            panel.Width=Math.Max(Labels+1,surface.ActualWidth-left);
            panel.Height=child.Header+Lane;
            System.Windows.Controls.Canvas.SetLeft(panel,left);
            System.Windows.Controls.Canvas.SetTop(panel,top-child.Header);
            panel.Clip=new RectangleGeometry(new Rect(Labels,child.Header+hidden,panel.Width-Labels,
                lane<0?0:Math.Max(0,Lane-hidden)));
            double local=Math.Max(0,Left-owner.X);
            if(child.Left!=local){
                child.RestoreLeft(default(LeftAnchor));
                child.surface.Refresh();
            }
        }
    }
    void FlattenBranch(List<TimelineItem> ordered){
        var row=new TimelineRow();
        autoRows.Clear();autoRows.Add(row);VisibleRows.Clear();VisibleRows.Add(row);
        Lanes.Clear();Lanes.Add(row.Blocks);
        foreach(var b in ordered){
            if(b.Kind=="gap" || Filter(b))continue;
            b.AutoRow=row;b.Track=0;
            row.Blocks.Add(b);
        }
    }
    string scope="r",caption;
    internal readonly List<Tuple<string,long,string>> Ancestors=new List<Tuple<string,long,string>>();
    internal bool ReadOnly;
    internal bool Life;
    Button calls;
    bool IsLifecycleMain(TimelineItem b){return Life && b.Mark=="main";}
    internal bool CanExpand(TimelineItem b){
        if(IsBranch || b.Paths.Count==0)return false;
        if(!b.IsInlineOwner)return true;
        return scope=="r" && !Life && !Partial && branchPackets!=null &&
            (!b.IsMacroCall || b.Paths.Count==1) && b.Paths.All(p=>branchPackets.ContainsKey(p.Path));
    }
    string[] pathWords;
    Button home;
    readonly TextBlock scopeTitle=new TextBlock{TextTrimming=TextTrimming.CharacterEllipsis};
    readonly HashSet<string> filtered=new HashSet<string>();
    readonly HashSet<string> OpenPaths=new HashSet<string>();
    readonly Dictionary<string,List<TimelineRow>> states=new Dictionary<string,List<TimelineRow>>();
    internal string P(int n){return pathWords[n];}
    internal string ParentPath {get{int i=scope.LastIndexOf('.');return i<0?"":scope.Substring(0,i);}}
    void ReadScope(string[] h){
        var route=h[122].Split(';');
        Ancestors.Clear();
        foreach(string raw in route.Skip(1)){
            var a=raw.Split(',');
            Ancestors.Add(Tuple.Create(a[0],long.Parse(a[1]),Decode(a[2])));
        }
        bool life=h[130]!="";
        if(scope!=route[0] || life!=Life){
            states[Life?"life":scope]=autoRows;
            scope=route[0];
            Life=life;
            if(!states.TryGetValue(Life?"life":scope,out autoRows)){autoRows=new List<TimelineRow>();rowsInitialized=false;}
            else rowsInitialized=true;
            ScrollVertical(0);
        }
        caption=Decode(h[123]);
        ReadOnly=h[128]=="1" || (IsBranch && branchPath.ReadOnly);
        scopeTitle.Text=Life?Word(21):(ParentPath==""?"":"↰ ")+caption.Split('›').Last().Trim();
        home.ToolTip=Life?Word(21):caption;
        System.Windows.Automation.AutomationProperties.SetName(home,Life?Word(21):caption);
    }
    void ReadPaths(TimelineItem b,string[] f){
        b.Low=long.Parse(f[16]);b.High=long.Parse(f[17]);
        if(f[18]=="")return;
        b.Pauses=new List<Tuple<long,long>>();b.Paths=new List<TimelinePath>();
        var info=f[18].Split(';');
        b.Choice=int.Parse(info[0]);b.Cycles=long.Parse(info[1]);b.Extra=long.Parse(info[2]);
        b.Retry=long.Parse(info[3]);
        foreach(string raw in info[5].Split(new[]{','},StringSplitOptions.RemoveEmptyEntries)){
            var span=raw.Split(':');
            b.Pauses.Add(Tuple.Create(long.Parse(span[0]),long.Parse(span[1])));
        }
        // 记录引用的配置序号。相同次数的循环可能共享标签，重放时还需核对所属指令。
        string serial=b.IsInlineOwner?Decode(info[4]):null;
        if(b.IsInlineOwner)b.InlineTip=Decode(info[6]);
        foreach(var raw in info.Skip(7)){
            var fields=raw.Split(',');
            var path=new TimelinePath{Owner=b,OwnerSerial=serial,Path=fields[0],Caption=Decode(fields[1]),Duration=long.Parse(fields[2]),ReadOnly=fields[3]=="1",Unknown=int.Parse(fields[4])};
            foreach(var text in fields.Skip(5)){
                var a=text.Split(':');
                path.Blocks.Add(Tuple.Create(long.Parse(a[0]),long.Parse(a[1]),Decode(a[2]),a.Length>3?a[3]:""));
            }
            b.Paths.Add(path);
        }
    }
    void ScopeTools(Panel panel){
        var title=new DockPanel();
        var arrow=new TextBlock{Text=" ▾"};
        DockPanel.SetDock(arrow,Dock.Right);
        title.Children.Add(arrow);
        title.Children.Add(scopeTitle);
        home=Tool(title,"",Navigation);
        home.Width=120;
        scopeTitle.MaxWidth=90;
        panel.Children.Add(home);
    }
    internal void Navigate(string path,long round=1){if(path!="")Request("navigate","",round,0,0,path);}
    void Navigation(){
        var popup=ScopeMenu();
        popup.IsOpen=true;
    }
    ContextMenu ScopeMenu(){
        var popup=ThemedMenu(home,PlacementMode.Bottom);
        popup.VerticalOffset=2;
        popup.MinWidth=Math.Max(104,home.ActualWidth);
        popup.FontSize=home.FontSize;
        var itemTemplate=TryFindResource("RmtTimelineMenuItem") as ControlTemplate;
        Action<string,Action,bool> add=(text,run,selected)=>{
            if(popup.Items.Count>0)popup.Items.Add(new Separator());
            Entry(popup,text,run,true,selected);
            var item=(MenuItem)popup.Items[popup.Items.Count-1];
            if(itemTemplate!=null)item.Template=itemTemplate;
        };
        string path="r";
        var parts=scope.Split('.');
        int i=0;
        foreach(string title in caption.Split('›')){
            if(i>=parts.Length)break;
            if(i>0)path+="."+parts[i];
            string dest=path;
            add(title.Trim(),delegate{if(dest!=scope)Navigate(dest);else if(Life)Request("life","",0,0,0,"");},path==scope && !Life);
            i++;
        }
        if(scope=="r")add(Word(21),delegate{Request("life","",0,0,0,"");},Life);
        return popup;
    }
    void SetExpansion(bool open){
        filtered.Clear();OpenPaths.Clear();
        if(open)foreach(var b in items)if(!b.IsInlineOwner && CanExpand(b))OpenPaths.Add(b.Paths[0].Path);
        if(!open)OpenInline(null);
        else if(inlineId==null)OpenInline(items.FirstOrDefault(b=>b.IsInlineOwner && CanExpand(b)));
        Rebuild(false);
    }
    Button FoldTool(string glyph,string tip,Action run){
        var button=new Button{Content=glyph,ToolTip=tip,FontFamily=new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
            Width=31,Height=31,FontSize=14,Margin=new Thickness(2,0,2,0),Cursor=Cursors.Hand};
        button.SetResourceReference(StyleProperty,"RmtFoldToolBtn");
        System.Windows.Automation.AutomationProperties.SetName(button,tip);
        button.Click+=delegate{run();};
        return button;
    }
    static void SetFoldState(Button button,bool active){
        button.Tag=active?"DebugToolbarOpen":"";
        button.SetResourceReference(Control.ForegroundProperty,active?"ActionText":"TextMain");
    }
    void ViewTools(Panel strip){
        strip.Children.Add(FoldTool("\uE740",P(10),delegate{SetExpansion(true);}));
        strip.Children.Add(FoldTool("\uE73F",P(24),delegate{SetExpansion(false);}));
        calls=FoldTool("\uEF90",Word(20),delegate{
            if(Waiting || Partial)return;
            // 优先切到选中的宏操作，否则先收起已展开的宏操作。
            TimelineItem target=Selected;
            if(target==null || !target.IsMacroCall || !CanExpand(target)){
                if(inlineId==null || !byId.TryGetValue(inlineId,out target) || !target.IsMacroCall)
                    target=items.FirstOrDefault(b=>b.IsMacroCall && CanExpand(b));
            }
            if(target!=null)Expand(target);
        });
        strip.Children.Add(calls);
    }
    internal void Expand(TimelineItem b,bool toggle=true){
        if(!CanExpand(b))return;
        var key=b.Paths[0].Path;
        if(b.IsInlineOwner)OpenInline(toggle && InlineOpen(b)?null:b);
        else if(!OpenPaths.Add(key)&&toggle)OpenPaths.Remove(key);
        Rebuild(false);
    }
    void InsertPaths(TimelineRow row){
        foreach(var b in row.Blocks){
            if(!CanExpand(b) || !Expanded(b))continue;
            var visible=filtered.Contains(b.Paths[0].Path)?b.Paths.Skip(b.Choice-1).Take(1):b.Paths;
            foreach(var path in b.IsInlineOwner?b.Paths.AsEnumerable():visible.SelectMany(p=>p.Tracks())){
                if(b.IsInlineOwner)BeginBranch(path);
                var sub=new TimelineRow{Path=path,Locked=true,Kind="path",Key=path.Caption};
                VisibleRows.Add(sub);Lanes.Add(sub.Blocks);
            }
        }
    }
}
internal sealed partial class TimelineSurface {
    void DrawPath(DrawingContext dc,TimelinePath path,double y){
        var owner=path.Owner;
        bool alternative=owner.Paths.Count>1 && owner.Paths[owner.Choice-1].Path!=path.Path;
        var brush=alternative?Brushes.SlateGray:accent;
        Text(dc,(path.ReadOnly?"↗ ":"↳ ")+path.Caption,5,y+Row/2,Label-8,ink);
        if(owner.IsInlineOwner)return;
        dc.PushClip(new RectangleGeometry(new Rect(Label,y,ActualWidth-Label,Row)));
        long originMs=owner.Start+owner.Extra;
        long first=path.Duration>0?Math.Max(0,((long)host.Inverse(host.Left)-originMs)/path.Duration):0;
        long count=path.Duration<=0?Math.Min(owner.Cycles,1):owner.Cycles;
        long stride=1;
        for(long k=first;k<count;k+=stride){
            long at=originMs+k*path.Duration;
            double x=host.At(at,owner.Segment)+Offset;
            if(x>ActualWidth)break;
            double step=host.Project(at+path.Duration,false)+Offset-x;
            stride=step<3 && path.Duration>0?Math.Max(1,(long)((host.Inverse(x-Offset+3)-originMs)/path.Duration)-k):1;
            dc.PushOpacity(k==0?.18:.08);
            dc.DrawRectangle(brush,null,new Rect(x,y+1,Math.Max(3,step-1),Row-2));dc.Pop();
            dc.PushOpacity(k==0?1:.55);
            foreach(var item in path.Blocks){
                double left=Offset+host.At(at+item.Item1,owner.Segment);
                double w=Math.Max(TimelineHost.MinBlockWidth,Offset+host.Project(at+item.Item2,false)-left);
                if(left+w<Label||left>ActualWidth)continue;
                dc.DrawRoundedRectangle(brush,null,new Rect(left,y+4,w,Row-8),2,2);
                CommandFace(dc,new Rect(left,y+4,w,Row-8),item.Item4,item.Item3);
            }
            if(step>48 && owner.Cycles>1){
                dc.DrawRectangle(Brushes.SlateGray,null,new Rect(x+step-32,y+5,30,Row-10));
                Text(dc,"×"+(k+1),x+step-28,y+Row/2,26,Brushes.White);
            }
            dc.Pop();
        }
        foreach(var pause in owner.Pauses){
            double start=host.At(originMs+pause.Item1,owner.Segment);
            var rect=new Rect(Offset+start,y+2,Math.Max(1,host.Project(originMs+pause.Item2,false)-start),Row-4);
            dc.DrawRectangle(Brushes.DimGray,null,rect);
            Text(dc,"Ⅱ",rect.Left+2,y+Row/2,rect.Width-2,Brushes.White);
        }
        dc.Pop();
    }
    void DrawRange(DrawingContext dc,TimelineItem b,Rect rect){
        double lo=(b.IsWait?host.WaitBoundary(b):host.At(b.Start+b.Low,b.Segment))+Offset;
        double hi=(b.IsWait?b.Right:host.Project(b.Start+b.High,false))+Offset;
        var random=Rect.Intersect(rect,new Rect(lo,rect.Top,Math.Max(0,hi-lo),rect.Height));
        if(random.IsEmpty || random.Width<=0)return;
        dc.PushClip(new RectangleGeometry(random));
        if(!b.IsWait){
            dc.PushOpacity(.28);
            dc.DrawRectangle(Brushes.DarkGoldenrod,null,random);
            dc.Pop();
        }
        dc.PushOpacity(b.IsWait?.24:.42);
        var pen=new Pen(Brushes.White,1);
        // Start before the boundary so the top-left corner is hatched as well.
        double first=lo+Math.Floor((random.Left-rect.Height-lo)/6)*6;
        for(double x=first;x<random.Right;x+=6)
            dc.DrawLine(pen,new Point(x,rect.Bottom),new Point(x+rect.Height,rect.Top));
        dc.Pop();
        dc.Pop();
    }
    bool navigatedOnPress;
    bool PathDown(Point p,MouseButton button,int clicks){
        var row=RowAt(p);
        if(row!=null && row.Path!=null && button!=MouseButton.Middle){
            if(button==MouseButton.Left){
                var path=row.Path;
                if(!host.Life && !path.Owner.IsInlineOwner){
                    long round=path.Duration==0?1:Math.Max(1,Math.Min(path.Owner.Cycles,1+(long)((host.Inverse(p.X-Offset)-path.Owner.Start-path.Owner.Extra)/path.Duration)));
                    navigatedOnPress=true;
                    host.Navigate(path.Path,round);
                }
            }
            return true;
        }
        if(button!=MouseButton.Left || p.X<Label)return false;
        var b=AtPoint(p).FirstOrDefault();
        if(b==null)return false;
        if(host.Life && host.Locked(b)){
            host.Pick(b,1);return true;
        }
        if(b.Paths.Count>0){
            Focus();last=p;
            bool arrow=host.CanExpand(b) && p.X-Offset-b.X<19;
            if(clicks==2){
                if(!arrow && (host.IsBranch || b.IsInlineOwner))host.Pick(b,2);
                else if(!host.Life && !arrow)host.Navigate(b.Paths[b.Choice-1].Path);
                return true;
            }
            if(arrow || host.ReadOnly || host.Locked(b)){
                host.Pick(b,1);
                if(arrow)host.Expand(b);
            }else BeginBlock(b,p,clicks);
            return true;
        }
        if(host.ReadOnly){host.Pick(b,1);return true;}
        return false;
    }
    bool RangeMove(Gesture g,double dx){
        var b=g.Block;
        long delta=(long)Math.Round((dx+host.Left-g.DownScroll)/host.Zoom);
        if(g.Op=="move")return false;
        if(b.IsWait){
            long current=b.WaitValue(g.Op);
            long target=Math.Max(0,b.Start+current+delta);
            long snapped=SnapGapTime(target,b.Segment,out g.Snap);
            long value=Math.Max(0,snapped-b.Start);
            if(b.WaitInSeconds){
                // 时长模式以整秒保存，跨过拖动阈值后至少调整一秒。
                long change=(long)Math.Round(delta/1000.0,MidpointRounding.AwayFromZero);
                if(change==0 && Math.Abs(dx)>=4)change=Math.Sign(delta);
                value=Math.Max(1000,current+change*1000);
            }else if(g.Op=="waitLow")value=Math.Min(value,b.High-1);
            else value=Math.Min(uint.MaxValue,Math.Max(value,g.Op=="waitHigh"?b.Low+1:0));
            if(value!=snapped-b.Start)g.Snap=double.NaN;
            g.Z=value;
            if(value==current){host.CancelPreview();CursorLayer();return true;}
        }else if(b.Mark=="random" || b.Mark=="randvar"){
            if((g.Op=="lower" && b.LowVar) || (g.Op=="upper" && b.HighVar) || (g.Op!="lower" && g.Op!="upper"))return false;
            double line;
            long edge=b.Start+(g.Op=="lower"?b.Low:b.High);
            long snapped=SnapGapTime(Math.Max(0,edge+delta),b.Segment,out line);
            g.Snap=line;
            long value=Math.Max(0,snapped-b.Start);
            if(g.Op=="lower")g.Z=b.HighVar?value:Math.Min(b.High,value);
            else g.Z=b.LowVar?value:Math.Max(b.Low,value);
        }else if(g.Op=="downEdge")g.A=Math.Max(0,g.Start+delta);
        else if(g.Op=="upEdge")g.Z=Math.Max(0,g.End+delta);
        else if(g.Op=="retry")g.Z=Math.Max(0,b.Retry+delta);
        else return false;
        if(g.Op!="downEdge")g.A=b.Start;
        ProjectResize(g);
        if(!host.LocalResize)host.Edit(b,g.Op,g.A,g.Z,true);
        if(b.Kind=="gap" && !host.LocalResize)Refresh();
        else CursorLayer();
        return true;
    }
}

// The tree and timeline share one window. Resolve both ends against the current projection.
internal sealed partial class TimelineHost {
    internal Func<Point,string> TreeAt;
    internal TimelineSurface Canvas {get{return surface;}}
    internal void Transfer(string ids,long ms,int segment,string spec,bool preview,bool collapse=false){
        if(preview && watch.ElapsedMilliseconds-lastPreview<75)return;
        lastPreview=watch.ElapsedMilliseconds;
        Request("drop",ids,ms,segment,preview?++ticket:0,spec,collapse);
    }
    internal void FromTree(string id,Point p,bool commit){
        if(ReadOnly || Waiting)return;
        var row=surface.PathAt(p);
        var child=row==null?null:BranchHost(row.Path);
        if(p.X<Labels || row!=null && row.ReadOnly || child!=null && surface.TranslatePoint(p,child.Canvas).X<Labels){
            surface.MarkDrop(null,0,0);Message(EditWord(3),2);return;
        }
        int segment;
        long time=surface.DropTime(p,row,out segment);
        string input="tree~"+(row==null?"":row.Path);
        TimelineItem source;
        surface.MarkDrop(commit?null:row,time,byId.TryGetValue(id,out source)?source.End-source.Start:0);
        Transfer(id,time,segment,input,!commit,commit && (Keyboard.Modifiers & ModifierKeys.Shift)!=0);
    }
}

internal sealed partial class TimelineSurface {
    // 分支只占一行，间隔保留为空白距离，原子命中优先于背后的等待。
    TimelineItem BranchGapAt(Point p){
        if(!host.IsBranch || p.X<Label || p.Y<host.Header || AtPoint(p).Any())return null;
        double x=p.X-Offset;
        for(int i=host.FirstRulerGap(x-3);i<host.Gaps.Count;i++){
            var gap=host.Gaps[i];
            if(gap.X>x+3)break;
            if(gap.Start==gap.End?Math.Abs(x-gap.X)<=3:x>=gap.X && x<host.GapRight(gap))return gap;
        }
        return null;
    }
    internal TimelinePath PathAt(Point point){
        var r=RowAt(point);
        return r==null?null:r.Path;
    }
    internal long DropTime(Point point,TimelinePath path,out int seg){
        long ms=host.Time(point.X-Offset,out seg);
        if(path==null)return ms;
        var child=host.BranchHost(path.Path);
        if(child!=null){
            var translated=TranslatePoint(point,child.Canvas);
            return child.Time(translated.X-child.Canvas.Offset,out seg);
        }
        seg=0;
        var b=path.Owner;
        long local=Math.Max(0,ms-b.Start-b.Extra);
        return path.Duration>0 && b.Cycles>1 && local<path.Duration*b.Cycles?local%path.Duration:local;
    }
    TimelinePath proposed;
    long dropMs,dropDuration;
    TimelineSurface branchTarget;
    Rect branchIndicator=Rect.Empty;
    bool branchInvalid;
    void IndicateBranch(TimelineHost dest,int lane,long at,long span,int seg,bool invalid){
        var view=dest.Canvas;
        double x=dest.At(at,seg);
        branchTarget=view;
        view.branchInvalid=invalid;
        view.branchIndicator=new Rect(x+view.Offset,dest.Header+lane*Row-dest.TopOffset+3,
            Math.Max(TimelineHost.MinBlockWidth,dest.Project(at+span,false)-x),Row-6);
        view.CursorLayer();
    }
    void ClearTransfer(){
        if(branchTarget==null)return;
        branchTarget.branchIndicator=Rect.Empty;
        branchTarget.CursorLayer();
        branchTarget=null;
    }
    // 跨区域拖放用目标控件自己的坐标转换，父层折叠、原子列不会污染子层时间。
    bool TransferBranch(Gesture g,Point p){
        var root=host.RootView;
        if(!root.HasBranches || (g.Op!="move" && g.Op!="atomMove"))return false;
        var main=root.Canvas;
        var pos=TranslatePoint(p,main);
        var row=main.RowAt(pos);
        var dest=row!=null && row.Path!=null?root.BranchHost(row.Path.Path):root;
        if(dest==host || (dest==null && !host.IsBranch))return false;
        if(dest==null)dest=root;
        var surface=dest.Canvas;
        var point=TranslatePoint(p,surface);
        g.FoldPending=false;g.Snap=double.NaN;g.Target=null;g.Blocked=g.Occupied=false;
        g.At=dest.Time(point.X-surface.Offset,out g.Seg);
        g.Ids=string.Join("+",host.Group(g.Block).Select(x=>x.Id));
        g.Drop="path~"+dest.LocalScope;
        long span=g.End-g.Start;
        g.Blocked=dest.InBlockedGap(g.At,g.Seg) || dest.InBlockedGap(g.At+span,g.Seg);
        g.Target=surface.RowAt(point);
        g.Invalid=row==null || g.Target==null || g.Target.Locked || dest.ReadOnly || dest.Waiting ||
            point.X<Label || point.X>=surface.ActualWidth || g.Blocked;
        g.Level=g.Invalid?2:1;
        if(g.Target!=null)IndicateBranch(dest,dest.VisibleRows.IndexOf(g.Target),g.At,span,g.Seg,g.Invalid);
        if(g.Invalid){
            host.CancelPreview();
            host.Message(g.Blocked || (g.Target!=null && g.Target.Locked)?InvalidReason(g):host.EditWord(3),2);
        }else host.Transfer(g.Ids,g.At,g.Seg,g.Drop,true);
        CursorLayer();
        return true;
    }
    internal void MarkDrop(TimelinePath path,long ms,long duration){
        ClearTransfer();
        var dest=path==null?null:host.BranchHost(path.Path);
        if(dest!=null){
            proposed=null;
            int seg=dest.SegmentAt(ms);
            IndicateBranch(dest,0,ms,duration,seg,dest.InBlockedGap(ms,seg));
            CursorLayer();
            return;
        }
        if(path==null && proposed==null)return;
        proposed=path;dropMs=ms;dropDuration=duration;
        CursorLayer();
    }
    void DrawDrop(DrawingContext dc){
        if(!branchIndicator.IsEmpty)Shade(dc,branchIndicator,branchInvalid?Brushes.Firebrick:Brushes.DarkOrange);
        if(proposed==null)return;
        var b=proposed.Owner;
        int index=host.VisibleRows.FindIndex(r=>r.Path==proposed);
        if(index<0)return;
        long start=b.Start+b.Extra+dropMs,period=proposed.Duration;
        long first=period>0?Math.Max(0,((long)host.Inverse(host.Left)-dropDuration-start)/period):0;
        var color=drag!=null && drag.Level==2?Brushes.Firebrick:Brushes.DarkOrange;
        for(long k=first;k<(period>0?b.Cycles:1);k++){
            long t=start+k*period;
            double x=host.At(t,b.Segment)+Offset;
            if(x>ActualWidth)break;
            double width=Math.Max(TimelineHost.MinBlockWidth,host.Project(t+dropDuration,false)+Offset-x);
            if(period>0)k=Math.Max(k,(long)((host.Inverse(x-Offset+4)-start)/period)-1);
            Shade(dc,new Rect(x,host.Header+index*Row-host.TopOffset+3,width,Row-6),color);
        }
    }
    long breadcrumbSince=-1;
    bool parentOpen;
    void PaintParents(DrawingContext dc){
        if(!parentOpen || drag==null)return;
        int i=0;
        foreach(var parent in host.Ancestors){
            double y=Row*i++;
            if(y>=ActualHeight)break;
            dc.DrawRectangle(Brushes.SlateGray,new Pen(Brushes.White,1),new Rect(0,y,ActualWidth,Row));
            Text(dc,"↰ "+parent.Item3,4,y+Row/2,Label-5,Brushes.White);
            Text(dc,"0 ms",Label+4,y+Row/2,70,Brushes.White);
            Text(dc,parent.Item2+" ms",Math.Max(Label+80,ActualWidth-110),y+Row/2,108,Brushes.White);
        }
        if(last.Y>=0 && last.Y<host.Ancestors.Count*Row)
            dc.DrawLine(new Pen(Brushes.White,2),new Point(last.X,0),new Point(last.X,i*Row));
    }
    string hoverId;
    long hoverSince;
    internal void HoverPath(Point point){
        if(host.IsBranch)return;
        if(drag!=null && host.Ancestors.Count>0 && point.Y<0 && point.Y>=-30 && point.X<180){
            if(breadcrumbSince<0)breadcrumbSince=clock.ElapsedMilliseconds;
            if(!parentOpen && clock.ElapsedMilliseconds-breadcrumbSince>=500){parentOpen=true;CursorLayer();}
            return;
        }
        breadcrumbSince=-1;
        if(parentOpen)return;
        var b=AtPoint(point).FirstOrDefault(x=>x.Paths.Count>0);
        if(b==null){hoverId=null;return;}
        if(hoverId!=b.Id){hoverId=b.Id;hoverSince=clock.ElapsedMilliseconds;}
        else if(clock.ElapsedMilliseconds-hoverSince>=500 && !host.Expanded(b))host.Expand(b,false);
    }
    bool TransferMove(Gesture g,Point p){
        g.Drop=null;
        proposed=null;
        ClearTransfer();
        if(TransferBranch(g,p))return true;
        if(g.Op!="move")return false;
        var path=PathAt(p);
        if(parentOpen && p.Y>=0 && p.Y<host.Ancestors.Count*Row){
            var parent=host.Ancestors[(int)(p.Y/Row)];
            g.Drop="path~"+parent.Item1;
            g.At=(long)Math.Round(parent.Item2*Math.Max(0,Math.Min(1,(p.X-Label)/Math.Max(1,ActualWidth-Label))));
            g.Seg=0;
        }else if(p.Y<0){
            if(host.ParentPath!="" && p.X<180 && p.Y>=-30){
                g.Drop="path~"+host.ParentPath;
                g.At=0;g.Seg=0;
            }else{
                string hit=host.TreeAt==null?"":host.TreeAt(p);
                if(string.IsNullOrEmpty(hit)){g.Invalid=true;return true;}
                g.Drop="node~"+hit;g.At=0;g.Seg=0;
            }
        }else if(path!=null){
            if(path.ReadOnly||p.X<Label){g.Invalid=true;host.Message(host.EditWord(3),2);return true;}
            g.Drop="path~"+path.Path;
            g.At=DropTime(p,path,out g.Seg);
            MarkDrop(path,g.At,g.End-g.Start);
        }else return false;
        g.Invalid=false;g.Target=null;
        g.Ids=string.Join("+",host.Group(g.Block).Select(x=>x.Id));
        host.Transfer(g.Ids,g.At,g.Seg,g.Drop,true);
        return true;
    }
}
