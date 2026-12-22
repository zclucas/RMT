using System;
using System.Linq;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Input;
using System.Globalization;
using System.Diagnostics;

internal sealed partial class TimelineHost
{
    bool snapEnabled;
    readonly HashSet<string> groupSelection = new HashSet<string>();
    readonly System.Windows.Threading.DispatcherTimer retry=new System.Windows.Threading.DispatcherTimer {Interval=TimeSpan.FromMilliseconds(60)};
    Action deferred;
    readonly Stopwatch watch = Stopwatch.StartNew();
    string[] editWords;
    Action<string> accept;
    internal bool Waiting;
    long ticket, pending, lastPreview;
    TimelineItem conflict;
    long conflictStart, conflictEnd;

    internal string EditWord(int i){ return editWords[i]; }
    internal bool Snapping {get{return snapEnabled && (Keyboard.Modifiers&ModifierKeys.Shift)==0;}}
    internal bool Chosen(TimelineItem b){return Selected==b || groupSelection.Contains(b.Id);}
    internal IEnumerable<TimelineItem> Group(TimelineItem b){
        yield return b;
        if(groupSelection.Contains(b.Id))
            foreach(var id in groupSelection)
                if(id!=b.Id && byId.ContainsKey(id))yield return byId[id];
    }
    void SetupEditing(Panel group,string[] h){
        retry.Tick+=delegate{
            retry.Stop();
            var action=deferred;
            deferred=null;
            if(action!=null)action();
        };
        editWords=h.Skip(38).Select(Decode).ToArray();
        snapEnabled=h[36]=="1";
        Button snap=null;
        snap=FoldTool("\uE80A",EditWord(1),delegate{
            if(Waiting || Partial)return;
            snapEnabled=!snapEnabled;
            SetFoldState(snap,snapEnabled);
            Request("prefs","",snapEnabled?1:0,0,0,"");
            surface.Focus();
        });
        SetFoldState(snap,snapEnabled);
        group.Children.Add(snap);
    }
    internal void ToggleGroup(TimelineItem b){
        if(!b.Editable || b.Kind=="gap")return;
        if(Selected!=null && Selected.Editable && Selected.Kind!="gap")groupSelection.Add(Selected.Id);
        if(!groupSelection.Add(b.Id))groupSelection.Remove(b.Id);
        Selected=groupSelection.Count==0?null:byId[groupSelection.First()];
        PublishSelection();
    }
    readonly TextBlock feedback=new TextBlock{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(8,0,6,0),TextTrimming=TextTrimming.CharacterEllipsis};
    readonly System.Windows.Threading.DispatcherTimer feedbackTimer=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromSeconds(3)};
    internal void Message(string text,int level){
        feedback.Foreground=level==2?Brushes.IndianRed:TryFindResource("TextMain") as Brush??Brushes.Black;
        feedback.Text=text;feedback.ToolTip=text;
        feedbackTimer.Stop();feedbackTimer.Start();
    }
    internal void CancelPreview(){
        pending=0;deferred=null;retry.Stop();
        surface.ClearCandidate();
    }
    void Result(string value){
        var f=value.Split('|');
        if((f.Length!=4 && f.Length!=5)||f[0]!=Revision)return;
        long seq=long.Parse(f[1]);
        if(seq!=pending || deferred!=null)return;
        int level=int.Parse(f[2]);
        string msg=Decode(f[3]);
        if(seq==0 && level==2){dropRow=null;dropId=null;dropAnchor=double.NaN;}
        if(f.Length==5 && seq!=0 && level!=2)surface.ShowCandidate(f[4]);
        if(seq==0 && msg==EditWord(4) && conflict!=null){
            var b=conflict;
            var menu=ThemedMenu();
            Option(menu,9,delegate{Request("union",b.Id,conflictStart,conflictEnd,0,"");});
            menu.IsOpen=true;
        }
        surface.Feedback(level);
        Message((level==0?"✓ "+EditWord(10):level==1?"⚠ "+EditWord(30):"×")+"   "+msg,level);
    }
    void Request(string op,string ids,long a,long z,long seq,string input){
        if(Waiting || (Partial && op!="left" && op!="right"))return;
        if(ReadOnly && op!="navigate" && op!="view" && op!="prefs")return;
        if(seq==0 && op!="prefs" && op!="copy" && op!="picker")Waiting=true;
        bool preserve=true;
        if(op!="prefs" && op!="picker"){
            if((Keyboard.Modifiers&ModifierKeys.Alt)!=0)preserve=!preserve;
            if((op=="delete" || (op=="blockCommand" && input=="delete")) &&
               (Keyboard.Modifiers&ModifierKeys.Shift)!=0)preserve=false;
            if(op!="copy" && op!="undo" && op!="redo"){
                string locks=LockedIds();
                if(locks!="")ids+=":"+locks;
            }
        }
        if(op=="copy" || op=="cut" || (op=="range" && new[]{"clip","cut","shared","whole","expand","clone"}.Contains(input))){
            input=(op=="copy"?"clip":op=="cut"?"cut":input)+"~"+
                string.Join(";",items.Where(x=>x.Track>=0 && x.Key!="").Select(x=>x.Id+"="+x.Track));
        }
        pending=seq;
        send(string.Join(",",new[]{ "E",Revision,op,ids,a.ToString(),z.ToString(),preserve?"1":"0",
            seq.ToString(),surface.CursorTime.ToString(),input }));
    }
    internal bool CanSwap(TimelineItem block){
        return Movable(block) && block.Start<block.End && block.Key!="" &&
            block.Mark=="" && block.Paths.Count==0;
    }
    internal bool CanSwapAtom(TimelineItem block){
        return !ReadOnly && !Partial && block!=null && block.Diamond && block.Pair=="" &&
            Visible(block) && !Locked(block) && (block.Flags&16)==0;
    }
    internal void SwapBlocks(TimelineItem first,TimelineItem second){
        CancelPreview();
        Request("swapBlocks",first.Id+"+"+second.Id,0,0,0,"");
    }
    internal void Edit(TimelineItem b,string op,long a,long z,bool preview){
        // A long timeline can take more than one input frame to project.
        // Coalesce pointer samples before parsing it, including the sample on mouse-up.
        if(preview && (items.Count>2048 || (pending!=0 && watch.ElapsedMilliseconds-lastPreview<60))){
            deferred=delegate{SendEdit(b,op,a,z,true);};
            if(items.Count>2048)retry.Stop();
            retry.Start();
            return;
        }
        SendEdit(b,op,a,z,preview);
    }
    void SendEdit(TimelineItem b,string op,long a,long z,bool preview){
        deferred=null;retry.Stop();
        if(preview)lastPreview=watch.ElapsedMilliseconds;
        string ids=b.Id;
        if(op=="move"||op=="delete"||op=="cut"||op=="copy")ids=string.Join("+",Group(b).Select(x=>x.Id));
        conflict=ids==b.Id && b.Count==1 && (op=="move"||op=="left"||op=="right")?b:null;
        conflictStart=a;conflictEnd=z;
        Request(op,ids,a,z,preview?++ticket:0,"");
    }
    long inputTicket;
    static string EncodeInput(string value){
        return value.Replace("%","%25").Replace("&","%26").Replace(",","%2C").Replace("|","%7C")
            .Replace("\r","%0D").Replace("\n","%0A");
    }
    void Prompt(string title,string value,Action<string> done){
        if(accept!=null || Waiting || Partial)return;
        accept=done;
        send("I,"+Revision+","+ (++inputTicket)+","+EncodeInput(title)+","+EncodeInput(value));
    }
    void InputCompleted(string value){
        var parts=value.Split(new[]{'|'},4);
        if(parts.Length!=4 || parts[0]!=Revision || parts[1]!=inputTicket.ToString())return;
        var done=accept;
        accept=null;
        surface.Focus();
        if(parts[2]=="1" && done!=null)done(Decode(parts[3]));
    }
    internal bool CanOpenRulerGap(TimelineItem gap){
        return !Waiting && !Partial && !ReadOnly && gap!=null && gap.Kind=="gap" && !Locked(gap);
    }
    internal bool CanEditRulerGap(TimelineItem gap){
        return CanOpenRulerGap(gap) && gap.Editable &&
            (gap.Mark=="" || gap.Mark=="random" || gap.Mark=="randvar" || gap.Mark=="variable");
    }
    internal bool CanDragRulerGap(TimelineItem gap){
        return CanEditRulerGap(gap) && !(gap.Mark=="randvar" && gap.LowVar && gap.HighVar);
    }
    internal TimelineItem GapBefore(TimelineItem key){
        if(key==null || key.Kind=="gap" || key.Kind=="comment" || key.Track<0)return null;
        TimelineItem hit=null;
        foreach(var gap in Gaps){
            if(gap.Segment==key.Segment && gap.End==key.Start && CanDragRulerGap(gap))hit=gap;
        }
        return hit;
    }
    TimelineItem GapAt(TimelineItem key,bool before){
        if(key==null || key.Kind=="gap" || key.Track<0)return null;
        foreach(var gap in Gaps)
            if(gap.Segment==key.Segment && (before?gap.End==key.Start:gap.Start==key.End))return gap;
        return null;
    }
    internal bool NeedsLead(TimelineItem key){
        if(key==null || Selected!=key || key.Kind=="gap" || !key.Editable || ReadOnly || Waiting || Partial || Life)
            return false;
        var before=GapAt(key,true);
        if(before!=null && (before.Mark=="variable" || before.Mark=="randvar"))
            return true;
        if(GapBefore(key)!=null)return false;
        var after=GapAt(key,false);
        return after!=null && (after.Mark=="variable" || after.Mark=="randvar");
    }
    internal bool CanAdjustRulerGap(TimelineItem gap){
        return CanDragRulerGap(gap) && Chosen(gap);
    }
    internal void EditRulerGap(TimelineItem gap){
        if(CanOpenRulerGap(gap))Request("editWait",gap.Id,0,0,0,"");
    }
    void Number(string title,long value,Action<long> done){
        Prompt(title,value.ToString(),delegate(string text){
            long n;
            if(long.TryParse(text,out n)&&n>=0&&n<=long.MaxValue/4)done(n);
            else Message(EditWord(3),2);
        });
    }
    void Option(ContextMenu menu,int word,Action run,bool enabled=true){
        var item=new MenuItem{Header=EditWord(word),IsEnabled=enabled};
        string rev=Revision;
        item.Click+=delegate{
            Dispatcher.BeginInvoke(new Action(delegate{if(rev==Revision && IsVisible)run();}));
        };
        menu.Items.Add(item);
    }
    internal void Shortcut(string key){
        if(!surface.IsKeyboardFocused || surface.IsMouseCaptured || Waiting || Partial)return;
        if(key=="Delete"){
            DeleteSelection();
            return;
        }
        if(key=="^c" && surface.HasRange)RangeAction("clip");
        else if(key=="^v")Request("paste","",surface.CursorTime,surface.CursorSegment,0,"");
        else if(key=="^z"||key=="^y")Request(key=="^z"?"undo":"redo","",0,0,0,"");
        else if(Selected!=null && (key=="^c" || (Selected.Editable && Selected.Kind!="gap")))
            Edit(Selected,"copy",0,0,false);
    }
    internal void DeleteSelection(){
        if(Selected==null || ReadOnly || Partial || Waiting)return;
        if(Locked(Selected)){Message(T(44),2);return;}
        if(groupSelection.Count>1){
            Edit(Selected,"delete",0,0,false);
            return;
        }
        if(IsLifecycleMain(Selected) || Selected.Kind=="disabled" || (Selected.Flags&16)!=0)return;
        Request("blockCommand",Selected.Id,0,0,0,"delete");
    }
    internal void Actions(TimelineItem b,TimelineRow row=null,bool timeSelection=false){
        if(ReadOnly || Partial)return;
        var popup=ThemedMenu();
        if(!Life && timeSelection){
            SelectionMenu(popup,null);
            popup.IsOpen=true;
            return;
        }
        if(b!=null){
            if(IsLifecycleMain(b) || b.Kind=="disabled" || (b.Flags&16)!=0)return;
            bool selected=!Life && !surface.HasRange && Chosen(b);
            if(selected){
                SelectionMenu(popup,b);
                if(groupSelection.Count>1){
                    popup.IsOpen=true;
                    return;
                }
                popup.Items.Add(new Separator());
            }
            bool canChange=!Locked(b);
            Option(popup,16,delegate{Request("blockCommand",b.Id,0,0,0,"copy");});
            Option(popup,17,delegate{Request("blockCommand",b.Id,0,0,0,"cut");},canChange);
            Option(popup,18,delegate{Request("blockCommand",b.Id,0,0,0,"disable");},canChange);
            Option(popup,19,delegate{Request("blockCommand",b.Id,0,0,0,"delete");},canChange);
            if(b.End>b.Start && b.Right-b.X<24 && Zoom<16){
                Entry(popup,S(34)+"  ·  "+(b.End-b.Start)+" ms",delegate{
                    ZoomBy(16/Zoom,Math.Max(0,b.X-Left));
                    Reveal(b.X,b.Track);
                });
            }
            if(canChange && b.Editable && b.Mark=="" && b.Key!="" && (b.TimedKey || b.Kind=="key")){
                popup.Items.Add(new Separator());
                Option(popup,6,()=>Number(EditWord(6),b.Hold,n=>{
                    if(n>int.MaxValue || b.Count>100000 || b.Pause>int.MaxValue){Message(EditWord(3),2);return;}
                    Request("right",b.Id,b.Start,b.Start+n*b.Count+b.Pause*(b.Count-1),0,"");
                }));
                if(b.Pair==""){
                    Option(popup,15,()=>Number(EditWord(15),b.Count,n=>Request("count",b.Id,b.Start,n,0,"")));
                    if(b.Count>1){
                        Option(popup,11,()=>Number(EditWord(11),b.Pause,n=>Request("pause",b.Id,b.Start,n,0,"")));
                        Option(popup,7,()=>Request("separate",b.Id,b.Start,b.End,0,""));
                    }
                }else if(b.Target=="" && (b.Flags&2)==0)
                    Option(popup,8,()=>Request("merge",b.Id,b.Start,b.End,0,""));
            }
            if(canChange && b.TimedKey && b.Editable && b.Mark=="" && b.Pair==""){
                var split=new MenuItem{Header=EditWord(21)+" / "+EditWord(24)+" / "+EditWord(22)};
                var rev=Revision;
                split.Click+=delegate{
                    if(rev==Revision && IsVisible)Request("split",b.Id,b.Start,b.End,0,"");
                };
                popup.Items.Add(split);
            }
        }else{
            if(Life)return;
            Option(popup,26,delegate{Request("paste","",surface.CursorTime,surface.CursorSegment,0,"");});
            if(row!=null && row.Path==null){
                popup.Items.Add(new Separator());
                Entry(popup,T(1),AddTrack);
                Entry(popup,EditWord(19),delegate{
                    if(!CanDeleteRow(row))return;
                    Rows.Remove(row);
                    RowsChanged();
                },CanDeleteRow(row));
            }
        }
        popup.IsOpen=true;
    }

}

