using System;
using System.Linq;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;

// 菱形吸附的局部位置。参考时刻和相邻列数只用于显示，不写入按键时长。
internal struct TimelineDock {
    internal long Anchor;
    internal int Columns;
    // 0 为普通列，1/2/3 表示左尖、中心、右尖对准吸附线。
    internal int Alignment;
    internal double Inset {get{return (Math.Max(1,Alignment)-1)*TimelineHost.MinBlockWidth/2;}}
    internal TimelineDock(long anchor,int columns,int alignment=0){Anchor=anchor;Columns=columns;Alignment=alignment;}
}
// Manual placement is view state. Persist logical rows, never expanded path indices.
internal sealed class TimelineRow
{
    internal string Key="",Target="",Kind="";
    internal bool Hidden=false,Locked=false;
    internal TimelinePath Path;
    internal readonly List<TimelineItem> Blocks=new List<TimelineItem>();
    internal bool Fits(TimelineItem b){
        if(Blocks.Count==0)return true;
        var prev=Blocks[Blocks.Count-1];
        return prev.Last<=b.Segment && (prev.End<b.Start || (prev.End==b.Start && !prev.Dynamic));
    }
}
internal sealed partial class TimelineHost
{
    List<TimelineRow> autoRows=new List<TimelineRow>();
    bool rowsInitialized;
    internal readonly List<TimelineRow> VisibleRows=new List<TimelineRow>();
    List<TimelineRow> Rows {get{return autoRows;}}
    string[] trackWords;
    internal string T(int i){return trackWords[i];}
    readonly Dictionary<string,TimelineRow> groupDrops=new Dictionary<string,TimelineRow>();
    TimelineRow dropRow;
    string dropId;
    int dropColumn;
    TimelineDock dropDock;
    void ClearDropTarget(){
        groupDrops.Clear();dropRow=null;dropId=null;dropColumn=0;dropDock=default(TimelineDock);
    }
    internal bool Locked(TimelineItem b){
        return IsLifecycleMain(b) || InlineOpen(b) || (b.AutoRow!=null && b.AutoRow.Locked);
    }
    internal bool Visible(TimelineItem b){return b.Track>=0&&!Filter(b);}
    internal string LockedIds(){
        // 预览请求按鼠标移动频率发送。没有锁定轨道时无需遍历整份投影。
        if(!autoRows.Any(r=>r.Locked))return "";
        return string.Join("+",items.Where(Locked).Select(b=>b.Id));
    }
    // Match repeated commands by position, with a language-independent guard against unrelated edits.
    static uint LayoutTag(TimelineItem b){
        uint tag=17;
        foreach(char c in b.Kind+"|"+b.Key+"|"+b.Mark)tag=unchecked(tag*31+c);
        return tag;
    }
    void RestoreLayout(string data){
        foreach(string pair in data.Split(';')){
            var f=pair.Split(':');int pos,lane;uint tag;
            if((f.Length!=3 && f.Length!=4 && f.Length!=6 && f.Length!=7) || !int.TryParse(f[0],out pos) || pos<0 || pos>=items.Count ||
               !int.TryParse(f[1],out lane) || lane<0 || lane>4096 || !uint.TryParse(f[2],out tag))continue;
            var b=items[pos];
            if(LayoutTag(b)!=tag || b.Kind=="gap")continue;
            while(autoRows.Count<=lane)autoRows.Add(new TimelineRow());
            b.AutoRow=autoRows[lane];b.Track=lane;b.Pinned=true;
            int column;
            if(f.Length>=4 && (b.Diamond || b.TimedKey) && int.TryParse(f[3],out column) && column>0 && column<=items.Count)
                b.AtomColumn=column;
            long anchor;int steps;
            if(f.Length>=6 && (b.Diamond || b.TimedKey) && long.TryParse(f[4],out anchor) && anchor>=0 &&
               int.TryParse(f[5],out steps) && steps>=0 && steps<=items.Count*2){
                int edge=0;
                if(f.Length==7 && (!int.TryParse(f[6],out edge) || edge<1 || edge>3))continue;
                b.Dock=new TimelineDock(anchor,(steps%2==0?1:-1)*(steps/2),edge);
            }
        }
    }
    void SaveLayout(string previous=null){
        if(Partial || ReadOnly || Life)return;
        var saved=new List<string>();
        Dictionary<TimelineRow,int> indices=null;
        for(int i=0;i<items.Count;i++){
            var b=items[i];
            if(!b.Pinned || b.AutoRow==null)continue;
            if(indices==null){
                indices=new Dictionary<TimelineRow,int>();
                for(int j=0;j<autoRows.Count;j++)indices[autoRows[j]]=j;
            }
            int lane;
            if(!indices.TryGetValue(b.AutoRow,out lane))continue;
            string entry=i+":"+lane+":"+LayoutTag(b);
            int steps=b.Dock.Columns;
            if(b.AtomColumn>0 || steps!=0 || b.Dock.Alignment!=0)entry+=":"+b.AtomColumn;
            // 轨道配置只允许数字和分隔符，最低位记录左右方向。
            if(steps!=0 || b.Dock.Alignment!=0)entry+=":"+b.Dock.Anchor+":"+(Math.Abs(steps)*2+(steps<0?1:0));
            if(b.Dock.Alignment!=0)entry+=":"+b.Dock.Alignment;
            saved.Add(entry);
        }
        string data=string.Join(";",saved);
        if(data!=previous)send("L,"+Revision+","+scope+","+data);
    }
    void RowsChanged(){
        foreach(var b in items)if(b.AutoRow!=null)b.Pinned=true;
        Rebuild(false);SaveLayout();
    }
    void BuildRows(bool tidy,List<TimelineItem> ordered){
        if(tidy){
            foreach(var b in items){b.Pinned=false;b.AutoRow=null;b.AtomColumn=0;b.Dock=default(TimelineDock);}
            SaveLayout();
            foreach(var row in autoRows)row.Blocks.Clear();
            autoRows.RemoveAll(r=>!r.Locked&&!r.Hidden);
        }
        foreach(var row in autoRows)row.Blocks.Clear();
        List<TimelineItem> pasted=null;
        long parallelTime=-1;
        int parallelSegment=-1,parallelLane=0;
        foreach(var b in ordered){
            if(b.Kind=="gap")continue;
            if(b.PasteLane>=0){
                if(pasted==null)pasted=new List<TimelineItem>();
                pasted.Add(b);
                continue;
            }
            var preferred=b.AutoRow;
            // 没有本地布局时，连续原子按逻辑树顺序并列，手动拖动的轨道保持不变。
            if(b.Diamond && preferred==null){
                if(parallelTime!=b.Start || parallelSegment!=b.Segment){
                    parallelTime=b.Start;parallelSegment=b.Segment;parallelLane=0;
                }
                while(parallelLane<autoRows.Count){
                    var lane=autoRows[parallelLane++];
                    if(lane.Locked || lane.Hidden || !lane.Fits(b))continue;
                    if(lane.Blocks.Count>0 && lane.Blocks.Last().Diamond && lane.Blocks.Last().Start==b.Start)continue;
                    preferred=lane;break;
                }
                if(preferred==null && autoRows.Count<=4096){
                    preferred=new TimelineRow();autoRows.Add(preferred);parallelLane=autoRows.Count;
                }
            }
            if(preferred==null || !autoRows.Contains(preferred) || !preferred.Fits(b)){
                int index=Math.Max(0,b.Track);
                while(autoRows.Count<=index)autoRows.Add(new TimelineRow());
                preferred=Vacant(b,index);
            }
            b.AutoRow=preferred;
            if(!Filter(b))preferred.Blocks.Add(b);
            b.Track=-1;
        }
        // 以同一个偏移寻找整组可用的轨道，保留空行。只和原有指令比较。
        if(pasted!=null){
            int first=pasted.Min(b=>b.PasteLane);
            foreach(var b in pasted)if(b.Diamond)b.Dock=new TimelineDock(b.Start,0,2);
            int start=0;
            for(;start<autoRows.Count;start++){
                bool fits=true;
                foreach(var b in pasted){
                    int lane=start+b.PasteLane-first;
                    if(lane<autoRows.Count && !PlacePaste(b,autoRows[lane],true)){fits=false;break;}
                }
                if(fits)break;
            }
            foreach(var b in pasted){
                int lane=start+b.PasteLane-first;
                while(autoRows.Count<=lane)autoRows.Add(new TimelineRow());
                PlacePaste(b,autoRows[lane],false);
                b.PasteLane=-1;
            }
        }
        if(!rowsInitialized){
            while(Rows.Count<5)Rows.Add(new TimelineRow());
            rowsInitialized=true;
        }else if(Rows.Count==0){
            Rows.Add(new TimelineRow());
        }
        Lanes.Clear();VisibleRows.Clear();
        foreach(var r in Rows){
            if(r.Hidden)continue;
            foreach(var b in r.Blocks)b.Track=Lanes.Count;
            VisibleRows.Add(r);Lanes.Add(r.Blocks);InsertPaths(r);
        }
        if(Selected!=null && Selected.Kind!="gap" && !Visible(Selected))Selected=null;
        groupSelection.RemoveWhere(id=>!byId.ContainsKey(id)||!Visible(byId[id]));
        ClearDropTarget();
    }
    // 为居中原子预留两侧半个图标，避免同轨顺排把粘贴位置推离光标。
    bool PasteFits(TimelineItem left,TimelineItem right){
        // 短按键的最小显示宽度不占用时间，缩放不能改变填充选中的轨道。
        if(left.TimedKey && right.TimedKey)return left.End<=right.Start;
        double extent=(left.End-left.Start)*scale;
        if(left.Diamond)extent=MinBlockWidth-left.Dock.Inset;
        else if(left.TimedKey)extent=Math.Max(extent,MinBlockWidth);
        double inset=right.Diamond?right.Dock.Inset:0;
        return left.Start<right.Start && (right.Start-left.Start)*scale>=extent+inset;
    }
    bool PlacePaste(TimelineItem b,TimelineRow row,bool probe){
        if(row.Locked || row.Hidden)return false;
        var list=row.Blocks;
        int lo=0,hi=list.Count;
        while(lo<hi){
            int mid=(lo+hi)/2;
            // 预检避开原有的同刻指令。写入整组时保留同刻原子的顺序，使左端原子始终排在特殊块前面。
            if(list[mid].Start<b.Start || (!probe && list[mid].Start==b.Start))lo=mid+1;
            else hi=mid;
        }
        if(probe && lo>0){
            var prev=list[lo-1];
            if(prev.Last>b.Segment || prev.End>b.Start || (prev.End==b.Start && prev.Dynamic))return false;
            if(!PasteFits(prev,b))return false;
        }
        if(probe)return lo==list.Count || PasteFits(b,list[lo]);
        b.AutoRow=row;b.Track=-1;
        if(!Filter(b))list.Insert(lo,b);
        return true;
    }
    TimelineRow Vacant(TimelineItem b,int index){
        for(int d=0;d<autoRows.Count;d++){
            foreach(int i in new[]{index+d,index-d}){
                if(i<0||i>=autoRows.Count)continue;
                var r=autoRows[i];
                if(!r.Locked&&!r.Hidden&&r.Fits(b))return r;
            }
        }
        var extra=new TimelineRow();autoRows.Add(extra);return extra;
    }
    internal void Relocate(TimelineItem b,TimelineRow target,int column=0,TimelineDock dock=default(TimelineDock)){
        if(b.IsBarrier||ReadOnly||Partial||Locked(b)||!Visible(b)||target.Locked||target.Hidden||!autoRows.Contains(target))return;
        if(target.Blocks.Any(other=>OverlapsInRow(b,other))){
            Message(T(3),2);
            return;
        }
        var row=target;
        b.AutoRow=row;b.Pinned=true;b.AtomColumn=column;b.Dock=dock;
        Rebuild(false);SaveLayout();RevealLane(b.Track);
    }
    internal void PlaceGroup(TimelineItem block,int offset,bool layoutOnly){
        foreach(var b in Group(block)){
            int target=b.Track+offset;
            while(target>=VisibleRows.Count){
                var extra=new TimelineRow();autoRows.Add(extra);VisibleRows.Add(extra);
            }
            if(layoutOnly){b.AutoRow=VisibleRows[target];b.Pinned=true;}
            else groupDrops[b.Id]=VisibleRows[target];
        }
        if(layoutOnly){Rebuild(false);SaveLayout();}
    }
    static bool OverlapsInRow(TimelineItem a,TimelineItem b){
        return a!=b && a.Start<b.End && b.Start<a.End;
    }
    internal void DropOn(TimelineRow row,string id,int column=0,TimelineDock dock=default(TimelineDock)){
        dropRow=row;dropId=id;dropColumn=column;dropDock=dock;
    }
    internal void SortRow(TimelineRow r,TimelineRow target){
        if(r==target || !Rows.Contains(r) || !Rows.Contains(target))return;
        int i=Rows.IndexOf(target),old=Rows.IndexOf(r);
        var open=Barriers.FirstOrDefault(InlineOpen);
        if(open!=null){
            int locked=Rows.IndexOf(open.AutoRow);
            if(locked>=Math.Min(i,old) && locked<=Math.Max(i,old)){Message(T(44),2);return;}
        }
        Rows.RemoveAt(old);Rows.Insert(i,r);
        RowsChanged();
    }
    internal string Title(int i){
        var r=VisibleRows[i];
        string name=r.Key==""?Word(1)+" "+(autoRows.IndexOf(r)+1):r.Key;
        return (r.Locked?"▣ ":"")+(r.Target!=""?"↗ ":"")+name;
    }
    Action<string> pendingKey;
    internal void KeyPicked(string key){
        var done=pendingKey;pendingKey=null;
        if(done!=null && !string.IsNullOrWhiteSpace(key))done(key);
    }
    internal void PickKey(TimelineRow row,long time,int segment){
        if(InBlockedGap(time,segment)){Message(T(InBarrier(time,segment)?3:2),2);return;}
        pendingKey=key=>{
            dropRow=row;
            Request("addKey","",time,segment,0,key);
        };
        Request("picker","",0,0,0,"");
    }
    internal void Entry(ItemsControl list,string label,Action run,bool enabled=true,bool check=false){
        var option=new MenuItem{Header=label,IsEnabled=enabled,IsChecked=check};
        string rev=Revision;
        option.Click+=delegate(object o,RoutedEventArgs e){
            e.Handled=true;
            Dispatcher.BeginInvoke(new Action(delegate{if(rev==Revision&&IsVisible)run();}));
        };
        list.Items.Add(option);
    }
    internal ContextMenu ThemedMenu(FrameworkElement target=null,PlacementMode placement=PlacementMode.MousePoint){
        var bg=TryFindResource("DropdownBg") as Brush??TryFindResource("BgColor") as Brush??Brushes.White;
        var fg=TryFindResource("TextMain") as Brush??Brushes.Black;
        var sub=TryFindResource("TextSub") as Brush??Brushes.Gray;
        var border=TryFindResource("InputStroke") as Brush??TryFindResource("ControlBorder") as Brush??Brushes.LightGray;
        var ctrlBorder=TryFindResource("ControlBorder") as Brush??border;
        var accent=TryFindResource("Accent") as Brush??Brushes.DodgerBlue;
        var hover=TryFindResource("MainButtonHoverBg") as Brush??accent;
        var menu=new ContextMenu{
            PlacementTarget=target??(FrameworkElement)surface,
            Placement=placement,
            MinWidth=132,
            Padding=new Thickness(0),
            Background=bg,
            Foreground=fg,
            BorderBrush=border,
            BorderThickness=new Thickness(1),
            FontFamily=TextElement.GetFontFamily(this),
            FontSize=Math.Max(12,TextElement.GetFontSize(this)+1)
        };
        menu.Resources["DropdownBg"]=bg;
        menu.Resources["BgColor"]=bg;
        menu.Resources["TextMain"]=fg;
        menu.Resources["TextSub"]=sub;
        menu.Resources["ControlBorder"]=ctrlBorder;
        menu.Resources["InputStroke"]=border;
        menu.Resources["Accent"]=accent;
        menu.Resources["MainButtonHoverBg"]=hover;
        var frame=TryFindResource("RmtTimelineMenu") as ControlTemplate;
        if(frame!=null)menu.Template=frame;
        var itemStyle=TryFindResource("RmtTimelineMenuItemStyle") as Style;
        if(itemStyle!=null)menu.Resources[typeof(MenuItem)]=itemStyle;
        var sepStyle=TryFindResource("RmtTimelineMenuSepStyle") as Style;
        if(sepStyle!=null)menu.Resources[MenuItem.SeparatorStyleKey]=sepStyle;
        return menu;
    }
    internal bool CanDeleteRow(TimelineRow r){
        return !ReadOnly && !Partial && !Life && r!=null && r.Path==null && !r.Locked && r.Blocks.Count==0 && Rows.Count>1;
    }
    internal void AddTrack(){
        if(ReadOnly || Partial || Life || Waiting)return;
        Rows.Add(new TimelineRow());
        RowsChanged();
        ScrollVertical(vertical.Maximum);
    }
    internal void RowMenu(TimelineRow r){
        if(r==null || r.Path!=null || ReadOnly || Partial || Life)return;
        var menu=ThemedMenu();
        Entry(menu,T(1),AddTrack);
        Entry(menu,EditWord(19),delegate{
            if(!CanDeleteRow(r))return;
            Rows.Remove(r);
            RowsChanged();
        },CanDeleteRow(r));
        menu.IsOpen=true;
    }
    void TrackTools(DockPanel bar,string[] h){
        trackWords=h.Skip(73).Take(49).ToArray();
        var strip=new StackPanel{Orientation=Orientation.Horizontal};
        ScopeTools(strip);
        pathWords=h.Skip(132).Select(Decode).ToArray();
        DivideTools(strip);
        ViewTools(strip);
        DivideTools(strip);
        SetupEditing(strip,h);
        DockPanel.SetDock(strip,Dock.Left);
        bar.Children.Add(strip);
    }
}
