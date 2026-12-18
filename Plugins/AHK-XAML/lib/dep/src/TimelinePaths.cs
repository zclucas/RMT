using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Input;

internal sealed class TimelinePath {
    internal TimelineItem Owner;
    internal string Path,Caption;
    internal bool ReadOnly;
    internal int Unknown;
    internal long Duration;
    internal List<Tuple<long,long,string>> Blocks=new List<Tuple<long,long,string>>();
    // Separate overlapping holds without allocating one model per iteration.
    internal IEnumerable<TimelinePath> Tracks(){
        var rows=new List<TimelinePath>();
        foreach(var block in Blocks){
            var lane=rows.FirstOrDefault(r=>r.Blocks.Last().Item2<=block.Item1);
            if(lane==null){
                lane=(TimelinePath)MemberwiseClone();
                lane.Blocks=new List<Tuple<long,long,string>>();
                rows.Add(lane);
            }
            lane.Blocks.Add(block);
        }
        if(rows.Count==0)rows.Add(this);
        return rows;
    }
}
internal sealed partial class TimelineHost {
    string scope="r",caption;
    internal readonly List<Tuple<string,long,string>> Ancestors=new List<Tuple<string,long,string>>();
    internal bool ReadOnly;
    long minimum,maximum,parallel,rounds,hookTime;
    bool hooks;
    int basis;
    string[] pathWords;
    Button home,mode;
    readonly HashSet<string> filtered=new HashSet<string>();
    internal readonly HashSet<string> OpenPaths=new HashSet<string>();
    sealed class RowState {
        internal List<TimelineRow> Keys,Auto;
        internal bool Keyed;
    }
    readonly Dictionary<string,RowState> states=new Dictionary<string,RowState>();
    internal string P(int n){return pathWords[n];}
    internal string ParentPath {get{int i=scope.LastIndexOf('.');return i<0?"":scope.Substring(0,i);}}
    void ReadScope(string[] h){
        var route=h[122].Split(';');
        Ancestors.Clear();
        foreach(string raw in route.Skip(1)){
            var a=raw.Split(',');
            Ancestors.Add(Tuple.Create(a[0],long.Parse(a[1]),Decode(a[2])));
        }
        if(scope!=route[0]){
            states[scope]=new RowState{Keys=keyRows,Auto=autoRows,Keyed=ByKey};
            scope=route[0];
            RowState state;
            if(!states.TryGetValue(scope,out state))state=new RowState{Keys=new List<TimelineRow>(),Auto=new List<TimelineRow>()};
            keyRows=state.Keys;autoRows=state.Auto;ByKey=state.Keyed;
            Template="";UpdateTools();Scroll(0,0);
        }
        caption=Decode(h[123]);minimum=long.Parse(h[124]);maximum=long.Parse(h[125]);parallel=long.Parse(h[126]);
        basis=int.Parse(h[127]);ReadOnly=h[128]=="1";rounds=long.Parse(h[129]);hooks=h[130]=="1";hookTime=long.Parse(h[131]);
        pathWords=h.Skip(132).Select(Decode).ToArray();
        home.Content=(ParentPath==""?"":"↰ ")+caption.Split('›').Last().Trim()+" ▾";
        home.ToolTip=caption;mode.Content="≈ "+P(basis)+" ▾";mode.ToolTip=Word(19)+"  "+floats;
    }
    void ReadPaths(TimelineItem b,string[] f){
        b.Low=long.Parse(f[16]);b.High=long.Parse(f[17]);
        if(f[18]=="")return;
        b.Pauses=new List<Tuple<long,long>>();b.Paths=new List<TimelinePath>();
        var info=f[18].Split(';');
        b.Choice=int.Parse(info[0]);b.Cycles=long.Parse(info[1]);b.Extra=long.Parse(info[2]);
        b.Retry=long.Parse(info[3]);b.Timeout=long.Parse(info[4]);
        foreach(string raw in info[5].Split(new[]{','},StringSplitOptions.RemoveEmptyEntries)){
            var span=raw.Split(':');
            b.Pauses.Add(Tuple.Create(long.Parse(span[0]),long.Parse(span[1])));
        }
        if(info[6]!="")b.Lengths=info[6].Split(new[]{','},StringSplitOptions.RemoveEmptyEntries).Select(long.Parse).ToArray();
        foreach(var raw in info.Skip(7)){
            var fields=raw.Split(',');
            var path=new TimelinePath{Owner=b,Path=fields[0],Caption=Decode(fields[1]),Duration=long.Parse(fields[2]),ReadOnly=fields[3]=="1",Unknown=int.Parse(fields[4])};
            foreach(var text in fields.Skip(5)){
                var a=text.Split(':');
                path.Blocks.Add(Tuple.Create(long.Parse(a[0]),long.Parse(a[1]),Decode(a[2])));
            }
            b.Paths.Add(path);
        }
    }
    void ScopeTools(Panel panel){
        home=Tool("","",Navigation);home.MaxWidth=150;panel.Children.Add(home);
        mode=Tool("","",delegate{
            var popup=new ContextMenu();
            for(int i=0;i<3;i++){
                int index=i;
                Entry(popup,P(i),delegate{Request("basis","",index,0,0,"");},true,i==basis);
            }
            popup.IsOpen=true;
        });
        panel.Children.Add(mode);
    }
    internal void Navigate(string path,long round=1){if(path!="")Request("navigate","",round,0,0,path);}
    void Navigation(){
        var popup=new ContextMenu();
        string path="r";
        var parts=scope.Split('.');
        int i=0;
        foreach(string title in caption.Split('›')){
            if(i>=parts.Length)break;
            if(i>0)path+="."+parts[i];
            string dest=path;
            Entry(popup,title.Trim(),delegate{Navigate(dest);},path!=scope,path==scope);
            i++;
        }
        Entry(popup,P(10),delegate{Request("refresh","",0,0,0,"");});
        if(scope=="r"){
            Entry(popup,Word(20),delegate{ToggleAll("trigger");});
            Entry(popup,Word(21),delegate{Request("hooks","",0,0,0,"");},true,hooks);
            Entry(popup,Word(23),delegate{Number(Word(23),rounds,n=>Request("rounds","",Math.Max(1,n),0,0,""));});
            Entry(popup,P(24),delegate{Request("rounds","",0,0,0,"");});
        }
        Entry(popup,Word(22),delegate{ToggleAll("");});
        popup.IsOpen=true;
    }
    string Summary(){
        string s=minimum!=maximum?"   ["+minimum+"–"+maximum+" ms]":"";
        if(parallel>0)s+="   "+Word(20)+" "+Math.Max(total,parallel)+" ms";
        if(rounds!=1 || hooks)s+="   ×"+rounds+" → "+((decimal)total*rounds+hookTime)+" ms";
        return s;
    }
    void ToggleAll(string filter){
        var all=items.Where(b=>b.Paths.Count>0&&(filter==""||b.Mark==filter)).Select(b=>b.Paths[0].Path).ToList();
        if(all.All(OpenPaths.Contains))OpenPaths.ExceptWith(all);else OpenPaths.UnionWith(all);
        Rebuild(false);
    }
    internal void Expand(TimelineItem b,bool toggle=true){
        if(b.Paths.Count==0)return;
        var key=b.Paths[0].Path;
        if(!OpenPaths.Add(key)&&toggle)OpenPaths.Remove(key);
        Rebuild(false);
    }
    void InsertPaths(TimelineRow row){
        foreach(var b in row.Blocks){
            if(b.Paths.Count==0 || !OpenPaths.Contains(b.Paths[0].Path))continue;
            var visible=filtered.Contains(b.Paths[0].Path)?b.Paths.Skip(b.Choice-1).Take(1):b.Paths;
            foreach(var path in visible.SelectMany(p=>p.Tracks())){
                var sub=new TimelineRow{Path=path,Locked=true,Kind="path",Key=path.Caption};
                VisibleRows.Add(sub);Lanes.Add(sub.Blocks);
            }
        }
    }
    internal void PathMenu(ContextMenu popup,TimelineItem b){
        Action<string,long> param=(op,n)=>Request(op,b.Id,0,n,0,"");
        Action<string,long> view=(key,n)=>Request("view",b.Id,n,0,0,key);
        if(!ReadOnly && b.Kind!="disabled")
            Entry(popup,P(4)+" · "+P(22),delegate{view("fail",0);},true,b.Mark=="error");
        if(b.Mark=="random"){
            Entry(popup,P(0),delegate{Number(P(0),b.Low,n=>param("lower",n));},!ReadOnly);
            Entry(popup,P(2),delegate{Number(P(2),b.High,n=>param("upper",n));},!ReadOnly);
        }
        if(b.Mark=="variable" || b.Mark=="search" || b.Mark=="loop" || b.Mark=="call"){
            if(b.Mark=="variable"||b.Mark=="search")
                Entry(popup,P(4)+" (ms)",delegate{Number(P(4),b.Extra,n=>view("v",n));});
            if(b.Mark!="variable")
                Entry(popup,P(4)+" · "+P(8),delegate{Number(P(8),1,n=>view("n",n));});
            if(b.Mark=="loop")
                Entry(popup,Word(22)+" · 1 2 1",delegate{Prompt(Word(22),"1 2 1",s=>view("seq:"+s,0));});
            Entry(popup,P(5),delegate{view("clear",0);});
        }
        if(b.Mark=="random"||b.Mark=="variable")
            Entry(popup,P(3),delegate{Number(P(3),b.End-b.Start,n=>param("fixed",n));},!ReadOnly);
        if((b.Mark=="call" || b.Mark=="trigger" || b.Mark=="missing") && !ReadOnly){
            Entry(popup,Word(7)+" · "+P(10),delegate{Request("refresh","",0,0,0,"");});
            Entry(popup,"↗ "+b.Label,delegate{Request("target",b.Id,0,0,0,"");});
        }
        if(b.Paths.Count==0)return;
        Entry(popup,P(9),delegate{Expand(b);},true,OpenPaths.Contains(b.Paths[0].Path));
        if(b.Paths.Count>1)Entry(popup,T(19),delegate{filtered.Remove(b.Paths[0].Path);Expand(b,false);});
        int i=0;
        foreach(var path in b.Paths){
            int index=++i;
            var dest=path;
            Entry(popup,"↳ "+path.Caption+"   "+path.Duration+" ms"+(path.Unknown>0?" + ?":""),delegate{Navigate(dest.Path);});
            if(b.Paths.Count>1)Entry(popup,Word(22)+" · "+path.Caption,delegate{filtered.Add(b.Paths[0].Path);OpenPaths.Add(b.Paths[0].Path);view("p",index);},true,index==b.Choice);
        }
        if(ReadOnly || Locked(b))return;
        if(b.Retry>=0)Entry(popup,P(6),delegate{Number(P(6),b.Retry,n=>param("retry",n));});
        if(b.Timeout>=0)Entry(popup,P(7),delegate{Number(P(7),b.Timeout,n=>param("timeout",n));});
        if(b.Mark=="call")Entry(popup,P(18),delegate{Number(P(18),b.Cycles,n=>param("times",n));});
        if(b.Mark=="call"||b.Mark=="loop")Entry(popup,P(14),delegate{Request("local",b.Id,0,0,0,"");});
        if(b.Mark=="loop")Entry(popup,P(14)+" · "+P(23),delegate{Number(P(23),1,n=>Request("isolate",b.Id,n,0,0,""));});
        if(b.Paths.Count>1)Entry(popup,P(13),delegate{Request("align",b.Id,0,0,0,"");});
        Entry(popup,P(19),delegate{Number(P(19),100,n=>Request("before",b.Id,n,0,0,""));});
        Entry(popup,P(20),delegate{Number(P(20),100,n=>Request("after",b.Id,n,0,0,""));});
    }
}
internal sealed partial class TimelineSurface {
    void DrawPath(DrawingContext dc,TimelinePath path,double y){
        var owner=path.Owner;
        bool alternative=owner.Paths.Count>1 && owner.Paths[owner.Choice-1].Path!=path.Path;
        var brush=owner.Mark=="trigger"?Brushes.MediumPurple:alternative?Brushes.SlateGray:accent;
        Text(dc,(path.ReadOnly?"↗ ":"↳ ")+path.Caption,5,y+Row/2,Label-8,ink);
        dc.PushClip(new RectangleGeometry(new Rect(Label,y,ActualWidth-Label,Row)));
        double originX=owner.X+Offset+owner.Extra*host.Zoom+(owner.Boundary?88:0);
        if(owner.Lengths!=null){
            double pos=originX;
            int round=0;
            foreach(long length in owner.Lengths){
                double width=length*host.Zoom;
                dc.PushOpacity(round==0?1:.60);
                dc.DrawRectangle(brush,null,new Rect(pos,y+3,Math.Max(1,width-1),Row-6));
                dc.Pop();
                Text(dc,"×"+(++round)+"  "+length+" ms",pos+4,y+Row/2,width-6,Brushes.White);
                pos+=width;
            }
            dc.Pop();return;
        }
        double step=path.Duration*host.Zoom;
        long stride=step<3&&step>0?(long)Math.Ceiling(3/step):1;
        long first=step>0?Math.Max(0,(long)((Label-originX)/step)):0;
        long count=step<=0?Math.Min(owner.Cycles,1):owner.Cycles;
        for(long k=first;k<count;k+=stride){
            double x=originX+k*step;
            if(x>ActualWidth)break;
            dc.PushOpacity(k==0?.18:.08);
            dc.DrawRectangle(brush,null,new Rect(x,y+1,Math.Max(3,step-1),Row-2));dc.Pop();
            dc.PushOpacity(k==0?1:.55);
            foreach(var item in path.Blocks){
                double left=x+item.Item1*host.Zoom,w=Math.Max(3,(item.Item2-item.Item1)*host.Zoom);
                if(left+w<Label||left>ActualWidth)continue;
                dc.DrawRoundedRectangle(brush,null,new Rect(left,y+4,w,Row-8),2,2);
                Text(dc,item.Item3,left+3,y+Row/2,w-5,Brushes.White);
            }
            if(step>48 && owner.Cycles>1){
                dc.DrawRectangle(Brushes.SlateGray,null,new Rect(x+step-32,y+5,30,Row-10));
                Text(dc,"×"+(k+1),x+step-28,y+Row/2,26,Brushes.White);
            }
            dc.Pop();
        }
        foreach(var pause in owner.Pauses){
            var rect=new Rect(originX+pause.Item1*host.Zoom,y+2,Math.Max(1,(pause.Item2-pause.Item1)*host.Zoom),Row-4);
            dc.DrawRectangle(Brushes.DimGray,null,rect);
            Text(dc,"Ⅱ",rect.Left+2,y+Row/2,rect.Width-2,Brushes.White);
        }
        dc.Pop();
    }
    void DrawRange(DrawingContext dc,TimelineItem b,Rect rect){
        double lo=b.X+Offset+b.Low*host.Zoom,hi=b.X+Offset+b.High*host.Zoom;
        var pen=new Pen(Brushes.White,1);
        dc.PushClip(new RectangleGeometry(rect));
        dc.PushOpacity(.42);
        for(double x=Math.Max(lo,Label-rect.Height);x<Math.Min(ActualWidth,hi);x+=6)
            dc.DrawLine(pen,new Point(x,rect.Bottom),new Point(x+rect.Height,rect.Top));
        dc.Pop();
        dc.DrawLine(pen,new Point(lo,rect.Top),new Point(lo,rect.Bottom));
        dc.DrawLine(new Pen(accent,2),new Point(b.Right+Offset,rect.Top),new Point(b.Right+Offset,rect.Bottom));
        dc.Pop();
    }
    bool PathDown(Point p,MouseButton button,int clicks){
        var row=RowAt(p);
        if(row!=null && row.Path!=null && button!=MouseButton.Middle){
            if(button==MouseButton.Left){
                var path=row.Path;
                long round=path.Duration==0?1:Math.Max(1,Math.Min(path.Owner.Cycles,1+(long)((p.X-Offset-path.Owner.X)/(host.Zoom*path.Duration))));
                host.Navigate(path.Path,round);
            }
            return true;
        }
        if(button!=MouseButton.Left || p.X<Label)return false;
        var b=AtPoint(p).FirstOrDefault();
        if(b==null)return false;
        if(b.Paths.Count>0 && clicks==2){host.Navigate(b.Paths[b.Choice-1].Path);return true;}
        if(b.Paths.Count>0 && p.X-Offset-b.X<19){host.Expand(b);return true;}
        if(host.ReadOnly){host.Actions(b);return true;}
        if(b.Paths.Count>0 && (b.Retry>=0 || b.Timeout>=0 || b.Mark=="call") && p.X-Offset>=Math.Max(b.Right,b.X+58)-9){
            BeginBlock(b,p,clicks);return true;
        }
        return false;
    }
    bool RangeMove(Gesture g,double dx){
        var b=g.Block;
        long delta=(long)Math.Round(dx/host.Zoom);
        if(g.Op=="move")return false;
        if(b.Mark=="random"){
            if(g.Op=="origin")g.A=Math.Max(0,Math.Min(b.Start+b.Low,b.Start+delta));
            else if(g.Op=="lower")g.Z=Math.Max(0,Math.Min(b.High,b.Low+delta));
            else g.Z=Math.Max(b.Low,b.High+delta);
        }else if(g.Op=="downEdge")g.A=Math.Max(0,g.Start+delta);
        else if(g.Op=="upEdge")g.Z=Math.Max(0,g.End+delta);
        else if(g.Op=="retry")g.Z=Math.Max(0,b.Retry+delta);
        else if(g.Op=="display")g.Z=Math.Max(1,b.Display+delta);
        else if(g.Op=="timeout")g.Z=Math.Max(0,b.Timeout+delta);
        else if(g.Op=="times")g.Z=Math.Max(0,b.Cycles+(long)Math.Round(dx/Math.Max(8,b.Paths[0].Duration*host.Zoom)));
        else return false;
        if(g.Op!="origin" && g.Op!="downEdge")g.A=b.Start;
        host.Edit(b,g.Op,g.A,g.Z,true);CursorLayer();return true;
    }
}