internal sealed partial class TimelineSurface
{
    sealed class Gesture {
        public TimelineItem Block,Swap;
        public string Op;
        public long Start,End,Origin,A,Z;
        public int Level=1;
        public double Snap=double.NaN, Down;
        public bool Moved,Copy,Invalid,Extend;
        public double DownY,DownScroll,GrabX,GhostX;
        public TimelineRow Target;
        public string Drop,Ids;
        public long At;
        public int Seg;
    }
    Gesture drag;
    internal int CursorSegment {get{return segment;}}
    internal void Feedback(int level){
        if(drag!=null){if(drag.Invalid)return;drag.Level=level;CursorLayer();}
        else if(stroke!=null){stroke.Level=level;CursorLayer();}
    }
    string Handle(TimelineItem b,double x){
        if(host.ReadOnly || host.Locked(b) || (b.Flags&16)!=0 || host.Waiting)return "";
        if(b.Diamond){
            if(host.Partial)return "";
            if(b.Kind=="key" && b.Editable && b.Mark=="" && b.Count==1 && x>=b.Right-6)return "right";
            return b.Pair=="" || b.Editable?"atomMove":"";
        }
        if(host.Life && !b.Editable && b.Kind!="gap" && b.Kind!="comment" && b.Mark!="uncertain" &&
           b.Pair=="" && (b.Right-x>7 || (b.Mark!="display" && b.Mark!="call" && b.Retry<0 && b.Timeout<0)))return "move";
        if(b.Paths.Count>0 && !host.Life && x<Math.Max(b.Right,b.X+58)-9)return "move";
        if(b.Paths.Count>0 && b.Mark=="call")return "times";
        if(b.Mark=="display" && x>=b.Right-7)return "display";
        if(b.Retry>=0)return "retry";
        if(b.Timeout>=0)return "timeout";
        if(b.Mark=="uncertain" && !host.ReadOnly)
            return Math.Abs(x-b.X)<7?"downEdge":Math.Abs(x-b.Right)<7?"upEdge":"";
        if(!b.Editable)return !host.Partial && b.Track>=0 && b.Kind!="gap"?"row":"";
        if(b.Mark=="random" || b.Mark=="randvar"){
            double lo=host.At(b.Start+b.Low,b.Segment);
            double hi=host.GapRight(b);
            double dLo=!b.LowVar?Math.Abs(x-lo):double.PositiveInfinity;
            double dHi=!b.HighVar?Math.Abs(x-hi):double.PositiveInfinity;
            if(Math.Min(dLo,dHi)<8)
                return dHi<dLo || (dHi==dLo && x>=hi)?"upper":"lower";
            return "";
        }
        if(b.Kind=="gap")
            return Math.Abs(x-host.GapRight(b))<=8?"gap":"";
        double edge=Math.Min(b.TimedKey && host.Compressed(b)?10:6,(b.Right-b.X)/3);
        if(host.Partial)return x<b.X+edge && (b.Flags&32)!=0?"left":x>b.Right-edge && (b.Flags&64)!=0?"right":"";
        if(x<b.X+edge)return "left";
        if(x>b.Right-edge)return "right";
        if(b.Count>1 && b.Hold+b.Pause>0){
            int seg;
            long ms=host.Time(x,out seg)-b.Start;
            if(ms%(b.Hold+b.Pause)>=b.Hold)return "pause";
        }
        return "move";
    }
    void BeginBlock(TimelineItem b,Point p,int clicks){
        string op=Handle(b,p.X-Offset);
        bool copy=op!="atomMove" && (Keyboard.Modifiers&ModifierKeys.Control)!=0;
        bool extend=op!="atomMove" && !copy && clicks==1 && op!="" && b.Kind!="gap" && (Keyboard.Modifiers&ModifierKeys.Shift)!=0;
        if(!copy && !extend)host.Pick(b,clicks,clicks==1 && op=="move" && host.Chosen(b));
        if(clicks!=1 || op=="")return;
        int seg;
        double grabX=op=="atomMove"?Math.Max(-TimelineHost.DiamondWidth/2,Math.Min(TimelineHost.DiamondWidth/2,p.X-(b.X+Offset+TimelineHost.DiamondWidth/2))):0;
        drag=new Gesture{Block=b,Op=op,Origin=host.Time(p.X-Offset,out seg),Down=p.X,DownY=p.Y,DownScroll=host.Left,GrabX=grabX,GhostX=b.X+Offset+TimelineHost.DiamondWidth/2,Copy=copy,Extend=extend,Start=b.Start,End=b.End,A=b.Start,Z=b.End};
        if(CaptureMouse()){
            Cursor=op=="atomMove"?Cursors.Arrow:op=="row"?Cursors.SizeNS:op=="move"?Cursors.SizeAll:Cursors.SizeWE;
            timer.Start();
        }else drag=null;
    }
    void MoveBlock(Point p){
        // Always measure from pointer-down, even after a snap or a rejected landing.
        var g=drag;
        if(g==null)return;
        double dx=Math.Abs(p.X-g.Down),dy=Math.Abs(p.Y-g.DownY);
        if(!g.Moved && Math.Max(dx,dy)<4)return;
        if(!g.Moved && g.Extend)host.Pick(g.Block,1,g.Op=="move" && host.Chosen(g.Block));
        g.Moved=true;
        ClearCandidate();
        if(g.Op=="row"){
            g.Target=RowAt(p);
            g.Invalid=g.Target==null || g.Target.Locked;
            g.Level=g.Invalid?2:0;
            CursorLayer();return;
        }
        int s;
        long pointer=host.Time(p.X-Offset,out s);
        g.Swap=null;
        g.Drop=null;
        g.Invalid=false;
        if(!host.Partial && !host.Life && TransferMove(g,p))return;
        if(RangeMove(g,p.X-g.Down))return;
        if(g.Op=="lead"){
            double line;
            long next=SnapGapTime(Math.Max(g.Start,pointer),g.Block.Segment,out line);
            g.Snap=line;g.A=g.Start;g.Z=Math.Max(g.Start,next);
            g.Level=1;CursorLayer();
            if(g.Z>g.A)host.Edit(g.Block,"lead",g.A,g.Z,true);
            return;
        }
        if(g.Op=="atomMove"){
            double half=TimelineHost.DiamondWidth/2;
            double centerX=p.X-g.GrabX;
            double timelineX=Math.Max(0,centerX-half-Offset);
            // The current ruler still includes the slot that disappears on drop.
            double slotWidth=g.Block.Right-g.Block.X;
            long rawTime=host.Time(timelineX>g.Block.X?timelineX+slotWidth:timelineX,out s);
            g.Target=RowAt(p);
            if(g.Target!=null && g.Target.Path!=null)g.Target=null;
            int targetTrack=g.Target!=null?host.VisibleRows.IndexOf(g.Target):g.Block.Track;
            if(g.Target!=null && g.Target.Locked)g.Invalid=true;
            if(!host.Partial && host.CanSwapAtom(g.Block)){
                var other=AtPoint(p).FirstOrDefault(b=>b!=g.Block && b.Segment==g.Block.Segment && host.CanSwapAtom(b));
                if(other!=null){
                    g.Swap=other;g.A=other.Start;g.Z=other.Start;
                    g.GhostX=other.X+Offset+half;
                    g.Invalid=false;g.Snap=double.NaN;g.Level=0;
                    host.CancelPreview();CursorLayer();return;
                }
            }
            long snapped=SnapTime(rawTime,g.Block.Segment,targetTrack,out g.Snap);
            g.A=Math.Max(0,snapped);g.Z=g.A;
            // An atom is inserted before existing commands at the target time.
            double landing=g.A==g.Start?g.Block.X:host.Project(g.A,false)-(g.A>g.Start?slotWidth:0);
            if(!double.IsNaN(g.Snap))g.Snap=landing;
            g.GhostX=landing+Offset+half;
            if(host.InBlockedGap(g.A,g.Block.Segment))g.Invalid=true;
            g.Level=g.Invalid?2:(g.A==g.Start?0:1);
            if(g.Invalid || g.A==g.Start)host.CancelPreview();
            if(!g.Invalid && g.A==g.Start && g.Target!=null && g.Target.Blocks.Any(b=>b!=g.Block && b.Start<g.A && g.A<b.End)){
                g.Invalid=true;g.Level=2;
            }
            CursorLayer();
            if(g.Invalid){host.Message(InvalidReason(g),2);return;}
            if(g.A!=g.Start)host.Edit(g.Block,"atomMove",g.A,g.A,true);
            return;
        }
        long delta=pointer-g.Origin;
        bool left=g.Op=="left"||g.Op=="move";
        long edge=left?g.Start:g.End;
        if(g.Op=="left" || g.Op=="right" || g.Op=="gap"){
            double edgeX=left?g.Block.X:g.Op=="gap"?host.GapRight(g.Block):g.Block.Right;
            double movement=p.X-g.Down+host.Left-g.DownScroll;
            if((g.Op=="gap" && !host.Compressed(g.Block)) || (g.Block.Diamond && g.Op=="right"))
                delta=(long)Math.Round(movement/host.Zoom);
            else
                delta=host.Time(edgeX+movement,out s)-edge;
        }
        g.Snap=double.NaN;
        if(g.Op=="move" && dy>dx*2)delta=0;
        else if(g.Op!="pause"){
            delta=(g.Op=="gap"?SnapGapTime(Math.Max(0,edge+delta),g.Block.Segment,out g.Snap):SnapTime(Math.Max(0,edge+delta),g.Block.Segment,g.Block.Track,out g.Snap))-edge;
        }
        if(g.Op=="move")delta=Math.Max(-host.Group(g.Block).Min(b=>b.Start),delta);
        g.A=left?Math.Max(0,g.Start+delta):g.Start;
        g.Z=g.Op=="left"?g.End:Math.Max(0,g.End+delta);
        if(g.Op=="pause")g.Z=Math.Max(0,g.Block.Pause+delta);
        if(g.Op=="left")g.A=Math.Min(g.A,g.Z);
        else if(g.Op!="pause")g.Z=Math.Max(g.A,g.Z);
        g.Target=null;
        if(g.Op=="move" && !host.Partial && !g.Copy && dx>=dy && host.Group(g.Block).Count()==1 && host.CanSwap(g.Block)){
            var other=AtPoint(p).FirstOrDefault(b=>b!=g.Block && b.Start!=g.Start && b.Segment==g.Block.Segment &&
                host.CanSwap(b) && p.X-Offset>b.X+Math.Min(6,(b.Right-b.X)/3) &&
                p.X-Offset<b.Right-Math.Min(6,(b.Right-b.X)/3));
            if(other!=null){
                g.Swap=other;g.A=other.Start;g.Z=g.A+g.End-g.Start;
                g.Invalid=false;
                g.Snap=double.NaN;g.Level=g.Invalid?2:1;
                CursorLayer();return;
            }
        }
        if(!g.Invalid && !host.Life && g.Op=="move" && dy>=4 && dy*2>dx && host.Group(g.Block).Count()==1){
            var target=RowAt(p);
            if(target!=null && target!=host.VisibleRows[g.Block.Track]){
                g.Target=target;
                g.Invalid=target.Locked;
            }
        }
        g.Level=g.Invalid?2:1;
        if(g.Block.Kind=="gap")Refresh();
        else CursorLayer();
        if(g.Invalid){host.Message(InvalidReason(g),2);return;}
        if(g.Target!=null && g.A==g.Start && !g.Copy)return;
        if(g.Copy)host.Transform("duplicate",g.Block,g.A,g.Z,true);
        else if(!host.Life && g.Block.Paths.Count>0 && g.Op=="move")host.Transfer(g.Block.Id,g.A,g.Block.Segment,"path~0~",true);
        else host.Edit(g.Block,g.Op,g.A,g.Z,true);
    }
    void DrawGesture(DrawingContext dc){
        var g=drag;
        if(g==null||!g.Moved||g.Drop!=null)return;
        if(g.Op=="lead"){
            var brushLead=g.Level==2?Brushes.Firebrick:Brushes.DarkOrange;
            double x=host.At(g.A,g.Block.Segment)+Offset,r=host.At(g.Z,g.Block.Segment)+Offset;
            var rect=new Rect(x,0,Math.Max(3,r-x),TimelineHost.TickHeight);
            dc.PushOpacity(.85);dc.DrawRoundedRectangle(brushLead,new Pen(brushLead,2),rect,3,3);dc.Pop();
            if(rect.Width>=18)Text(dc,(g.Z-g.A)+" ms",rect.Left+6,rect.Top+rect.Height/2,rect.Width-10,Brushes.White);
            return;
        }
        var brush=g.Level==0?Brushes.SeaGreen:g.Level==1?Brushes.DarkOrange:Brushes.Firebrick;
        if(g.Swap!=null){
            var other=g.Swap;
            double y=host.Header+other.Track*Row-host.TopOffset;
            if(other.Diamond){
                double half=TimelineHost.DiamondWidth/2,ry=Math.Min(half,(Row-2)/2);
                dc.DrawGeometry(null,new Pen(brush,2),DiamondGeometry(other.X+Offset+half,y+Row/2,half+1,ry+1));
            }else{
                dc.DrawRoundedRectangle(null,new Pen(brush,2),new Rect(other.X+Offset,y+2,Math.Max(3,other.Right-other.X),Row-4),3,3);
            }
        }
        if(!double.IsNaN(g.Snap))dc.DrawLine(new Pen(brush,1),new Point(g.Snap+Offset,0),new Point(g.Snap+Offset,ActualHeight));
        if(g.Op=="atomMove"){
            var b=g.Block;
            int track=g.Swap!=null?g.Swap.Track:g.Target==null?b.Track:host.VisibleRows.IndexOf(g.Target);
            double y=host.Header+track*Row-host.TopOffset;
            if(y>=host.Header){
                double half=TimelineHost.DiamondWidth/2,ry=Math.Min(half,(Row-2)/2);
                double cx=g.GhostX;
                var ghost=DiamondGeometry(cx,y+Row/2,half,ry);
                dc.PushOpacity(.82);dc.DrawGeometry(brush,new Pen(brush,2),ghost);dc.Pop();
                DrawDiamondIcon(dc,cx,y+Row/2,b);
            }
            host.Message(g.Invalid?host.EditWord(3):g.Swap!=null?b.Label+" \u21C4 "+g.Swap.Label:b.Label+" \u00B7 "+g.A+" ms   \u0394 "+(g.A-g.Start)+" ms",g.Level);
            return;
        }
        // 参数预览使用自身单位，不能把次数、超时上限或重试间隔画成确定的结束时间。
        if(g.Op=="times" || g.Op=="timeout" || g.Op=="retry"){
            var item=g.Block;
            string value=g.Op=="times"?"×"+g.Z:g.Op=="timeout" && g.Z==0?"∞":g.Z+" ms";
            host.Message(host.P(g.Op=="times"?18:g.Op=="retry"?6:7)+"  "+value,g.Level);
            double x0=Math.Max(Label,Math.Min(ActualWidth-1,last.X));
            double y0=host.Header+item.Track*Row-host.TopOffset;
            dc.DrawLine(new Pen(brush,2),new Point(x0,y0+2),new Point(x0,y0+Row-2));
            return;
        }
        foreach(var b in host.Group(g.Block)){
            long a=g.Op=="move"?b.Start+g.A-g.Start:g.A;
            long z=g.Op=="move"?b.End+g.A-g.Start:g.Op=="pause"?g.End+(g.Z-b.Pause)*(b.Count-1):g.Z;
            if(g.Op=="display")z=b.Start+g.Z;
            bool isRand=b.Mark=="random" || b.Mark=="randvar";
            long lo=b.Low,hi=b.High;
            if(isRand){
                lo=g.Op=="lower"?g.Z:(b.LowVar && g.Op=="upper"?Math.Min(b.Low,g.Z):b.Low);
                hi=g.Op=="upper"?g.Z:Math.Max(b.High,lo);
                a=b.Start;z=b.Start+hi;
            }
            if(b.Paths.Count>0 && g.Op!="move")z=b.Start+g.Z;
            double x=host.At(a,b.Segment)+Offset,r=host.Project(z,false)+Offset;
            int track=g.Target==null?b.Track:host.VisibleRows.IndexOf(g.Target);
            double y=b.Kind=="gap"?0:host.Header+track*Row-host.TopOffset;
            if(b.Kind!="gap" && y<host.Header)continue;
            var rect=b.Kind=="gap"?new Rect(x,0,Math.Max(3,r-x),TimelineHost.TickHeight):new Rect(x,y+2,Math.Max(3,r-x),Row-4);
            dc.PushOpacity(.85);dc.DrawRoundedRectangle(brush,new Pen(brush,2),rect,3,3);dc.Pop();
            if(b.Kind=="gap"){
                if(isRand){
                    double loX=host.At(b.Start+lo,b.Segment)+Offset,hiX=host.At(b.Start+hi,b.Segment)+Offset;
                    var hatch=Rect.Intersect(rect,new Rect(loX,rect.Top,Math.Max(0,hiX-loX),rect.Height));
                    if(!hatch.IsEmpty && hatch.Width>0){
                        dc.PushClip(new RectangleGeometry(hatch));
                        dc.PushOpacity(.42);
                        var hpen=new Pen(Brushes.White,1);
                        double first=loX+Math.Floor((hatch.Left-rect.Height-loX)/6)*6;
                        for(double hx=first;hx<hatch.Right;hx+=6)
                            dc.DrawLine(hpen,new Point(hx,rect.Bottom),new Point(hx+rect.Height,rect.Top));
                        dc.Pop();
                        dc.Pop();
                    }
                    double handleX=g.Op=="lower"?Math.Max(rect.Left+1,loX-2):Math.Min(rect.Right-5,hiX-2);
                    dc.DrawRectangle(Brushes.White,new Pen(brush,1),new Rect(handleX,rect.Top+3,4,rect.Height-6));
                }
                if(rect.Width>=18){
                    double textLeft=rect.Left+6;
                    if(isRand && g.Op=="lower"){
                        double loX=Math.Max(rect.Left+1,host.At(b.Start+lo,b.Segment)+Offset-2);
                        if(loX<textLeft+2)textLeft=Math.Max(textLeft,loX+6);
                    }
                    double textWidth=rect.Right-textLeft-6;
                    if(textWidth>=10)Text(dc,GapDragText(g,b),textLeft,rect.Top+rect.Height/2,textWidth,Brushes.White);
                }
            }else CommandFace(dc,rect,b.IconKey,b.Label);
        }
    }
    string InvalidReason(Gesture g){
        if(g.Target!=null && g.Target.Locked)return host.T(44);
        if(g.Op=="atomMove")return g.A==g.Start?host.T(3):host.T(2);
        return host.EditWord(3);
    }
    void FinishBlock(){
        var g=drag;
        Stop();
        if(g==null)return;
        if(!g.Moved){if(g.Copy)host.ToggleGroup(g.Block);else if(g.Extend)host.ChooseTo(g.Block);return;}
        if(g.Invalid){host.Message(InvalidReason(g),2);return;}
        if(g.Drop!=null){host.Transfer(g.Ids,g.At,g.Seg,g.Drop,false);return;}
        if(g.Swap!=null){host.SwapBlocks(g.Block,g.Swap);return;}
        if(g.Target!=null && (g.Op=="row" || (g.A==g.Start && !g.Copy))){
            host.Relocate(g.Block,g.Target);return;
        }
        if(!host.Life && g.Op=="move" && g.Block.Paths.Count>0){
            if(!g.Copy)host.Transfer(g.Block.Id,g.A,g.Block.Segment,"path~0~",false);
            return;
        }
        if(g.Block.Mark=="random" || g.Block.Mark=="randvar" || g.Block.Mark=="uncertain" || g.Block.Paths.Count>0){host.Edit(g.Block,g.Op,g.A,g.Z,false);return;}
        if(g.Op=="atomMove"){
            if(g.Target!=null && g.A==g.Start){
                if(g.Target!=host.VisibleRows[g.Block.Track])host.Relocate(g.Block,g.Target);
                return;
            }
            if(g.Target!=null)host.DropOn(g.Target,g.Block.Id);
            if(g.A!=g.Start){
                host.AnchorDrop(g.Block,g.GhostX-Label-TimelineHost.DiamondWidth/2);
                host.Edit(g.Block,"atomMove",g.A,g.A,false);
            }
            return;
        }
        if(g.Copy){
            host.Transform("duplicate",g.Block,g.A,g.Z,false,g.Target);
            return;
        }
        if(g.Target!=null)host.DropOn(g.Target,g.Block.Id);
        if(g.A!=g.Start || g.Z!=(g.Op=="pause"?g.Block.Pause:g.End))
            host.Edit(g.Block,g.Op,g.A,g.Z,false);
    }
    void DrawSegments(DrawingContext dc,TimelineItem b,Rect rect,bool selected){
        if(b.Count>1 && b.Hold+b.Pause>0){
            int s;
            long period=b.Hold+b.Pause;
            long first=Math.Max(0,(host.Time(host.Left,out s)-b.Start)/period);
            long step=1;
            dc.PushOpacity(.6);
            for(long k=first;k<b.Count-1;k+=step){
                double x=host.At(b.Start+period*k+b.Hold,b.Segment)+Offset;
                if(x>ActualWidth)break;
                double right=host.Project(b.Start+period*(k+1),false)+Offset;
                step=Math.Max(1,(long)((host.Inverse(x-Offset+1)-b.Start-b.Hold)/period)-k);
                dc.DrawRectangle(host.Background,null,new Rect(x,rect.Y,Math.Max(1,right-x),rect.Height));
            }
            dc.Pop();
        }
        if(selected&&b.Editable){
            if(b.Kind!="gap")dc.DrawRectangle(Brushes.White,null,new Rect(b.X+Offset+1,rect.Y+4,3,rect.Height-8));
            dc.DrawRectangle(Brushes.White,null,new Rect(b.Right+Offset-4,rect.Y+4,3,rect.Height-8));
        }
    }
}
