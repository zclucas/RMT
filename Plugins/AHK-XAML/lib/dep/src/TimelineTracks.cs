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
    internal TimelineDock(long anchor,int columns){Anchor=anchor;Columns=columns;}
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
    TimelineRow dropRow;
    string dropId;
    int dropColumn;
    TimelineDock dropDock;
    void ClearDropTarget(){
        dropRow=null;dropId=null;dropColumn=0;dropDock=default(TimelineDock);
    }
    internal bool Locked(TimelineItem b){
        return IsLifecycleMain(b) || (b.AutoRow!=null && b.AutoRow.Locked);
    }
    internal bool Visible(TimelineItem b){return b.Track>=0&&!Filter(b);}
    internal bool Movable(TimelineItem b){return b.Editable && b.Kind!="gap" && Visible(b) && !Locked(b);}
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
            if((f.Length!=3 && f.Length!=4 && f.Length!=6) || !int.TryParse(f[0],out pos) || pos<0 || pos>=items.Count ||
               !int.TryParse(f[1],out lane) || lane<0 || lane>4096 || !uint.TryParse(f[2],out tag))continue;
            var b=items[pos];
            if(LayoutTag(b)!=tag || b.Kind=="gap" || b.Kind=="comment")continue;
            while(autoRows.Count<=lane)autoRows.Add(new TimelineRow());
            b.AutoRow=autoRows[lane];b.Track=lane;b.Pinned=true;
            int column;
            if(f.Length>=4 && (b.Diamond || b.TimedKey) && int.TryParse(f[3],out column) && column>0 && column<=items.Count)
                b.AtomColumn=column;
            long anchor;int steps;
            if(f.Length==6 && (b.Diamond || b.TimedKey) && long.TryParse(f[4],out anchor) && anchor>=0 &&
               int.TryParse(f[5],out steps) && steps>=0 && steps<=items.Count*2)
                b.Dock=new TimelineDock(anchor,(steps%2==0?1:-1)*(steps/2));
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
            if(b.AtomColumn>0 || steps!=0)entry+=":"+b.AtomColumn;
            // 轨道配置只允许数字和分隔符，最低位记录左右方向。
            if(steps!=0)entry+=":"+b.Dock.Anchor+":"+(Math.Abs(steps)*2+(steps<0?1:0));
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
        foreach(var b in ordered){
            if(b.Kind=="gap" || b.Kind=="comment")continue;
            var preferred=b.AutoRow;
            if(preferred==null || !autoRows.Contains(preferred) || !preferred.Fits(b)){
                int index=Math.Max(0,b.Track);
                while(autoRows.Count<=index)autoRows.Add(new TimelineRow());
                preferred=Vacant(b,index);
            }
            b.AutoRow=preferred;
            if(!Filter(b))preferred.Blocks.Add(b);
            b.Track=-1;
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
        if(Selected!=null && Selected.Kind!="gap" && Selected.Kind!="comment" && !Visible(Selected))Selected=null;
        groupSelection.RemoveWhere(id=>!byId.ContainsKey(id)||!Visible(byId[id]));
        ClearDropTarget();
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
        if(ReadOnly||Partial||Locked(b)||!Visible(b)||target.Locked||target.Hidden||!autoRows.Contains(target))return;
        int i=autoRows.IndexOf(target);
        var source=b.AutoRow;
        var overlaps=target.Blocks.Where(other=>OverlapsInRow(b,other)).Take(2).ToArray();
        // A point dropped inside a held key must not displace the key to another row.
        if(b.Diamond && overlaps.Length!=0){
            Message(T(3),2);
            return;
        }
        if(source!=null && source!=target && overlaps.Length==1){
            var other=overlaps[0];
            if(!IsLifecycleMain(other) && !source.Blocks.Any(x=>OverlapsInRow(other,x) && x!=b)){
                b.AutoRow=target;other.AutoRow=source;
                b.Pinned=other.Pinned=true;
                Rebuild(false);SaveLayout();Reveal(b.X,b.Track);
                return;
            }
        }
        var row=autoRows.Where(r=>!r.Locked&&!r.Hidden&&!r.Blocks.Any(x=>x!=b&&x.Segment==b.Segment&&x.Start<b.End&&b.Start<x.End))
            .OrderBy(r=>Math.Abs(autoRows.IndexOf(r)-i)).FirstOrDefault();
        if(row==null){row=new TimelineRow();autoRows.Add(row);}
        b.AutoRow=row;b.Pinned=true;b.AtomColumn=column;b.Dock=dock;
        Rebuild(false);SaveLayout();Reveal(b.X,b.Track);
    }
    static bool OverlapsInRow(TimelineItem a,TimelineItem b){
        return a!=b && a.Start<b.End && b.Start<a.End;
    }
    internal void DropOn(TimelineRow row,string id,int column=0,TimelineDock dock=default(TimelineDock)){
        dropRow=row;dropId=id;dropColumn=column;dropDock=dock;
    }
    internal void SortRow(TimelineRow r,TimelineRow target){
        if(r==target || !Rows.Contains(r) || !Rows.Contains(target))return;
        int i=Rows.IndexOf(target);Rows.Remove(r);Rows.Insert(i,r);RowsChanged();
    }
    internal string Title(int i){
        var r=VisibleRows[i];
        string name=r.Key==""?Word(1)+" "+(autoRows.IndexOf(r)+1):r.Key;
        return (r.Locked?"▣ ":"")+(r.Target!=""?"↗ ":"")+name;
    }
    Action<string> pendingKey;
    internal void KeysPicked(string payload){
        var f=payload.Split('|');
        var done=pendingKey;pendingKey=null;
        if(f.Length!=2 || f[0]!="2" || done==null)return;
        string key=f[1].Split(',').FirstOrDefault(k=>!string.IsNullOrWhiteSpace(k));
        if(key!=null)done(key);
    }
    internal void PickKey(TimelineRow row,long time,int segment){
        pendingKey=key=>{
            dropRow=row;
            Request("paint","",time,time+100,0,key+"~100~50~0~"+segment+"~0~");
        };
        Request("picker","",2,0,0,"");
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
    MenuItem Sub(ItemsControl menu,string word){
        var sub=new MenuItem{Header=word};menu.Items.Add(sub);return sub;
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
        Scroll(Left,vertical.Maximum);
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
