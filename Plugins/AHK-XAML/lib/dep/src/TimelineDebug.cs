using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

// Projection-only player. It has no access to the editor bridge or the macro runner.
internal sealed class TimelinePreview
{
    internal sealed class Event {
        internal long Time,Tick,Configured;
        internal string Id,Path,Key,Mark;
        internal bool Up,Unknown;
    }
    internal readonly List<Event> Events=new List<Event>();
    readonly Dictionary<string,List<string[]>> scopes=new Dictionary<string,List<string[]>>();
    readonly Dictionary<string,long> estimates;
    readonly Dictionary<string,Event> down=new Dictionary<string,Event>();
    readonly Dictionary<string,string> axes=new Dictionary<string,string>();
    internal int Position=-1;
    internal long End,Duration;
    internal bool Limited;
    internal TimelinePreview(string[] lines,Dictionary<string,long> values,long duration){
        estimates=values;Duration=duration;
        foreach(string line in lines.Skip(1)){
            var f=line.Split('|');
            if(!scopes.ContainsKey(f[0]))scopes[f[0]]=new List<string[]>();
            scopes[f[0]].Add(f);
        }
        Expand(lines[0].Split('|')[1],0,"",0);
        var ordered=Events.OrderBy(x=>x.Time).ToList();
        Events.Clear();Events.AddRange(ordered);
        long delta=0;
        foreach(var e in Events){
            e.Tick=Math.Max(0,e.Time+delta);
            long value;
            if(!e.Up && estimates.TryGetValue(e.Id,out value) && (e.Mark=="gap" || e.Unknown || e.Mark=="click")){
                delta+=value-e.Configured;
                e.Unknown=false;
            }
        }
        End=Math.Max(0,duration+delta);
    }
    void Expand(string path,long origin,string route,int depth){
        List<string[]> rows;
        if(!scopes.TryGetValue(path,out rows))return;
        if(depth>40){Limited=true;return;}
        foreach(var f in rows){
            if(Events.Count>=100000){Limited=true;return;}
            long a=origin+long.Parse(f[3]),z=origin+long.Parse(f[4]);
            string mark=f[5]=="gap"?"gap":f[6], key=mark=="gap"?(z-a).ToString():f[7];
            if(key!="" && f[2]=="" && z>a && mark=="" && f[5]!="gap")mark="click";
            var e=new Event{Id=f[1],Time=a,Configured=z-a,Mark=mark,Path=route+path,Key=key,Unknown=f[12]=="1"};
            Events.Add(e);
            if(f[8]!="" && mark!="trigger"){
                long period=long.Parse(f[9]),n=long.Parse(f[10]),extra=long.Parse(f[11]);
                if(period==0 && n>0)Expand(f[8],a+extra,route+"×1/"+n+" ",depth+1);
                if(period>0 && scopes.ContainsKey(f[8]))for(long i=0;i<n && !Limited && a+extra+i*period<z;i++)
                    Expand(f[8],a+extra+i*period,route+"×"+(i+1)+"/"+n+" ",depth+1);
            }
            if(f[2]!="" || (key!="" && z>a && mark!="gap" && mark!="open" && mark!="axis"))
                Events.Add(new Event{Id=f[2]==""?f[1]:f[2],Time=z,Path=e.Path,Key=key,Mark=mark,Up=true});
        }
    }
    internal long At(long tick,bool inverse){
        int low=0,high=Events.Count;
        while(low<high){
            int mid=(low+high)/2;
            if((inverse?Events[mid].Time:Events[mid].Tick)<=tick)low=mid+1;else high=mid;
        }
        if(low==0)return tick;
        var before=Events[low-1];
        double x=inverse?before.Time:before.Tick,y=inverse?before.Tick:before.Time;
        double nextX=low==Events.Count?(inverse?Duration:End):(inverse?Events[low].Time:Events[low].Tick);
        double nextY=low==Events.Count?(inverse?End:Duration):(inverse?Events[low].Tick:Events[low].Time);
        return (long)Math.Round(y+(nextY-y)*(tick-x)/Math.Max(1,nextX-x));
    }
    internal Event Move(ref long tick,int step,bool playing){
        int i=Position;
        if(step!=0)i=Math.Min(Events.Count-1,Math.Max(0,i+step));
        else{
            while(i>=0 && Events[i].Tick>tick)i--;
            if(playing && i>=0 && Events[i].Unknown){tick=Events[i].Tick;return Events[i];}
            while(i+1<Events.Count && Events[i+1].Tick<=tick){
                i++;
                if(playing && Events[i].Unknown){tick=Events[i].Tick;break;}
            }
        }
        if(i<Position){Position=-1;down.Clear();axes.Clear();}
        while(Position<i){
            var e=Events[++Position];
            if(e.Mark=="axis")axes[e.Key.Split('=')[0]]=e.Key;
            else if(e.Up || e.Mark=="up")down.Remove(e.Key);
            else if(e.Key!="" && e.Mark!="gap" && e.Mark!="wheel")down[e.Key]=e;
        }
        if(i<0)return null;
        if(step!=0)tick=Events[i].Tick;
        return Events[i];
    }
    internal void MoveToStart(){Position=-1;down.Clear();axes.Clear();}
    internal string State(long tick){
        return string.Join("  ",down.Select(k=>"↓"+k.Key+" "+Math.Max(0,tick-k.Value.Tick)+" ms").Concat(axes.Values));
    }
}