// The tree and timeline share one window. Resolve both ends against the current projection.
internal sealed partial class TimelineHost {
    internal Func<Point,string> TreeAt;
    internal TimelineSurface Canvas {get{return surface;}}
    internal void Transfer(string ids,long ms,int segment,string spec,bool preview){
        if(preview && watch.ElapsedMilliseconds-lastPreview<75)return;
        lastPreview=watch.ElapsedMilliseconds;
        Request("drop",ids,ms,segment,preview?++ticket:0,spec);
    }
    internal void FromTree(string id,Point p,bool commit){
        if(ReadOnly || Waiting)return;
        var row=surface.PathAt(p);
        if(p.X<Labels || row!=null && row.ReadOnly){Message(EditWord(3),2);return;}
        int segment;
        long time=surface.DropTime(p,row,out segment);
        string input="tree~"+(((Keyboard.Modifiers&ModifierKeys.Control)!=0)?"1":"0")+"~"+(row==null?"":row.Path);
        TimelineItem source;
        surface.MarkDrop(commit?null:row,time,byId.TryGetValue(id,out source)?source.End-source.Start:0);
        Transfer(id,time,segment,input,!commit);
    }
}

internal sealed partial class TimelineSurface {
    internal TimelinePath PathAt(Point point){
        var r=RowAt(point);
        return r==null?null:r.Path;
    }
    internal long DropTime(Point point,TimelinePath path,out int seg){
        long ms=host.Time(point.X-Offset,out seg);
        if(path==null)return ms;
        seg=0;
        var b=path.Owner;
        long local=Math.Max(0,(long)Math.Round((point.X-Offset-b.X-(b.Boundary?88:0))/host.Zoom)-b.Extra);
        if(b.Lengths!=null){
            foreach(long length in b.Lengths){
                if(local<length)return local;
                local-=length;
            }
        }
        return path.Duration>0 && b.Cycles>1 && local<path.Duration*b.Cycles?local%path.Duration:local;
    }
    TimelinePath proposed;
    long dropMs,dropDuration;
    internal void MarkDrop(TimelinePath path,long ms,long duration){
        if(path==null && proposed==null)return;
        proposed=path;dropMs=ms;dropDuration=duration;
        CursorLayer();
    }
    void DrawDrop(DrawingContext dc){
        if(proposed==null)return;
        var b=proposed.Owner;
        int index=host.VisibleRows.FindIndex(r=>r.Path==proposed);
        if(index<0)return;
        double start=b.X+Offset+(b.Boundary?88:0)+(b.Extra+dropMs)*host.Zoom;
        double step=proposed.Duration*host.Zoom,width=Math.Max(3,dropDuration*host.Zoom);
        long first=step>0?Math.Max(0,(long)((Label-width-start)/step)):0;
        long stride=step>0?Math.Max(1,(long)Math.Ceiling(4/step)):1;
        var color=drag!=null && drag.Level==2?Brushes.Firebrick:Brushes.DarkOrange;
        for(long k=first;k<(step>0?b.Cycles:1);k+=stride){
            double x=start+k*step;
            if(x>ActualWidth)break;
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
        else if(clock.ElapsedMilliseconds-hoverSince>=500 && !host.OpenPaths.Contains(b.Paths[0].Path))host.Expand(b,false);
    }
    bool TransferMove(Gesture g,Point p){
        g.Drop=null;
        proposed=null;
        if(g.Op!="move")return false;
        var path=PathAt(p);
        string flag=g.Copy?"1":"0";
        if(parentOpen && p.Y>=0 && p.Y<host.Ancestors.Count*Row){
            var parent=host.Ancestors[(int)(p.Y/Row)];
            g.Drop="path~"+flag+"~"+parent.Item1;
            g.At=(long)Math.Round(parent.Item2*Math.Max(0,Math.Min(1,(p.X-Label)/Math.Max(1,ActualWidth-Label))));
            g.Seg=0;
        }else if(p.Y<0){
            if(host.ParentPath!="" && p.X<180 && p.Y>=-30){
                g.Drop="path~"+flag+"~"+host.ParentPath;
                g.At=0;g.Seg=0;
            }else{
                string hit=host.TreeAt==null?"":host.TreeAt(p);
                if(string.IsNullOrEmpty(hit)){g.Invalid=true;return true;}
                g.Drop="node~"+flag+"~"+hit;g.At=0;g.Seg=0;
            }
        }else if(path!=null){
            if(path.ReadOnly||p.X<Label){g.Invalid=true;host.Message(host.EditWord(3),2);return true;}
            g.Drop="path~"+flag+"~"+path.Path;
            g.At=DropTime(p,path,out g.Seg);
            MarkDrop(path,g.At,g.End-g.Start);
        }else return false;
        g.Invalid=false;g.Target=null;
        g.Ids=string.Join("+",host.Group(g.Block).Select(x=>x.Id));
        host.Transfer(g.Ids,g.At,g.Seg,g.Drop,true);
        return true;
    }
}
