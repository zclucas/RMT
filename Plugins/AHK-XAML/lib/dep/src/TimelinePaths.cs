using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Input;

internal sealed class TimelinePath {
    internal TimelineItem Owner;
    internal string Path,Caption;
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
    string scope="r",caption;
    internal readonly List<Tuple<string,long,string>> Ancestors=new List<Tuple<string,long,string>>();
    internal bool ReadOnly;
    long minimum,maximum;
    internal bool Life;
    bool showCalls;
    Button calls;
    bool IsLifecycleMain(TimelineItem b){return Life && b.Mark=="main";}
    bool IsCall(TimelineItem b){return b.Mark=="call" || b.Mark=="trigger";}
    internal bool CanExpand(TimelineItem b){return b.Paths.Count>0 && (!IsCall(b)||showCalls);}
    string[] pathWords;
    Button home;
    readonly TextBlock scopeTitle=new TextBlock{TextTrimming=TextTrimming.CharacterEllipsis};
    readonly HashSet<string> filtered=new HashSet<string>();
    internal readonly HashSet<string> OpenPaths=new HashSet<string>();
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
            if(!states.TryGetValue(Life?"life":scope,out autoRows))autoRows=new List<TimelineRow>();
            Scroll(0,0);
        }
        caption=Decode(h[123]);minimum=long.Parse(h[124]);maximum=long.Parse(h[125]);
        ReadOnly=h[128]=="1";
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
        var popup=new ContextMenu{PlacementTarget=home,Placement=PlacementMode.Bottom,VerticalOffset=2,
            MinWidth=Math.Max(104,home.ActualWidth),Padding=new Thickness(0),FontSize=home.FontSize,
            Background=TryFindResource("BgColor") as Brush??Brushes.White,
            Foreground=TryFindResource("TextMain") as Brush??Brushes.Black,
            BorderBrush=TryFindResource("ControlBorder") as Brush??Brushes.LightGray};
        var frame=TryFindResource("RmtTimelineMenu") as ControlTemplate;
        var itemTemplate=TryFindResource("RmtTimelineMenuItem") as ControlTemplate;
        if(frame!=null)popup.Template=frame;
        popup.Resources["MainButtonHoverBg"]=TryFindResource("MainButtonHoverBg") as Brush??Brushes.AliceBlue;
        Action<string,Action,bool> add=(text,run,selected)=>{
            if(popup.Items.Count>0){
                var line=new FrameworkElementFactory(typeof(Border));
                line.SetValue(Border.BackgroundProperty,popup.BorderBrush);
                popup.Items.Add(new Separator{Height=1,Margin=new Thickness(2,1,2,1),
                    Template=new ControlTemplate(typeof(Separator)){VisualTree=line}});
            }
            Entry(popup,text,run,true,selected);
            var item=(MenuItem)popup.Items[popup.Items.Count-1];
            if(itemTemplate!=null)item.Template=itemTemplate;
            item.Foreground=popup.Foreground;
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
    string Summary(){
        string s=minimum!=maximum?"   ["+minimum+"–"+maximum+" ms]":"";
        return s;
    }
    void SetExpansion(bool open){
        filtered.Clear();OpenPaths.Clear();
        if(open)foreach(var b in items)if(CanExpand(b))OpenPaths.Add(b.Paths[0].Path);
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
        Button adaptiveTool=null;
        adaptiveTool=FoldTool("\uE9A6",Word(6)+"  ·  > 1000 ms → 100 ms",delegate{
            int segment;
            long time=Time(Left,out segment);
            adaptive=!adaptive;
            SetFoldState(adaptiveTool,adaptive);
            LayoutTracks();
            Scroll(At(time,segment),TopOffset);
        });
        SetFoldState(adaptiveTool,adaptive);
        strip.Children.Add(adaptiveTool);
        calls=FoldTool("\uEF90",Word(20),delegate{
            showCalls=!showCalls;
            SetFoldState(calls,showCalls);
            foreach(var b in items)if(IsCall(b)&&b.Paths.Count>0){
                if(showCalls)OpenPaths.Add(b.Paths[0].Path);
                else OpenPaths.Remove(b.Paths[0].Path);
            }
            Rebuild(false);
        });
        strip.Children.Add(calls);
    }
    internal void Expand(TimelineItem b,bool toggle=true){
        if(!CanExpand(b))return;
        var key=b.Paths[0].Path;
        if(!OpenPaths.Add(key)&&toggle)OpenPaths.Remove(key);
        Rebuild(false);
    }
    void InsertPaths(TimelineRow row){
        foreach(var b in row.Blocks){
            if(!CanExpand(b) || !OpenPaths.Contains(b.Paths[0].Path))continue;
            var visible=filtered.Contains(b.Paths[0].Path)?b.Paths.Skip(b.Choice-1).Take(1):b.Paths;
            foreach(var path in visible.SelectMany(p=>p.Tracks())){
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
        var brush=owner.Mark=="trigger"?Brushes.MediumPurple:alternative?Brushes.SlateGray:accent;
        Text(dc,(path.ReadOnly?"↗ ":"↳ ")+path.Caption,5,y+Row/2,Label-8,ink);
        dc.PushClip(new RectangleGeometry(new Rect(Label,y,ActualWidth-Label,Row)));
        long originMs=owner.Start+owner.Extra;
        double originX=host.At(originMs,owner.Segment)+Offset;
        if(owner.Lengths!=null){
            double pos=originX;
            int round=0;
            foreach(long length in owner.Lengths){
                originMs+=length;
                double width=host.Project(originMs,false)+Offset-pos;
                dc.PushOpacity(round==0?1:.60);
                dc.DrawRectangle(brush,null,new Rect(pos,y+3,Math.Max(1,width-1),Row-6));
                dc.Pop();
                Text(dc,"×"+(++round)+"  "+length+" ms",pos+4,y+Row/2,width-6,Brushes.White);
                pos+=width;
            }
            dc.Pop();return;
        }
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
                double w=Math.Max(3,Offset+host.Project(at+item.Item2,false)-left);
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
        double lo=host.At(b.Start+b.Low,b.Segment)+Offset,hi=host.At(b.Start+b.High,b.Segment)+Offset;
        var random=Rect.Intersect(rect,new Rect(lo,rect.Top,Math.Max(0,hi-lo),rect.Height));
        if(random.IsEmpty || random.Width<=0)return;
        dc.PushClip(new RectangleGeometry(random));
        dc.PushOpacity(.28);
        dc.DrawRectangle(accent,null,random);
        dc.Pop();
        dc.PushOpacity(.42);
        var pen=new Pen(Brushes.White,1);
        // Start before the boundary so the top-left corner is hatched as well.
        double first=lo+Math.Floor((random.Left-rect.Height-lo)/6)*6;
        for(double x=first;x<random.Right;x+=6)
            dc.DrawLine(pen,new Point(x,rect.Bottom),new Point(x+rect.Height,rect.Top));
        dc.Pop();
        dc.Pop();
    }
    bool PathDown(Point p,MouseButton button,int clicks){
        var row=RowAt(p);
        if(row!=null && row.Path!=null && button!=MouseButton.Middle){
            if(button==MouseButton.Left){
                var path=row.Path;
                long round=path.Duration==0?1:Math.Max(1,Math.Min(path.Owner.Cycles,1+(long)((host.Inverse(p.X-Offset)-path.Owner.Start-path.Owner.Extra)/path.Duration)));
                if(!host.Life)host.Navigate(path.Path,round);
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
                if(!host.Life && !arrow)host.Navigate(b.Paths[b.Choice-1].Path);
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
        long delta=(long)Math.Round(host.Inverse(g.Down+dx-Offset))-g.Origin;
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
        else if(g.Op=="times")g.Z=Math.Max(0,b.Cycles+(long)Math.Round(delta/(double)Math.Max(1,b.Paths[0].Duration)));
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
        long local=Math.Max(0,ms-b.Start-b.Extra);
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
        long start=b.Start+b.Extra+dropMs,period=proposed.Duration;
        long first=period>0?Math.Max(0,((long)host.Inverse(host.Left)-dropDuration-start)/period):0;
        var color=drag!=null && drag.Level==2?Brushes.Firebrick:Brushes.DarkOrange;
        for(long k=first;k<(period>0?b.Cycles:1);k++){
            long t=start+k*period;
            double x=host.At(t,b.Segment)+Offset;
            if(x>ActualWidth)break;
            double width=Math.Max(3,host.Project(t+dropDuration,false)+Offset-x);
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