internal sealed partial class TimelineSurface
{
    internal TimelinePreview player;
    internal double rate=1;
    internal bool repeating;
    internal long loopA,loopZ;
    long position;
    Action queued;
    string focused="";
    internal void ResetPlayer(){
        playback.Stop();player=null;queued=null;repeating=false;focused="";
    }
    internal void Ready(string[] rows){
        player=new TimelinePreview(rows,host.Estimates,host.TotalTime);
        var action=queued;queued=null;
        if(action!=null)action();
    }
    void Need(Action run){
        if(host.Debugging||host.Recording)return;
        if(player!=null){run();return;}
        bool request=queued==null;queued=run;
        if(request)host.DSend("map","");
    }
    internal void Inspect(){
        Need(delegate{
            position=player.At(cursor,true);
            ShowFrame(0,false,false);
        });
    }
    internal void Play(string op){
        if(op=="stop"){
            playback.Stop();repeating=false;focused="";host.DSend("focus","");Seek(0);return;
        }
        if(op=="pause" || (op=="space" && playback.IsEnabled)){playback.Stop();return;}
        Need(delegate{
            playback.Stop();
            if(player.Events.Count==0)return;
            if(op=="prev" || op=="next"){
                if(player.Position<0 && cursor>0)Inspect();
                ShowFrame(op=="prev"?-1:1,false,true);return;
            }
            if(op=="loop"){
                if(!HasRange||!FixedRange)return;
                loopA=FromTime;loopZ=ToTime;repeating=true;
            }else if(op!="space")repeating=false;
            long start=repeating?loopA:op=="start"||cursor>=host.TotalTime?0:cursor;
            position=player.At(start,true);
            if(start==0 || op!="space")player.MoveToStart();
            if(start>0){
                long before=Math.Max(0,position-1);
                player.Move(ref before,0,false);
            }
            playTime=position;playStart=clock.ElapsedMilliseconds;
            playback.Start();ShowFrame(0,true,true);
        });
    }
    void ShowFrame(int step,bool playing,bool move){
        var ev=player.Move(ref position,step,playing);
        long time=step!=0 && ev!=null?ev.Time:player.At(position,false);
        if(move){
            Seek(time);
            if(repeating){anchor=loopA;CursorLayer();}
        }
        string id=ev==null?"":ev.Id;
        if(id!=focused){focused=id;host.DSend("focus",id);}
        bool blocked=ev!=null && ev.Unknown;
        if(blocked || player.Limited)playback.Stop();
        host.DStatus(host.D(41)+"  "+time+" ms  ×"+rate+"    "+(ev==null?"":ev.Path+" #"+ev.Id)+"   "+player.State(position)
            +(blocked?"  ⚠ "+host.D(60):"")+(player.Limited?"  ⚠ "+host.D(39):""));
    }
    void Frame(){
        if(player==null || host.Debugging || host.Recording){playback.Stop();return;}
        position=playTime+(long)((clock.ElapsedMilliseconds-playStart)*rate);
        long end=repeating?player.At(loopZ,true):player.End;
        if(position>=end){
            position=end;ShowFrame(0,true,true);
            if(!repeating || !playback.IsEnabled){playback.Stop();return;}
            player.MoveToStart();playTime=position=player.At(loopA,true);playStart=clock.ElapsedMilliseconds;
        }
        ShowFrame(0,true,true);
    }
}

