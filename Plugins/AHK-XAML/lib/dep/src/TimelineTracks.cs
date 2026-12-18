using System;
using System.Linq;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

// Rows are local to an editor. Only an explicit command edit goes back through Request.
internal sealed class TimelineRow
{
    internal string Key="",Target="",Kind="";
    internal bool Hidden,Locked;
    internal TimelinePath Path;
    internal readonly List<TimelineItem> Blocks=new List<TimelineItem>();
    internal bool Fits(TimelineItem b){
        if(Blocks.Count==0)return true;
        var prev=Blocks[Blocks.Count-1];
        return prev.Last<b.Segment || (prev.Last==b.Segment && prev.End<=b.Start && !prev.Dynamic);
    }
}
internal enum TimelineTool {Select,Draw,Erase,Split}
internal sealed partial class TimelineHost
{
    List<TimelineRow> autoRows=new List<TimelineRow>(),keyRows=new List<TimelineRow>();
    internal readonly List<TimelineRow> VisibleRows=new List<TimelineRow>();
    List<TimelineRow> Rows {get{return ByKey?keyRows:autoRows;}}
    string[] trackWords;
    internal string T(int i){return trackWords[i];}
    internal bool ByKey;
    internal TimelineTool ToolMode;
    internal long Hold=100,Pause=50,GridStep,SplitGap,LastHold=100;
    internal bool Repeat;
    internal int PaintMode;
    internal string BrushKey="W",Template="";
    readonly Button[] tools=new Button[4];
    Button modes,brushButton;
    TimelineRow dropRow;
    string dropId;
    internal bool Locked(TimelineItem b){
        return (b.AutoRow!=null && b.AutoRow.Locked)||(b.KeyRow!=null&&b.KeyRow.Locked);
    }
    internal bool Visible(TimelineItem b){return b.Track>=0&&!Filter(b);}
    internal bool Movable(TimelineItem b){return b.Editable && b.Kind!="gap" && Visible(b) && !Locked(b);}
    internal string LockedIds(){
        // 预览请求按鼠标移动频率发送。没有锁定轨道时无需遍历整份投影。
        if(!autoRows.Any(r=>r.Locked) && !keyRows.Any(r=>r.Locked))return "";
        return string.Join("+",items.Where(Locked).Select(b=>b.Id));
    }
    internal static string Device(string key){
        string first=key.Split('⎖')[0];
        if(first.StartsWith("Joy",StringComparison.OrdinalIgnoreCase))return "joy";
        return first.EndsWith("Button",StringComparison.OrdinalIgnoreCase)||first=="XButton1"||first=="XButton2"?"mouse":"key";
    }
    static string Identity(string kind,string key,string target){
        return kind+"\u001f"+key.ToUpperInvariant()+"\u001f"+target;
    }
    static string RowKey(TimelineRow r){return Identity(r.Kind,r.Key,r.Target);}
    void BuildRows(bool tidy,List<TimelineItem> ordered){
        if(tidy){
            foreach(var row in autoRows)row.Blocks.Clear();
            autoRows.RemoveAll(r=>!r.Locked&&!r.Hidden);
        }
        foreach(var row in autoRows)row.Blocks.Clear();
        foreach(var row in keyRows)row.Blocks.Clear();
        var keys=new Dictionary<string,TimelineRow>();
        foreach(var row in keyRows)if(row.Key!="")keys[RowKey(row)]=row;
        foreach(var b in items){
            if(b.Key=="" || b.Kind=="gap" || b.Kind=="comment")continue;
            string id=Identity(b.Kind,b.Key,b.Target);
            TimelineRow r;
            if(!keys.TryGetValue(id,out r)){
                r=keyRows.FirstOrDefault(v=>v.Kind=="" && !v.Hidden && !v.Locked);
                if(r==null){r=new TimelineRow();keyRows.Add(r);}
                r.Key=b.Key;r.Kind=b.Kind;r.Target=b.Target;keys[id]=r;
            }
            b.KeyRow=r;
        }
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
            if(b.Key=="")b.KeyRow=null;
            if(b.KeyRow==null){
                var other=keyRows.FirstOrDefault(r=>r.Kind=="other"&&r.Fits(b));
                if(other==null){other=new TimelineRow{Kind="other"};keyRows.Add(other);}
                b.KeyRow=other;
            }
            if(!Filter(b))b.KeyRow.Blocks.Add(b);
            b.Track=-1;
        }
        while(Rows.Count<5)Rows.Add(new TimelineRow());
        Lanes.Clear();VisibleRows.Clear();
        foreach(var r in Rows){
            if(r.Hidden)continue;
            foreach(var b in r.Blocks)b.Track=Lanes.Count;
            VisibleRows.Add(r);Lanes.Add(r.Blocks);InsertPaths(r);
        }
        if(Selected!=null && Selected.Kind!="gap" && Selected.Kind!="comment" && !Visible(Selected))Selected=null;
        groupSelection.RemoveWhere(id=>!byId.ContainsKey(id)||!Visible(byId[id]));
        dropRow=null;dropId=null;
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
    internal void Relocate(TimelineItem b,TimelineRow target){
        if(!Movable(b)||ByKey||target.Locked||target.Hidden)return;
        int i=autoRows.IndexOf(target);
        var row=autoRows.Where(r=>!r.Locked&&!r.Hidden&&!r.Blocks.Any(x=>x!=b&&x.Segment==b.Segment&&x.Start<b.End&&b.Start<x.End))
            .OrderBy(r=>Math.Abs(autoRows.IndexOf(r)-i)).FirstOrDefault();
        if(row==null){row=new TimelineRow();autoRows.Add(row);}
        b.AutoRow=row;Rebuild(false);Reveal(b.X,b.Track);
    }
    internal void DropOn(TimelineRow row,string id){dropRow=row;dropId=id;}
    internal void SortRow(TimelineRow r,TimelineRow target){
        if(r==target || !Rows.Contains(target))return;
        int i=Rows.IndexOf(target);Rows.Remove(r);Rows.Insert(i,r);Rebuild(false);
    }
    internal string Title(int i){
        var r=VisibleRows[i];
        string name=r.Key==""?Word(1)+" "+(i+1):r.Key;
        return (r.Locked?"▣ ":"")+(r.Target!=""?"↗ ":"")+name;
    }
    internal string HiddenText(){
        int n=Rows.Count(r=>r.Hidden);
        return n>0?"    "+T(41)+" "+n:"";
    }
    void AddKeys(IEnumerable<string> list,bool chord){
        var names=list.Where(s=>!string.IsNullOrWhiteSpace(s)).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if(names.Length==0)return;
        if(chord)names=new[]{string.Join("⎖",names)};
        foreach(string key in names){
            string kind=Device(key);
            if(keyRows.Any(r=>RowKey(r)==Identity(kind,key,"")))continue;
            var row=keyRows.FirstOrDefault(r=>r.Kind==""&&!r.Hidden&&!r.Locked&&r.Blocks.Count==0);
            if(row==null){row=new TimelineRow();keyRows.Add(row);}
            row.Key=key;row.Kind=kind;
        }
        BrushKey=names[0];Template="";UpdateTools();Rebuild(false);
    }
    internal void KeysPicked(string payload){
        var f=payload.Split('|');
        if(f.Length!=2)return;
        AddKeys(f[1].Split(','),f[0]=="1");
        if(!brushOnly && f[0]!="2")ChangeMode(true);
        if(f[0]=="2" && pendingPaint!=null){
            var action=pendingPaint;pendingPaint=null;action();
        }
    }
    internal string BrushTarget {get{return Template!="" && byId.ContainsKey(Template)?byId[Template].Target:"";}}
    Action pendingPaint;
    bool brushOnly;
    internal void Picker(Action done=null,bool brush=false){
        brushOnly=brush;
        pendingPaint=done;
        Request("picker","",done==null?0:2,0,0,"");
    }
    void Entry(ItemsControl list,string label,Action run,bool enabled=true,bool check=false){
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
    void AddKeyMenu(ItemsControl menu,bool brush=false){
        Entry(menu,T(6)+"…",delegate{Picker(null,brush);});
        Entry(menu,T(7)+"…",delegate{brushOnly=brush;pendingPaint=null;Request("picker","",1,0,0,"");});
        var sets=new Dictionary<string,string>{
            {"WASD","W A S D"},{T(9),"Up Left Down Right"},{T(8),"LButton RButton MButton XButton1 XButton2"},
            {T(10),"1 2 3 4 5 6 7 8 9 0"},{"F1–F12",string.Join(" ",Enumerable.Range(1,12).Select(n=>"F"+n))},
            {T(11),"JoyA JoyB JoyX JoyY JoyLB JoyRB JoyBack JoyStart JoyLS JoyRS JoyDpadUp JoyDpadLeft JoyDpadDown JoyDpadRight"}
        };
        foreach(var pair in sets){
            var keys=pair.Value.Split(' ');
            Entry(menu,pair.Key,delegate{AddKeys(keys,false);if(!brush)ChangeMode(true);});
        }
    }
    internal void RowMenu(TimelineRow r){
        var menu=new ContextMenu();
        int i=Rows.IndexOf(r);
        Entry(menu,T(37),delegate{Rows.Insert(i,new TimelineRow());Rebuild(false);});
        Entry(menu,T(38),delegate{Rows.Insert(i+1,new TimelineRow());Rebuild(false);});
        AddKeyMenu(Sub(menu,T(6)));
        Entry(menu,T(15),delegate{SortRow(r,Rows[i-1]);},i>0);
        Entry(menu,T(16),delegate{SortRow(r,Rows[i+1]);},i+1<Rows.Count);
        Entry(menu,T(17),delegate{r.Locked=!r.Locked;surface.Refresh();},true,r.Locked);
        Entry(menu,T(18),delegate{r.Hidden=true;Rebuild(false);});
        Entry(menu,T(39),delegate{foreach(var other in Rows)other.Hidden=other!=r;Rebuild(false);});
        Entry(menu,T(19),ShowAll);
        Entry(menu,T(20),delegate{Choose(r.Blocks,false);},r.Blocks.Count>0);
        Entry(menu,T(21),delegate{Erase(r.Blocks);},r.Blocks.Count>0 && !r.Locked && r.Blocks.All(Movable));
        Entry(menu,T(40),delegate{Rows.Remove(r);Rebuild(false);},!r.Locked&&r.Blocks.Count==0);
        Entry(menu,Word(13),delegate{Rebuild(true);});
        Entry(menu,Word(14),ResetTracks);
        menu.IsOpen=true;
    }
    void ShowAll(){foreach(var r in Rows)r.Hidden=false;Rebuild(false);}
    void ResetTracks(){
        autoRows.Clear();keyRows.Clear();ByKey=false;GridStep=0;Repeat=false;PaintMode=0;
        ToolMode=TimelineTool.Select;UpdateTools();Rebuild(true);
    }
    internal void ChangeMode(bool keyed){
        ByKey=keyed;UpdateTools();Scroll(Left,0);Rebuild(false);
    }
    void ModeMenu(){
        var menu=new ContextMenu();
        Entry(menu,T(0),delegate{ChangeMode(false);},true,!ByKey);
        Entry(menu,T(1),delegate{ChangeMode(true);},true,ByKey);
        AddKeyMenu(Sub(menu,T(6)));
        Entry(menu,T(19),ShowAll);
        foreach(int k in new[]{12,13,14}){
            int order=k;
            Entry(menu,T(k),delegate{
                string layout="1234567890QWERTYUIOPASDFGHJKLZXCVBNM";
                var sorted=keyRows.OrderBy(r=>r.Key==""?1:0).ThenBy(r=>order==13?r.Kind:"")
                    .ThenBy(r=>order==14 && r.Key.Length==1?layout.IndexOf(r.Key.ToUpperInvariant(),StringComparison.Ordinal):100)
                    .ThenBy(r=>r.Key,StringComparer.OrdinalIgnoreCase).ToList();
                keyRows.Clear();keyRows.AddRange(sorted);ChangeMode(true);
            });
        }
        Entry(menu,Word(14),ResetTracks);
        menu.IsOpen=true;
    }
    void Settings(){
        var menu=new ContextMenu();
        AddKeyMenu(Sub(menu,T(36)),true);
        var duration=Sub(menu,T(27)+"  "+Hold+" ms");
        foreach(long d in new long[]{10,20,50,100,200,500}){
            long value=d;Entry(duration,d+" ms",delegate{Hold=value;UpdateTools();},true,d==Hold);
        }
        Entry(duration,T(35),delegate{Hold=LastHold;UpdateTools();});
        Entry(duration,T(25)+"…",delegate{Number(T(27),Hold,n=>{if(n>0&&n<=int.MaxValue)Hold=n;UpdateTools();});});
        Entry(menu,T(26)+" · "+T(31),delegate{Repeat=!Repeat;UpdateTools();},true,Repeat);
        Entry(menu,EditWord(11)+"  "+Pause+" ms",delegate{Number(EditWord(11),Pause,n=>Pause=Math.Min(int.MaxValue,n));});
        Entry(menu,T(46)+" · "+T(28)+"  "+SplitGap+" ms",delegate{Number(T(28),SplitGap,n=>SplitGap=n);});
        var overlap=Sub(menu,EditWord(4));
        foreach(int i in new[]{0,1,2}){
            int mode=i;Entry(overlap,T(i==0?22:i+28),delegate{PaintMode=mode;UpdateTools();},true,PaintMode==mode);
        }
        var grid=Sub(menu,T(23));
        foreach(long ms in new long[]{0,1,5,10,20,25,50,100,200,500,1000}){
            long step=ms;Entry(grid,ms==0?T(24):ms+" ms",delegate{GridStep=step;},true,ms==GridStep);
        }
        Entry(grid,T(25)+"…",delegate{Number(T(23),GridStep,n=>GridStep=Math.Min(int.MaxValue,n));});
        menu.IsOpen=true;
    }
    void UpdateTools(){
        modes.Content=T(ByKey?1:0)+" ▾";
        brushButton.Content=BrushKey+" · "+Hold+" ms"+(Repeat?" ×":"")+(PaintMode==0?"":" · "+T(28+PaintMode))+" ▾";
        for(int i=0;i<tools.Length;i++)tools[i].Background=(int)ToolMode==i?Brushes.SteelBlue:Brushes.Transparent;
    }
    void TrackTools(DockPanel bar,string[] h){
        trackWords=h.Skip(73).ToArray();
        var strip=new StackPanel{Orientation=Orientation.Horizontal};
        ScopeTools(strip);
        modes=Tool("",T(1),ModeMenu);strip.Children.Add(modes);
        for(int i=0;i<4;i++){
            int mode=i;
            tools[i]=Tool(new[]{"↖","✎","◩","✂"}[i],T(i+2),delegate{surface.Stop();ToolMode=(TimelineTool)mode;UpdateTools();surface.Focus();});
            strip.Children.Add(tools[i]);
        }
        strip.Children.Add(Tool("＋",T(6),delegate{Picker();}));
        brushButton=Tool("",T(36),Settings);strip.Children.Add(brushButton);
        bar.Children.Add(new Viewbox{Child=strip,StretchDirection=StretchDirection.DownOnly,HorizontalAlignment=HorizontalAlignment.Left});
        UpdateTools();
    }
}