internal sealed partial class TimelineHost
{
    internal bool Debugging;
    internal long TotalTime {get{return total;}}
    string[] debugWords;
    string liveText="",activeId="",estimateVersion="";
    bool breakAllowed,detail;
    internal bool CanBreak {get{return breakAllowed && !ReadOnly;}}
    internal readonly HashSet<string> Breakpoints=new HashSet<string>();
    internal readonly Dictionary<string,long> Estimates=new Dictionary<string,long>();
    readonly Dictionary<string,long[]> historyValues=new Dictionary<string,long[]>();
    internal string D(int i){return debugWords==null?"":debugWords[i];}
    internal void DStatus(string text){status.Text=text;status.ToolTip=text;}
    internal void DSend(string op,string id,long a=0,long z=0,long n=0){
        if(Recording)return;
        send(string.Join(",",new[]{"D",Revision,op,id,a.ToString(),z.ToString(),n.ToString()}));
    }
    Button debugTool;
    void SetupDebug(Panel panel){
        debugTool=Tool("▷ ▾","",delegate{
            var popup=new ContextMenu();DebugMenu(popup,null,true);
            popup.PlacementTarget=debugTool;popup.IsOpen=true;
        });
        panel.Children.Add(debugTool);
    }
    internal bool Active(TimelineItem b){return activeId!="" && (b.Id==activeId || b.Pair==activeId);}
    internal void DebugPacket(string cmd,string value){
        var lines=value.Split('\n');var h=lines[0].Split('|');
        if(cmd=="TL_D_LABELS"){
            debugWords=h.Select(Decode).ToArray();debugTool.ToolTip=D(76);return;
        }
        if(cmd=="TL_D_LOCK"){
            Debugging=value=="1";
            if(Debugging){surface.Stop();if(measurements!=null)measurements.Close();}
            FreezeEditor(Debugging,true);
            if(!Debugging){liveText=activeId="";surface.Refresh();}
            return;
        }
        if(cmd=="TL_D_RESULTS"){Results(lines,h);return;}
        if(h[0]!=Revision)return;
        if(cmd=="TL_D_MAP"){if(!Debugging && !Recording)surface.Ready(lines);return;}
        if(cmd=="TL_D_META"){
            breakAllowed=h[1]=="1";detail=h[2]=="1";
            Breakpoints.Clear();foreach(string id in h.Skip(3))Breakpoints.Add(id);
            surface.Refresh();return;
        }
        if(cmd!="TL_D_LIVE"||!Debugging)return;
        liveText=D(70)+" "+h[2]+" · "+h[3]+" ms    "+D(38)+" "+h[4]+" ms    ↓"+Decode(h[5]);
        if(h.Length>11)liveText="#"+h[1]+"  "+Decode(h[6])+"  "+Decode(h[7])+"  "+h[8]+" ms   "+liveText+
            (h[9]=="0"?"":"    "+D(36)+" ×"+h[9])+"  "+h[10]+(h[11]=="0"?"":"   "+D(71)+" ×"+h[11]);
        if(h.Length>12 && h[12]!="0")liveText+="   "+D(77)+" ×"+h[12];
        if(activeId!=h[1]){
            activeId=h[1];
            var item=items.FirstOrDefault(Active);
            if(item!=null)surface.Seek(item.Pair==activeId?item.End:item.Start);
            surface.Refresh();
        }
        DStatus(liveText);
    }
    internal void Estimate(string id,long value){
        if(value<0)Estimates.Remove(id);else Estimates[id]=Math.Min(value,int.MaxValue);
        surface.ResetPlayer();
        DStatus(D(41)+"  #"+id+"  "+(value<0?D(26):value+" ms"));
    }
    void EstimateMenu(ItemsControl parent,string id){
        var x=Sub(parent,D(83)+"  #"+id);
        long[] v;
        if(historyValues.TryGetValue(id,out v)){
            Entry(x,D(23)+" "+v[0]+" ms",()=>Estimate(id,v[0]));
            Entry(x,D(24)+" "+v[1]+" ms",()=>Estimate(id,v[1]));
        }
        Entry(x,D(25)+"…",()=>Number(D(83),100,n=>Estimate(id,n)));
        Entry(x,D(26),()=>Estimate(id,-1));
    }
    void Real(string op,string id,long a=0,long z=0,long n=0){
        surface.Stop();DSend(op,id,a,z,n);
    }
    internal void DebugMenu(ItemsControl popup,TimelineItem block,bool toolbar=false){
        if(debugWords==null||Recording)return;
        long time=surface.CursorTime;
        var targets=items.Where(b=>b.Kind!="disabled" && (b.Flags&16)==0).ToList();
        var item=block??targets.OrderBy(b=>Math.Min(Math.Abs(time-b.Start),b.Pair==""?long.MaxValue:Math.Abs(time-b.End))).FirstOrDefault();
        bool ok=item!=null && item.Kind!="disabled" && (item.Flags&16)==0;
        bool release=ok && item.Pair!="" && Math.Abs(time-item.End)<Math.Abs(time-item.Start);
        string id=ok?(release?item.Pair:item.Id):"";
        if(!Debugging){
            var player=Sub(popup,D(0));
            Entry(player,"▷  "+D(0),()=>surface.Play("start"));
            Entry(player,D(1),delegate{if(block!=null)surface.Seek(block.Start);surface.Play("cursor");});
            Entry(player,D(2),()=>surface.Play("pause"));
            Entry(player,D(3),()=>surface.Play("stop"));
            Entry(player,"◁  "+D(4),()=>surface.Play("prev"));
            Entry(player,"▷  "+D(5),()=>surface.Play("next"));
            Entry(player,D(6),()=>surface.Play("loop"),surface.HasRange&&surface.FixedRange);
            var speed=Sub(player,D(7));
            foreach(double rate in new[]{.1,.25,.5,1,2,5,10}){
                double r=rate;
                Entry(speed,r+"×",delegate{surface.Play("pause");surface.rate=r;},true,surface.rate==r);
            }
            if(ok && (item.Dynamic || item.Kind=="gap" || item.Pair=="" && item.Key!=""))EstimateMenu(player,item.Id);
        }
        if(ok && block==null && !Debugging){
            long landing=release?item.End:item.Start;
            Entry(popup,D(48)+"  #"+id+"  → "+landing+" ms",delegate{surface.Seek(landing);surface.Inspect();});
        }
        var real=Sub(popup,D(8)+(ok?"    #"+id+"  "+(release?item.End:item.Start)+" ms":""));
        if(Debugging){
            Entry(real,D(46),()=>DSend("kill",""));
            Entry(real,D(42),()=>DSend("continue",""));Entry(real,D(43),()=>DSend("into",""));
            Entry(real,D(44),()=>DSend("over",""));Entry(real,D(45),()=>DSend("out",""));
        }
        if(ok && !ReadOnly){
            if(breakAllowed){
                Entry(real,D(15)+(item.Pair==""?"":" · "+D(16)),()=>DSend("bp",item.Id),true,Breakpoints.Contains(item.Id));
                if(item.Pair!="")Entry(real,D(15)+" · "+D(17),()=>DSend("bp",item.Pair),true,Breakpoints.Contains(item.Pair));
            }
            Entry(real,D(9),()=>Real("run",id,time));
            if(item.Pair!=""){
                string endpoint=release?item.Id:item.Pair;
                Entry(real,D(9)+" · "+D(release?16:17)+"  "+(release?item.Start:item.End)+" ms",()=>Real("run",endpoint,time));
            }
            Entry(real,D(50),()=>Real("next",id,time),Debugging);
            Entry(real,D(51)+"…",()=>Real("nth",id,time));
            Entry(real,D(10),()=>Real("from",id,time),!Debugging);
        }
        if(!Debugging && !ReadOnly && surface.HasRange){
            var range=Sub(real,D(11));
            long l=surface.FromTime,r=surface.ToTime;
            foreach(int times in new[]{1,3,5,-1,0}){
                int n=times;
                Entry(range,n<0?D(25):n==0?D(14):"×"+n,()=>Real("range","",l,r,n));
            }
        }
        Entry(popup,D(18),()=>DSend("detail",""),!Debugging,detail);
        Entry(popup,D(20),()=>DSend("measure",""));
        Entry(popup,D(21),()=>DSend("compare",""));
        Entry(popup,D(22)+" · "+D(20),()=>DSend("clear",""),!Debugging);
    }

    Window measurements;
    TextBlock reportTitle;
    internal void InvalidateReport(){
        if(measurements!=null && reportTitle!=null && !reportTitle.Text.Contains(D(40)))
            reportTitle.Text+="    ⚠ "+D(40);
    }
    void Results(string[] lines,string[] h){
        if(measurements!=null)measurements.Close();
        historyValues.Clear();
        if(h[0]=="clear"){Estimates.Clear();surface.ResetPlayer();DStatus(D(49));return;}
        if(h.Length<7 || lines.Length<2){DStatus(D(49));return;}
        bool old=Revision!=h[2],compare=h[0]=="compare";
        var owner=Window.GetWindow(this);
        var win=new Window{Title=D(compare?21:20),Owner=owner,Resources=owner.Resources,Width=Math.Min(1150,SystemParameters.WorkArea.Width*.95),
            Height=Math.Min(570,SystemParameters.WorkArea.Height*.9),WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=owner.Background,Foreground=owner.Foreground};
        measurements=win;win.Closed+=delegate{measurements=null;};
        var panel=new DockPanel{Margin=new Thickness(12)};win.Content=panel;
        var top=new TextBlock{Text="v"+h[2]+"     ms   ·   "+(old?" · "+D(40):"")+"    "+D(63)+" "+h[6]+" ms    "+D(38)+" "+h[4]+" ms"+
            (h[3]!="0"||h[5]=="1"?"    ⚠ "+D(39)+"  "+h[3]:""),Margin=new Thickness(4,4,4,10)};
        reportTitle=top;DockPanel.SetDock(top,Dock.Top);panel.Children.Add(top);
        var bottom=new WrapPanel();DockPanel.SetDock(bottom,Dock.Bottom);panel.Children.Add(bottom);
        var grid=new ListView();var view=new GridView();grid.View=view;panel.Children.Add(grid);
        var indices=new List<int>{-1,65,54,48};
        if(compare)indices.AddRange(new[]{27,28,29});
        indices.Add(30);if(compare)indices.Add(31);
        indices.AddRange(new[]{37,36,61,62,64,32,33,24,34,35,69,71,77});
        for(int i=0;i<indices.Count;i++){
            var title=indices[i]<0?"#":D(indices[i]);
            view.Columns.Add(new GridViewColumn{Header=new TextBlock{Text=title,Margin=new Thickness(6,5,6,5)},DisplayMemberBinding=new System.Windows.Data.Binding("["+i+"]")});
        }
        var ids=new List<string>();
        foreach(var line in lines.Skip(1)){
            var f=line.Split('|');
            long configured;
            var row=new List<string>{f[1],f[21],Decode(f[2]),"#"+f[0]+"  "+Decode(f[3])};
            if(compare)row.AddRange(new[]{f[4],f[5],f[6]});
            row.Add(f[7]);
            if(compare)row.Add(long.TryParse(f[5],out configured)||long.TryParse(f[4],out configured)?(long.Parse(f[7])-configured).ToString():"—");
            row.AddRange(new[]{f[15],f[14],f[16],f[17],f[9],f[10],(int.Parse(f[9])-int.Parse(f[10])).ToString(),f[13],f[11],f[12],f[18],f[19],f[22]});
            grid.Items.Add(row.Select(x=>x==""?"—":x).ToArray());ids.Add(f[0]);
            if(!old)historyValues[f[0]]=new[]{long.Parse(f[20]),long.Parse(f[13])};
        }
        grid.SelectedIndex=0;
        foreach(int action in new[]{19,23,24,25,26}){
            int op=action;
            var b=new Button{Content=D(op),Padding=new Thickness(10,5,10,5),Margin=new Thickness(3),IsEnabled=op==19||!old};
            b.Click+=delegate{
                if(op==19){win.Close();return;}
                if(grid.SelectedIndex<0 || Revision!=h[2])return;
                string id=ids[grid.SelectedIndex];win.Close();
                if(op==25)Number(D(83),100,n=>Estimate(id,n));
                else if(op==26)Estimate(id,-1);
                else Estimate(id,historyValues[id][op-23]);
            };
            bottom.Children.Add(b);
        }
        win.Show();
    }
}
