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
    internal bool Waiting;
    long ticket, pending, lastPreview;

    internal string EditWord(int i){ return editWords[i]; }
    internal bool Snapping {get{return IsBranch?branchParent.Snapping:snapEnabled;}}
    internal bool Grouped(TimelineItem b){return groupSelection.Count>1 && groupSelection.Contains(b.Id);}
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
        editWords=h.Skip(38).Take(27).Select(Decode).ToArray();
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
        editMode=h[35]=="2"?2:0;
        Button mode=null;
        mode=Tool(EditWord(8+editMode)+"  ▾",EditWord(8+editMode),delegate{
            if(Waiting || Partial)return;
            if(surface.WheelPending){surface.CommitWheelDuration();if(Waiting)return;}
            var menu=ThemedMenu(mode,System.Windows.Controls.Primitives.PlacementMode.Bottom);
            foreach(int i in new[]{0,2}){
                int choice=i;
                Entry(menu,EditWord(8+i),delegate{
                    editMode=choice;
                    mode.Content=EditWord(8+choice)+"  ▾";
                    mode.ToolTip=EditWord(8+choice);
                    Request("prefs","",choice,0,0,"mode");
                    surface.Focus();
                },true,i==editMode);
            }
            menu.IsOpen=true;
        });
        mode.MinWidth=86;
        group.Children.Add(mode);
    }
    // 0 填充，2 扩容（保留原配置值）。只考虑目标轨道上的实际跨度。
    int editMode;
    int EffectiveEditMode {get{return IsBranch?branchParent.editMode:editMode;}}
    internal long RoomEnd(TimelineItem key,long start){
        if(EffectiveEditMode==2)return long.MaxValue;
        if(key!=null){
            if(key.AutoRow!=null)foreach(var b in key.AutoRow.Blocks)
                if(b!=key && b.Start>=start && b.End>b.Start)return b.Start;
            return long.MaxValue;
        }
        // 跨过光标的按住不会因扩容让出起点。只用首条能从光标开始的轨道计算差额。
        foreach(var row in autoRows){
            if(row.Locked || row.Hidden)continue;
            bool occupied=false;
            foreach(var b in row.Blocks){
                if(b.Start>=start){
                    if(b.End>b.Start)return b.Start;
                    continue;
                }
                if(b.End>start || (b.End==start && b.Dynamic)){
                    occupied=true;
                    break;
                }
            }
            if(!occupied)return long.MaxValue;
        }
        return long.MaxValue;
    }
    // 与 _TLRepeatPauses 一致，随机或变量等待须从一次非末次松开开始，替代其后的固定停顿。
    internal bool TryRepeatEnd(TimelineItem key,long start,long hold,long pause,out long end,bool resizing=false){
        long period=hold+pause,origin=start;
        end=start+key.Count*period-pause;
        long cut=long.MaxValue;
        if(resizing && end>key.End)cut=EffectiveEditMode==2?key.End:Math.Max(key.End,RoomEnd(key,key.End));
        long shift=Math.Max(0,end-cut);
        foreach(var gap in Gaps){
            if(gap.Segment!=key.Segment || !gap.IsBlockedGap || gap.End<=start)continue;
            long left=gap.Start+(gap.Start>=cut?shift:0);
            if(left>=end)break;
            long elapsed=left-origin-hold;
            if(period<=0 || elapsed<0 || elapsed%period!=0 || elapsed/period>=key.Count-1)return false;
            long delta=gap.End-gap.Start-pause;
            origin+=delta;end+=delta;
        }
        return true;
    }
    internal bool InvalidEnd(TimelineItem key,long end){
        long actual;
        return InvalidEnd(key,end,out actual);
    }
    internal bool InvalidEnd(TimelineItem key,long end,out long actual){
        actual=end;
        if(end==key.End)return false;
        if(key.Count>1 && key.TimedKey){
            long span=Math.Max(0,end-key.Start);
            return !TryRepeatEnd(key,key.Start,key.RepeatValue(span,key.RatioHold),
                key.RepeatValue(span,key.RatioPause),out actual,true);
        }
        if(end>key.End && EffectiveEditMode==2)return false;
        // 填充超出空位时，后续间隔会整体顺延。检查扩容前的端点。
        return InBlockedGap(end,key.Segment) && (end<=key.End || end<=RoomEnd(key,key.End));
    }
    internal bool CanWheelDuration(TimelineItem b){
        if(b==null || b!=Selected || groupSelection.Count>1 || surface.HasRange ||
           ReadOnly || (Partial && (b.Flags&64)==0) || Waiting || b.Track<0 || b.Kind=="gap" || Locked(b) || (b.Flags&16)!=0)return false;
        return b.Editable && b.Mark=="" && b.Key!="" && (b.Kind=="key" || b.Kind=="mouse" || b.Kind=="joy");
    }
    internal void ChangeDuration(TimelineItem b,long steps,bool collapse){
        if(!CanWheelDuration(b) || steps==0)return;
        long target=WheelEnd(b,steps);
        if(InvalidEnd(b,target)){Message(InBarrier(target,b.Segment)?T(3):EditWord(4),2);return;}
        if(target!=b.End)Edit(b,"right",b.Start,target,false,"",collapse && target<b.End);
    }
    internal long WheelEnd(TimelineItem b,long steps){
        long unit=b.Count>1 && b.RatioHold==0?b.Pause:b.Hold;
        long next=Math.Max(Partial?1:0,Math.Min(int.MaxValue,unit+steps));
        if(next==unit)return b.End;
        long basis=b.RatioHold==0?b.RatioPause:b.RatioHold;
        decimal span=b.Count>1 && basis>0
            ? Math.Round((decimal)b.RatioSpan*next/basis,MidpointRounding.AwayFromZero)
            : (decimal)next*b.Count+(decimal)b.Pause*(b.Count-1);
        return span>long.MaxValue-b.Start?b.End:b.Start+(long)span;
    }
    internal long RepeatLeftLimit(TimelineItem b){
        if(Partial && b.Order>1 && b.Order<=items.Count){
            var previous=items[b.Order-2];
            if(previous.Kind=="gap" && previous.End==b.Start)return b.End-previous.Start;
        }
        long limit=b.End;
        foreach(var other in items){
            if(other==b || (other.Kind=="gap" && other.Mark==""))continue;
            if(other.End<=b.Start)limit=Math.Min(limit,b.End-other.End);
            else if(other.Start<=b.Start)limit=Math.Min(limit,b.End-other.Start);
        }
        return limit;
    }
    internal void ToggleGroup(TimelineItem b){
        if((!b.Editable && !b.IsBarrier) || b.Kind=="gap")return;
        if(Selected!=null && (Selected.Editable || Selected.IsBarrier) && Selected.Kind!="gap")groupSelection.Add(Selected.Id);
        if(!groupSelection.Add(b.Id))groupSelection.Remove(b.Id);
        Selected=groupSelection.Count==0?null:byId[groupSelection.First()];
        PublishSelection();
    }
    readonly TextBlock feedback=new TextBlock{VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(8,0,6,0),TextTrimming=TextTrimming.CharacterEllipsis};
    readonly System.Windows.Threading.DispatcherTimer feedbackTimer=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromSeconds(3)};
    string hoverWarning="";
    Brush hoverColor;
    internal void SetHoverWarning(string text,Brush color=null){
        if(IsBranch){branchParent.SetHoverWarning(text,color);return;}
        if(hoverWarning==text && hoverColor==color)return;
        hoverWarning=text;
        hoverColor=color;
        // 操作错误优先，计时结束后恢复当前悬停提示。
        if(!feedbackTimer.IsEnabled)ShowFeedback(hoverWarning,hoverColor);
    }
    void ShowFeedback(string text,Brush color){
        feedback.Foreground=color;
        feedback.Text=text;
        feedback.ToolTip=text==""?null:text;
    }
    internal void LoadingHint(){
        ShowFeedback(EditWord(7),Brushes.DarkGoldenrod);
        feedbackTimer.Stop();feedbackTimer.Start();
    }
    internal void Message(string text,int level){
        if(IsBranch){branchParent.Message(text,level);return;}
        if(level!=2){ClearMessage();return;}
        ShowFeedback(text,Brushes.IndianRed);
        feedbackTimer.Stop();feedbackTimer.Start();
    }
    internal void CancelPreview(){
        pending=0;deferred=null;retry.Stop();
        surface.ClearCandidate();
    }
    internal void ClearMessage(){
        if(IsBranch){branchParent.ClearMessage();return;}
        feedbackTimer.Stop();
        ShowFeedback(hoverWarning,hoverColor);
    }
    void Result(string value){
        var f=value.Split('|');
        if((f.Length!=4 && f.Length!=5)||f[0]!=Revision)return;
        long seq=long.Parse(f[1]);
        if(seq!=pending || deferred!=null)return;
        int level=int.Parse(f[2]);
        string msg=Decode(f[3]);
        if(seq==0 && level==2){ClearDropTarget();}
        if(f.Length==5 && seq!=0 && level!=2)surface.ShowCandidate(f[4]);
        surface.Feedback(level);
        Message("×   "+msg,level);
    }
    void Request(string op,string ids,long a,long z,long seq,string input,bool collapse=false){
        if(Waiting || (Partial && op!="left" && op!="right"))return;
        if(ReadOnly && op!="navigate" && op!="view" && op!="prefs")return;
        if(op=="paste" && InBlockedGap(a,(int)z)){Message(T(InBarrier(a,(int)z)?3:2),2);return;}
        if(seq==0 && op!="prefs" && op!="copy" && op!="picker" && op!="cancelCut")Waiting=true;
        if(op!="prefs" && op!="picker" && op!="cancelCut"){
            if(op!="copy" && op!="undo" && op!="redo"){
                string locks=LockedIds();
                if(locks!="")ids+=":"+locks;
            }
        }
        if(op=="copy" || op=="cut" || (op=="range" && (input=="clip" || input=="cut"))){
            // 展开的分支会插入临时行。剪贴板只记录普通轨道的相对位置。
            var lanes=new Dictionary<TimelineRow,int>();
            for(int i=0;i<autoRows.Count;i++)lanes[autoRows[i]]=i;
            input=(op=="copy"?"clip":op=="cut"?"cut":input)+"~"+
                string.Join(";",items.Where(x=>x.Track>=0 && (x.Key!="" || x.Diamond || x.IsBarrier) &&
                    x.AutoRow!=null && lanes.ContainsKey(x.AutoRow)).Select(x=>x.Id+"="+lanes[x.AutoRow]));
        }
        if(op=="paste")input="room~"+RoomEnd(null,a)+"~";
        pending=seq;
        send(string.Join(",",new[]{ "E",Revision,op,ids,a.ToString(),z.ToString(),collapse?"0":"1",
            seq.ToString(),surface.CursorTime.ToString(),input }));
    }
    internal bool CanSwapAtom(TimelineItem block){
        return !ReadOnly && !Partial && block!=null && block.Diamond && block.Pair=="" &&
            Visible(block) && !Locked(block) && (block.Flags&16)==0;
    }
    internal void SwapBlocks(TimelineItem first,TimelineItem second){
        CancelPreview();
        Request("swapBlocks",first.Id+"+"+second.Id,0,0,0,"");
    }
    internal void Edit(TimelineItem b,string op,long a,long z,bool preview,string input="",bool collapse=false){
        if(Grouped(b) && op!="copy" && op!="cut" && op!="move")return;
        // A long timeline can take more than one input frame to project.
        // Coalesce pointer samples before parsing it, including the sample on mouse-up.
        if(preview && (items.Count>2048 || (pending!=0 && watch.ElapsedMilliseconds-lastPreview<60))){
            deferred=delegate{SendEdit(b,op,a,z,true,input,collapse);};
            if(items.Count>2048)retry.Stop();
            retry.Start();
            return;
        }
        SendEdit(b,op,a,z,preview,input,collapse);
    }
    void SendEdit(TimelineItem b,string op,long a,long z,bool preview,string input,bool collapse){
        deferred=null;retry.Stop();
        if(preview)lastPreview=watch.ElapsedMilliseconds;
        string ids=b.Id;
        if(op=="move"||op=="copy"||op=="cut")ids=string.Join("+",Group(b).Select(x=>x.Id));
        if(!Partial && (op=="move" || op=="right"))
            input=WithEdgeTracks(b,op,a,z,input);
        if(op=="right")input="room~"+RoomEnd(b,b.End)+"~"+input;
        Request(op,ids,a,z,preview?++ticket:0,input,collapse);
    }
    // Only send the rows that can share a press or release with the edited keys.
    string WithEdgeTracks(TimelineItem focus,string op,long a,long z,string input){
        var starts=new HashSet<long>();
        var ends=new HashSet<long>();
        var moved=new HashSet<string>();
        foreach(var key in Group(focus)){
            if(!key.TimedKey)continue;
            moved.Add(key.Id);
            if(op=="move")starts.Add(key.Start+(a-focus.Start));
            ends.Add(op=="move"?key.End+(a-focus.Start):z);
        }
        if(moved.Count==0)return input;
        var rows=new List<string>();
        foreach(var key in items){
            if(!key.TimedKey || (!moved.Contains(key.Id) && !starts.Contains(key.Start) && !ends.Contains(key.End)))continue;
            TimelineRow target;
            int row=key.Track;
            if(groupDrops.TryGetValue(key.Id,out target))row=VisibleRows.IndexOf(target);
            else if(dropId==key.Id && dropRow!=null)row=VisibleRows.IndexOf(dropRow);
            if(row>=0)rows.Add(key.Id+"="+row);
        }
        return rows.Count<2?input:"rows~"+string.Join(";",rows)+"~"+input;
    }
    internal bool CanOpenRulerGap(TimelineItem gap){
        return !Waiting && !Partial && !ReadOnly && gap!=null && gap.Kind=="gap" && !Locked(gap);
    }
    internal bool CanDragRulerGap(TimelineItem gap){
        // 变量表达式只能打开编辑，随机间隔仅允许拖动数值端。
        return CanOpenRulerGap(gap) && gap.Editable &&
            (gap.Mark=="" || gap.Mark=="random" || (gap.Mark=="randvar" && (!gap.LowVar || !gap.HighVar)));
    }
    internal bool NeedsLead(TimelineItem key){
        if(key==null || Grouped(key) || Selected!=key || key.Kind=="gap" || key.Track<0 || key.IsBarrier || !key.Editable || ReadOnly || Waiting || Partial || Life)
            return false;
        // 仅在没有前置间隔时提供新增手柄，避免覆盖已有变量间隔的右端。
        bool variableAfter=false;
        foreach(var gap in Gaps){
            if(gap.Segment!=key.Segment)continue;
            if(gap.End==key.Start)return false;
            if(gap.Start==key.End && (gap.Mark=="variable" || gap.Mark=="randvar"))variableAfter=true;
        }
        return variableAfter;
    }
    internal bool CanAdjustRulerGap(TimelineItem gap){
        return CanDragRulerGap(gap) && Chosen(gap);
    }
    internal void EditRulerGap(TimelineItem gap){
        if(CanOpenRulerGap(gap))Request("editWait",gap.Id,0,0,0,"");
    }
    void Option(ContextMenu menu,int word,Action run,bool enabled=true){
        var item=new MenuItem{Header=EditWord(word),IsEnabled=enabled};
        switch(word){
            case 16:item.InputGestureText="Ctrl+C";break;
            case 17:item.InputGestureText="Ctrl+X";break;
            case 19:item.InputGestureText="Del";break;
            case 20:item.InputGestureText="Shift+Del";break;
            case 21:item.InputGestureText="Ctrl+Shift+X";break;
            case 26:item.InputGestureText="Ctrl+V";break;
        }
        string rev=Revision;
        item.Click+=delegate{
            Dispatcher.BeginInvoke(new Action(delegate{if(rev==Revision && IsVisible)run();}));
        };
        menu.Items.Add(item);
    }
    readonly HashSet<string> cutItems=new HashSet<string>();
    internal bool IsCut(TimelineItem b){return cutItems.Contains(b.Id);}
    void MarkCut(string ids){
        cutItems.Clear();
        if(ids!="")cutItems.UnionWith(ids.Split('+'));
        surface.Refresh();
    }
    internal void CancelCut(){
        if(cutItems.Count==0)return;
        MarkCut("");
        Request("cancelCut","",0,0,0,"");
    }
    internal void CutSelection(bool collapse){
        if(ReadOnly || Partial || Waiting)return;
        if(Selected==null){
            if(surface.HasRange)RangeAction("cut",collapse);
            return;
        }
        if(Group(Selected).Any(Locked)){Message(T(44),2);return;}
        if(Selected.Kind=="disabled" || (Selected.Flags&16)!=0)return;
        if(Selected.Kind=="gap")Request("blockCommand",Selected.Id,0,0,0,"cut",collapse);
        else Edit(Selected,"cut",0,0,false,"",collapse);
    }
    internal void Shortcut(string key){
        if(ReadOnly || !surface.IsKeyboardFocused || surface.IsMouseCaptured || Waiting)return;
        if(Partial){LoadingHint();return;}
        if(key=="Delete" || key=="+Delete")DeleteSelection(key=="+Delete");
        else if(key=="^x" || key=="^+x")CutSelection(key=="^+x");
        else if(key=="^c" && surface.HasRange)RangeAction("clip");
        else if(key=="^v")Request("paste","",surface.CursorTime,surface.CursorSegment,0,"");
        else if(key=="^z"||key=="^y")Request(key=="^z"?"undo":"redo","",0,0,0,"");
        else if(key=="^c" && Selected!=null)
            Edit(Selected,"copy",0,0,false);
    }
    internal void DeleteSelection(bool collapse){
        if(Selected==null || ReadOnly || Partial || Waiting)return;
        if(Grouped(Selected)){
            var selection=Group(Selected).ToArray();
            if(selection.Any(Locked)){Message(T(44),2);return;}
            if(selection.Any(b=>IsLifecycleMain(b)||b.Kind=="disabled"||(b.Flags&16)!=0))return;
            Request("delete",string.Join("+",selection.Select(b=>b.Id)),0,0,0,"",collapse);
            return;
        }
        if(Locked(Selected)){Message(T(44),2);return;}
        if(IsLifecycleMain(Selected) || Selected.Kind=="disabled" || (Selected.Flags&16)!=0)return;
        Request("blockCommand",Selected.Id,0,0,0,"delete",collapse);
    }
    internal void Actions(TimelineItem b,TimelineRow row=null,bool timeSelection=false){
        if(ReadOnly || Partial)return;
        var popup=ThemedMenu();
        if(!Life && timeSelection){
            Option(popup,16,()=>RangeAction("clip"));
            Option(popup,17,()=>RangeAction("cut"));
            Option(popup,21,()=>RangeAction("cut",true));
        }else if(b!=null && Grouped(b)){
            Option(popup,16,()=>Edit(b,"copy",0,0,false));
            bool canChange=!Group(b).Any(Locked);
            Option(popup,17,()=>Edit(b,"cut",0,0,false),canChange);
            Option(popup,21,()=>Edit(b,"cut",0,0,false,"",true),canChange);
            Option(popup,19,()=>DeleteSelection(false),canChange);
            Option(popup,20,()=>DeleteSelection(true),canChange);
        }else if(b!=null){
            if(IsLifecycleMain(b) || b.Kind=="disabled" || (b.Flags&16)!=0)return;
            bool canChange=!Locked(b);
            if(!Life && !IsBranch && b.IsMacroCall && CanExpand(b))
                Entry(popup,P(18),()=>Request("target",b.Id,0,0,0,""));
            Option(popup,16,delegate{Request("blockCommand",b.Id,0,0,0,"copy");});
            Option(popup,17,delegate{Request("blockCommand",b.Id,0,0,0,"cut");},canChange);
            Option(popup,21,delegate{Request("blockCommand",b.Id,0,0,0,"cut",true);},canChange);
            Option(popup,18,delegate{Request("blockCommand",b.Id,0,0,0,"disable");},canChange);
            Option(popup,19,delegate{Request("blockCommand",b.Id,0,0,0,"delete");},canChange);
            Option(popup,20,delegate{Request("blockCommand",b.Id,0,0,0,"delete",true);},canChange);
        }else{
            if(Life)return;
            Option(popup,26,delegate{Request("paste","",surface.CursorTime,surface.CursorSegment,0,"");});
            if(!IsBranch && row!=null && row.Path==null){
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
        public TimelineItem Block,Swap,After,Before;
        public string Boundary="";
        public string AtomAnchor {get{return Boundary!=""?Boundary:Before!=null?"<"+Before.Id:After==null?"":After.Id;}}
        public bool LayoutOnly {
            get {
                if(A!=Start || Boundary!="")return false;
                var neighbour=Before??After;
                if(neighbour==null)return true;
                int left=Before!=null?Block.Order:neighbour.Order;
                int right=Before!=null?neighbour.Order:Block.Order;
                if(left>=right)return false;
                // 同一毫秒也有先后顺序。目标轨道中间还有原子时，必须同步重排逻辑树。
                var row=Target.Blocks;
                int lo=0,hi=row.Count;
                while(lo<hi){
                    int mid=(lo+hi)/2;
                    var b=row[mid];
                    if(b.Segment<Block.Segment || (b.Segment==Block.Segment && b.Start<Start))lo=mid+1;
                    else hi=mid;
                }
                for(int i=lo;i<row.Count;i++){
                    var b=row[i];
                    if(b.Segment!=Block.Segment || b.Start!=Start)break;
                    if(b.Diamond && b.Order>left && b.Order<right)return false;
                }
                return true;
            }
        }
        public string Op;
        public long Start,End,Origin,A,Z;
        public int RowShift;
        public long RepeatLimit=-1,RepeatEnd=-1;
        public string LimitHint="";
        public long ExpandedKey=-1,ExpandedEnd;
        public int Level=1,SharedColumn;
        public TimelineDock Dock;
        public bool ShortMove,Parallel,Blocked;
        public bool DiamondMove {get{return Op=="atomMove" || ShortMove;}}
        public double Snap=double.NaN, Down;
        public bool Moved,ToggleOnClick,Invalid,Occupied;
        public double DownY,DownScroll,GrabX,GhostX;
        public TimelineRow Target;
        public string Drop,Ids;
        public long FoldSince=-1,FoldOrigin;
        public bool FoldPending;
        public TimelineItem RulerGap;
        public long At;
        public int Seg;
    }
    Gesture drag;
    internal TimelineItem DraggedOverGap {get{return drag==null?null:drag.RulerGap;}}
    internal bool MovingBlock {get{return drag!=null && drag.Moved && (drag.Op=="atomMove" || drag.Op=="move");}}
    bool ResizingKey {get{return drag!=null && drag.Moved && (drag.Op=="left" || drag.Op=="right") && drag.Block.TimedKey;}}
    internal int CursorSegment {get{return segment;}}
    internal void Feedback(int level){
        if(drag!=null){
            if(drag.Invalid)return;
            if(branchTarget!=null){
                branchTarget.branchInvalid=level==2;
                branchTarget.CursorLayer();
            }
            drag.Level=level;CursorLayer();
        }
    }
    string Handle(TimelineItem b,double x){
        if(b.IsInlineOwner || (host.Grouped(b) && host.Group(b).Any(item=>item.IsBarrier)))return "";
        if(b.Kind=="gap" && !host.CanDragRulerGap(b))return "";
        if(host.ReadOnly || host.Locked(b) || (b.Flags&16)!=0 || host.Waiting)return "";
        if(b.IsWait){
            if(!host.CanAdjustWait(b))return "";
            if(b.Mark=="randomWait" && Math.Abs(x-host.WaitLowX(b))<=5)return "waitLow";
            return Math.Abs(x-b.Right)<=8?(b.Mark=="randomWait"?"waitHigh":"waitSize"):"";
        }
        if(host.Grouped(b))return "move";
        if(b.Diamond){
            if(host.Partial)return "";
            return b.Pair=="" || b.Editable?"atomMove":"";
        }
        if(b.Compact && (b.Kind!="gap" || host.GapRight(b)-b.X<=TimelineHost.MinBlockWidth)){
            if(host.Partial || b.Kind=="gap")return "";
            if(b.Editable && b.Mark!="uncertain" && (b.TimedKey || b.Paths.Count>0))return "move";
            return b.Track>=0?"row":"";
        }
        if(host.Life && !b.Editable && b.Kind!="gap" && b.Mark!="uncertain" &&
           b.Pair=="" && (b.Right-x>7 || b.Retry<0))return "move";
        if(b.Paths.Count>0 && !host.Life && x<Math.Max(b.Right,b.X+58)-9)return "move";
        if(b.Retry>=0)return "retry";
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
        if(host.Partial)return x>b.Right-edge && (b.Flags&64)!=0?"right":"";
        if(x>b.Right-edge)return "right";
        return "move";
    }
    void BeginBlock(TimelineItem b,Point p,int clicks){
        string op=Handle(b,p.X-Offset);
        bool toggle=clicks==1 && Keyboard.Modifiers==ModifierKeys.Control;
        if(toggle && b.IsBarrier){host.ToggleGroup(b);return;}
        if(!toggle)host.Pick(b,clicks,clicks==1 && op=="move" && host.Chosen(b));
        if(clicks!=1 || op=="")return;
        int seg;
        double grabX=b.DrawAsAtom?Math.Max(-TimelineHost.MinBlockWidth/2,Math.Min(TimelineHost.MinBlockWidth/2,p.X-(b.X+Offset+TimelineHost.MinBlockWidth/2))):0;
        drag=new Gesture{Block=b,Op=op,Origin=host.Time(p.X-Offset,out seg),Down=p.X,DownY=p.Y,DownScroll=host.Left,GrabX=grabX,GhostX=b.X+Offset+TimelineHost.MinBlockWidth/2,ToggleOnClick=toggle,Start=b.Start,End=b.End,A=b.Start,Z=b.End};
        if(CaptureMouse()){
            Cursor=b.DrawAsAtom?Cursors.Arrow:op=="row"?Cursors.SizeNS:op=="move"?Cursors.SizeAll:Cursors.SizeWE;
            timer.Start();
        }else drag=null;
    }
    const int FoldDelay=500;
    internal long ExpandedKey {get{return drag==null?-1:drag.ExpandedKey;}}
    void UpdateExpandedKey(Gesture g,Point p){
        bool inside=p.Y>=host.Header && p.Y<ActualHeight && p.X>=Label && p.X<ActualWidth;
        if(g.ExpandedKey>=0){
            double left=host.At(g.ExpandedKey,g.Block.Segment)+Offset;
            double right=host.Project(g.ExpandedEnd,false)+Offset;
            if(inside && p.X>=left && p.X<right)return;
            g.ExpandedKey=-1;
            host.ReindexDrag();
        }
        if(!inside)return;
        double x=p.X-Offset,margin=TimelineHost.CompressionEdgeMs*host.Zoom;
        foreach(var cut in host.ScaleCuts(x-margin,x+margin)){
            if(cut.Gap!=null || x<cut.X-margin || x>=cut.R+margin)continue;
            if(!host.Lanes.Any(lane=>CoversCut(lane,cut,g.Block)))continue;
            g.ExpandedKey=cut.Origin;
            g.ExpandedEnd=cut.Origin+cut.Full;
            break;
        }
        if(g.ExpandedKey>=0)host.ReindexDrag();
    }
    bool CoversCut(List<TimelineItem> lane,TimelineHost.SpanMap cut,TimelineItem atom){
        int i=First(lane,cut.X);
        if(i>=lane.Count)return false;
        var key=lane[i];
        return key!=atom && key.TimedKey && key.Count<=1 && key.Segment==atom.Segment && key.Start<=cut.Origin && key.End>=cut.Origin+cut.Full;
    }
    bool EnterFold(Gesture g,Point p){
        TimelineHost.SpanMap span;
        if(p.X<Label || !host.FoldAt(p.X-Offset,out span,true)){
            g.FoldSince=-1;g.FoldPending=false;
            return false;
        }
        if(g.FoldSince<0 || g.FoldOrigin!=span.Origin){
            g.FoldSince=clock.ElapsedMilliseconds;
            g.FoldOrigin=span.Origin;
        }
        g.FoldPending=clock.ElapsedMilliseconds-g.FoldSince<FoldDelay &&
            host.InFoldMarker(p.X-Offset,span);
        return true;
    }
    const double AtomAlignRadius=4;
    // 拖动菱形已经贴齐目标轨道的中心线。按显示宽度判断交叠，尖端相切仍可吸附。
    TimelineItem OverlappingAtom(Gesture g,double center){
        if(g.Target==null || g.Target.Locked || !host.CanSwapAtom(g.Block))return null;
        const double half=TimelineHost.MinBlockWidth/2;
        double distance=2*half;
        TimelineItem nearest=null;
        var row=g.Target.Blocks;
        for(int i=First(row,center-half);i<row.Count && row[i].X<center+half;i++){
            var b=row[i];
            if(b==g.Block || b.Segment!=g.Block.Segment || !host.CanSwapAtom(b))continue;
            double dx=Math.Abs(center-(b.X+half));
            if(dx<distance){nearest=b;distance=dx;}
        }
        return nearest;
    }
    // 跨轨仅在中心命中容差时共列，保留中心与左右相邻列之间的自由落点。
    bool AtomCell(Gesture g,double center){
        if(!host.Snapping || g.Target==null || g.Target.Locked)return false;
        const double half=TimelineHost.MinBlockWidth/2;
        // 目标轨上的重叠已单独处理。
        int target=host.VisibleRows.IndexOf(g.Target);
        if(target<0)return false;
        for(int pass=0;pass<2;pass++){
            int step=pass==0?-1:1;
            for(int index=target+step;index>=0 && index<host.VisibleRows.Count;index+=step){
                var lane=host.VisibleRows[index];
                if(lane.Path!=null)continue;
                var row=lane.Blocks;
                int i=First(row,center);
                if(i>=row.Count)continue;
                var b=row[i];
                if(b==g.Block || !b.Diamond || b.Segment!=g.Block.Segment || Math.Abs(center-b.X-half)>AtomAlignRadius)continue;
                g.A=g.Z=b.Start;
                g.FoldPending=false;
                g.Parallel=true;
                if(target<index)g.Before=b;
                else g.After=b;
                g.SharedColumn=host.PointColumn(b);
                g.Snap=b.X+half;
                g.GhostX=g.Snap+Offset;
                return true;
            }
        }
        return false;
    }
    TimelineItem AdjacentAtom(Gesture g,double center){
        if(!host.Snapping || g.Target==null || g.Target.Locked)return null;
        var row=g.Target.Blocks;
        const double radius=6;
        // 左、右相邻时写回同一时刻，左右顺序由 Before/After 区分。
        double rightTip=center+TimelineHost.MinBlockWidth/2;
        for(int i=First(row,rightTip);i<row.Count && row[i].X<=rightTip+radius;i++){
            var b=row[i];
            if(b==g.Block || !b.Diamond || b.Segment!=g.Block.Segment || b.X<rightTip)continue;
            g.Before=b;
            return null;
        }
        for(int i=First(row,center-TimelineHost.MinBlockWidth/2-radius);i<row.Count && row[i].X<center;i++){
            var b=row[i];
            if(b!=g.Block && b.Diamond && b.Segment==g.Block.Segment &&
                center>=b.Right && center<=b.Right+TimelineHost.MinBlockWidth/2+radius){
                if(i+1<row.Count && row[i+1]!=g.Block && row[i+1].Diamond && center>=row[i+1].X+TimelineHost.MinBlockWidth/2)
                    return null;
                return b;
            }
        }
        // 同一时刻共列的原子可能单独对齐过，按各轨实际右尖查找，不能只查刻度代表。
        double edge=center-TimelineHost.MinBlockWidth/2;
        TimelineItem best=null;
        foreach(var lane in host.VisibleRows){
            if(lane==g.Target || lane.Path!=null)continue;
            var blocks=lane.Blocks;
            for(int i=First(blocks,edge-radius);i<blocks.Count;i++){
                var b=blocks[i];
                if(b.Right>center)break;
                if(b==g.Block || !b.Diamond || b.Segment!=g.Block.Segment || Math.Abs(b.Right-edge)>radius)continue;
                if(best==null || Math.Abs(b.Right-edge)<Math.Abs(best.Right-edge) ||
                    (b.Right==best.Right && b.Order>best.Order))best=b;
            }
        }
        if(best==null)return null;
        for(int j=First(row,best.X);j<row.Count && row[j].Start<=best.Start;j++){
            var item=row[j];
            if(item==g.Block || item.Segment!=best.Segment)continue;
            if(item.Start<best.Start && best.Start<item.End)return null;
            if(item.Diamond && item.Start==best.Start && item.X>=best.Right)return null;
        }
        return best;
    }
    TimelineDock Neighbour(TimelineItem b,int side){
        // 同轨连续短按键可能已被前一颗顺延。沿用整排的起点，避免松手后退回时间刻度。
        var row=b.AutoRow.Blocks;
        int i=First(row,b.X+TimelineHost.MinBlockWidth/2);
        while(i>=0 && i<row.Count && row[i]==b){
            if(b.Dock.Columns!=0 && Math.Abs(host.At(b.Dock.Anchor,b.Segment)+
                b.Dock.Columns*TimelineHost.MinBlockWidth-b.X)<.001)
                return new TimelineDock(b.Dock.Anchor,b.Dock.Columns+side);
            if(i==0 || Math.Abs(host.At(b.Start,b.Segment)-b.X)<.001)break;
            var prev=row[i-1];
            if(prev==drag.Block || !prev.DrawAsAtom || prev.Segment!=b.Segment || Math.Abs(prev.Right-b.X)>.001)break;
            b=prev;i--;side++;
        }
        int col=b.Diamond?host.PointColumn(b):Math.Max(0,b.AtomColumn-1);
        return new TimelineDock(b.Start,col+side);
    }
    static bool SharedKeyEdge(List<TimelineItem> blocks,int i){
        if(i<0 || i+1>=blocks.Count)return false;
        var a=blocks[i];var b=blocks[i+1];
        return a.TimedKey && b.TimedKey && a.Segment==b.Segment && a.End==b.Start && Math.Abs(a.Right-b.X)<.001;
    }
    // 菱形共列或紧靠时，短按键按真实起止时间排列，原子使用相邻显示列。
    bool SnapKeyAndAtom(Gesture g,double center){
        if(!host.Snapping || g.Target==null || g.Target.Locked)return false;
        const double half=TimelineHost.MinBlockWidth/2, radius=6;
        long duration=g.End-g.Start;
        for(int pass=0;pass<2;pass++){
            double distance=double.MaxValue;
            bool matchedKind=false;
            foreach(var row in host.VisibleRows){
                bool same=row==g.Target;
                if(same!=(pass==0))continue;
                var blocks=row.Blocks;
                for(int i=First(blocks,center-half-radius);i<blocks.Count;i++){
                    var b=blocks[i];
                    if(b.X>center+half+radius)break;
                    if(b==g.Block || !b.DrawAsAtom || b.Segment!=g.Block.Segment)continue;
                    // 缩小时相邻按键也会变成菱形，交界处优先按共用时刻处理。
                    if(!same && b.TimedKey &&
                       (SharedKeyEdge(blocks,i-1) || SharedKeyEdge(blocks,i)))continue;
                    bool pointPair=!g.ShortMove && b.Diamond;
                    double dx=center-b.X-half;
                    double right=Math.Abs(center-b.Right-half);
                    double left=Math.Abs(center+half-b.X);
                    bool sameKind=b.Diamond==g.Block.Diamond;
                    if(!same && Math.Abs(dx)<=AtomAlignRadius &&
                        (Math.Abs(dx)<distance || (Math.Abs(dx)==distance && sameKind && !matchedKind))){
                        matchedKind=sameKind;
                        distance=Math.Abs(dx);
                        g.A=b.Start;g.Snap=b.X;
                        int column=b.Diamond?host.PointColumn(b):Math.Max(0,b.AtomColumn-1);
                        g.SharedColumn=g.ShortMove?column+1:column;
                        g.Dock=b.Diamond?b.Dock:Neighbour(b,0);
                    }else if(!pointPair && right<distance && (right<=radius || (same && center>=b.Right && center<=b.Right+half))){
                        matchedKind=sameKind;distance=right;
                        g.A=b.End;g.Snap=b.Right;
                        g.SharedColumn=b.Diamond?host.PointColumn(b)+2:0;
                        g.Dock=b.Diamond?default(TimelineDock):Neighbour(b,1);
                    }else if(left<=radius && left<distance && b.Start>=duration && b.X>=TimelineHost.MinBlockWidth){
                        matchedKind=sameKind;distance=left;
                        g.Snap=b.X-TimelineHost.MinBlockWidth;
                        // 左邻列用当前刻度反算，不能通过在目标前插入全局列来挤动目标。
                        // 首轨按左尖定位，下方轨道的原子按中心定位，与自由移动一致。
                        double reference=g.Snap+(pointPair && g.Target!=host.VisibleRows[0]?half:0);
                        g.A=g.ShortMove?b.Start-duration:Math.Max(0,(long)Math.Round(host.Inverse(reference)));
                        g.SharedColumn=0;
                        g.Dock=g.ShortMove?Neighbour(b,-1):default(TimelineDock);
                    }
                }
            }
            if(distance<double.MaxValue){
                g.GhostX=g.Snap+Offset+half;
                g.FoldPending=false;
                return true;
            }
        }
        return false;
    }
    bool MovedEnd(TimelineItem item,long start,out long end){
        end=start+(item.End-item.Start);
        return item.Count<=1 || !item.TimedKey || host.TryRepeatEnd(item,start,item.Hold,item.Pause,out end);
    }
    // 同刻原子已检查过中心和相邻列。不能再用同一条按键边界或刻度把原子吸回去。
    bool CoincidesWithAtom(Gesture g,SnapMatch match){
        foreach(var row in host.VisibleRows){
            if(row==g.Target || row.Path!=null)continue;
            var blocks=row.Blocks;
            int i=First(blocks,match.Line);
            if(i==blocks.Count)continue;
            var b=blocks[i];
            if(b!=g.Block && b.Diamond && b.Segment==g.Block.Segment && b.Start==match.Time &&
                Math.Abs(b.X+TimelineHost.MinBlockWidth/2-match.Line)<.001)return true;
        }
        return false;
    }
    bool SnapMovingBlock(Gesture g,double left,double width,int lane,out long start){
        start=0;
        if(g.Block.TimedKey){
            // 连点的内部松开也可吸附随机或变量间隔的左界。命中后下一次按下从右界开始。
            var key=g.Block;
            long period=key.Hold+key.Pause;
            if(host.Snapping && key.Count>1 && period>0){
                double best=host.Zoom<1?AtomAlignRadius:6;
                double origin=host.Inverse(left);
                foreach(var gap in host.Gaps){
                    if(gap.Segment!=key.Segment || !gap.IsBlockedGap)continue;
                    long n=(long)Math.Round((double)(gap.Start-origin-key.Hold)/period);
                    if(n<0 || n>=key.Count-1)continue;
                    long candidate=gap.Start-key.Hold-n*period;
                    if(candidate<0 || host.SegmentAt(candidate)!=key.Segment)continue;
                    double distance=Math.Abs(host.At(candidate,key.Segment)-left);
                    if(distance>best)continue;
                    start=candidate;best=distance;g.Snap=host.At(gap.Start,key.Segment);
                }
                if(!double.IsNaN(g.Snap))return true;
            }
            var edge=FindGapBoundary(left,width,g.Block.Segment,true);
            if(!double.IsNaN(edge.Line)){
                long at=edge.Time-(edge.Source==2?g.End-g.Start:0);
                if(at>=0 && host.SegmentAt(at)==g.Block.Segment){
                    start=at;
                    g.Snap=edge.Line;
                    if(g.DiamondMove){
                        g.GhostX=edge.Line+Offset+(1-edge.Source)*width/2;
                        g.FoldPending=false;
                    }
                    return true;
                }
            }
        }
        var match=FindSnap(left,width,g.Block.Segment,lane,true,g.DiamondMove);
        if(double.IsNaN(match.Line))return false;
        if(g.Op=="atomMove" && (match.Block==null || !match.Block.Diamond) && CoincidesWithAtom(g,match))return false;
        long duration=g.End-g.Start;
        if(match.Block!=null){
            if(g.Op=="atomMove" && match.Block.TimedKey && match.Target!=1)
                g.Boundary="dock~"+match.Block.Id+"~"+(match.Source+1);
            if(g.Block.TimedKey && match.Block.Diamond && match.Source!=1)
                g.Boundary="dock~"+match.Block.Id+"~"+(match.Target+1);
        }
        if(g.DiamondMove){
            // 原子以吸附时刻回写，短按键按所选端点回推起点，均不把图形宽度计入时长。
            start=match.Time-(match.Source==2?duration:match.Source==1?duration/2:0);
            if(start<0 || host.SegmentAt(start)!=g.Block.Segment)return false;
            var target=match.Block;
            var dock=new TimelineDock(match.Time,0);
            if(target!=null && target.TimedKey && target.Compact && match.Target!=1){
                dock=Neighbour(target,match.Target/2);
                dock.Alignment=match.Source+1;
            }else if(target!=null && target.DrawAsAtom){
                dock=target.Diamond?new TimelineDock(target.Start,host.PointColumn(target)):Neighbour(target,0);
                if(target.Dock.Alignment!=0)dock=target.Dock;
                int halves=match.Target-match.Source-(dock.Alignment==0?0:dock.Alignment-1);
                dock.Columns+=(int)Math.Ceiling(halves/2.0);
                dock.Alignment=1+(halves%2==0?0:1);
            }else{
                if(target!=null && target.TimedKey && match.Target==2)dock=new TimelineDock(target.Start,1);
                dock.Alignment=match.Source+1;
            }
            g.Dock=dock;
            g.GhostX=match.Line+Offset+(1-match.Source)*width/2;
            g.FoldPending=false;
        }else{
            int s;
            start=host.Time(match.Line-match.Source*width/2,out s);
            if(match.Block!=null && match.Block.Diamond){
                start=match.Time-match.Source*duration/2;
                if(start<0)return false;
                s=host.SegmentAt(start);
            }else if(match.Source==2 && width>TimelineHost.MinBlockWidth){
                if(match.Time<duration)return false;
                start=match.Time-duration;
                s=host.SegmentAt(start);
            }
            if(s!=g.Block.Segment)return false;
        }
        g.Snap=match.Line;
        return true;
    }
    void PreviewDiamond(Gesture g){
        bool valid=MovedEnd(g.Block,g.A,out g.Z);
        g.Occupied=false;
        if(g.Target!=null){
            var row=g.Target.Blocks;
            for(int i=First(row,host.Project(g.A,false));i<row.Count && row[i].Start<=g.Z;i++){
                var b=row[i];
                if(b==g.Block || b.Segment!=g.Block.Segment)continue;
                if(b.Start<g.Z && g.A<b.End){g.Occupied=true;break;}
            }
        }

        if(g.Blocked)host.ClearMessage();
        g.Blocked=!valid || host.InBlockedGap(g.A,g.Block.Segment) || (g.ShortMove && host.InBlockedGap(g.Z,g.Block.Segment));
        if(!g.ShortMove && !g.Blocked){
            double center=g.GhostX-Offset,half=TimelineHost.MinBlockWidth/2;
            foreach(var barrier in host.Barriers){
                if(barrier.Segment!=g.Block.Segment || center+half<=barrier.X+.001 || center-half>=barrier.Right-.001)continue;
                // 既有原子列允许向外增宽；其余落点不能伸入特殊原子，包括关闭吸附时。
                if((g.A==barrier.Start && (center<barrier.X || barrier.X==0)) ||
                    (g.A==barrier.End && center>barrier.Right))continue;
                g.Occupied=true;break;
            }
        }
        if(g.Occupied || g.Blocked)g.Invalid=true;
        bool unchanged=g.LayoutOnly;
        g.Level=g.Invalid?2:unchanged?0:1;
        if(g.Invalid || unchanged)host.CancelPreview();
        CursorLayer();
        if(g.Invalid){host.Message(InvalidReason(g),2);return;}
        if(!unchanged)host.Edit(g.Block,g.Op,g.A,g.Z,true,g.AtomAnchor);
    }
    void MoveBlock(Point p){
        // Always measure from pointer-down, even after a snap or a rejected landing.
        var g=drag;
        if(g==null)return;
        last=p;
        double dx=Math.Abs(p.X-g.Down),dy=Math.Abs(p.Y-g.DownY);
        if(!g.Moved && Math.Max(dx,dy)<4)return;
        if(!g.Moved && g.ToggleOnClick)host.Pick(g.Block,1,g.Op=="move" && host.Chosen(g.Block));
        host.ClearMessage();
        bool first=!g.Moved;
        g.Moved=true;
        // Keep gap endpoints fixed and use the same scale for hit testing and drawing.
        if(first)g.ShortMove=g.Op=="move" && g.Block.DrawAsAtom && !host.Group(g.Block).Skip(1).Any();
        if(MovingBlock){
            // 只有指针进入标尺上的长间隔，才临时切换该间隔的刻度。
            var gap=p.X<ActualWidth?RulerGapAt(p):null;
            if(gap!=null && (gap.IsBlockedGap || gap.End-gap.Start<=TimelineHost.CompressionLimitMs))gap=null;
            if(g.RulerGap!=gap){
                g.RulerGap=gap;
                host.BuildScale();
                Refresh();
            }else if(first)Refresh();
        }
        // 只有单次长按跟随原子临时展开，连点保持现有映射直到松手。
        if(g.Op=="atomMove")UpdateExpandedKey(g,p);
        if(!MovingBlock)ClearCandidate();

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
        g.Invalid=false;g.Boundary="";
        bool folded=MovingBlock && EnterFold(g,p);
        if(!host.Partial && !host.Life && TransferMove(g,p))return;
        if(RangeMove(g,p.X-g.Down))return;
        if(g.Op=="lead"){
            double line;
            long next=SnapGapTime(Math.Max(g.Start,g.Start+(long)Math.Round((p.X-g.Down)/host.Zoom)),g.Block.Segment,out line);
            g.Snap=line;g.A=g.Start;g.Z=Math.Max(g.Start,next);
            g.Level=1;ProjectResize(g);CursorLayer();
            if(g.Z>g.A && !host.LocalResize)host.Edit(g.Block,"lead",g.A,g.Z,true);
            return;
        }
        if(g.DiamondMove){
            double half=TimelineHost.MinBlockWidth/2;
            g.Target=RowAt(p);
            if(g.Target!=null && g.Target.Path!=null)g.Target=null;
            int targetTrack=g.Target!=null?host.VisibleRows.IndexOf(g.Target):g.Block.Track;
            if(g.Target!=null && g.Target.Locked)g.Invalid=true;
            g.SharedColumn=0;g.Dock=default(TimelineDock);
            g.After=g.Before=null;g.Parallel=false;
            double center=p.X-g.GrabX-Offset;
            g.Snap=double.NaN;
            if(!g.ShortMove){
                g.Swap=OverlappingAtom(g,center);
                if(g.Swap!=null){
                    g.A=g.Z=g.Swap.Start;
                    g.GhostX=g.Swap.X+Offset+half;
                    g.FoldPending=false;g.Level=0;
                    host.CancelPreview();CursorLayer();return;
                }
                g.After=AdjacentAtom(g,center);
                if(g.Before!=null || g.After!=null){
                    var neighbour=g.Before??g.After;
                    g.A=g.Z=neighbour.Start;
                    g.Snap=g.Before!=null?neighbour.X:neighbour.Right;
                    g.GhostX=g.Snap+Offset+(g.Before!=null?-half:half);
                    if(g.Before!=null)g.SharedColumn=host.PointColumn(neighbour);
                    g.FoldPending=false;
                    PreviewDiamond(g);
                    return;
                }
                if(AtomCell(g,center)){
                    PreviewDiamond(g);
                    return;
                }
            }
            bool vertical=dy>dx*2 && dx<4;
            if(!vertical && !g.ShortMove){
                var boundary=FindGapBoundary(center-half,2*half,g.Block.Segment);
                if(!double.IsNaN(boundary.Line)){
                    g.A=boundary.Time;
                    g.Snap=boundary.Line;
                    g.GhostX=g.Snap+Offset+(1-boundary.Source)*half;
                    g.Dock=new TimelineDock(g.A,0,boundary.Source+1);
                    g.FoldPending=false;
                    PreviewDiamond(g);
                    return;
                }
            }
            if(SnapKeyAndAtom(g,center)){
                PreviewDiamond(g);
                return;
            }
            long snapped;
            if(!folded && !vertical && SnapMovingBlock(g,center-half,2*half,targetTrack,out snapped)){
                g.A=snapped;
                PreviewDiamond(g);
                return;
            }
            // 首轨按占位起点定位，其他轨道的独立原子以中心对应实际时刻。
            long t=host.Time(Math.Max(0,center-(g.ShortMove || targetTrack==0?half:0)),out s);
            g.A=folded?pointer:t;
            if(vertical){g.A=g.Start;g.Snap=g.Block.X;}
            g.GhostX=folded?p.X:double.IsNaN(g.Snap)?center+Offset:g.Snap+Offset+half;
            PreviewDiamond(g);
            return;
        }
        // 横向距离只影响时间，跨轨预览和提交始终使用指针所在的轨道。
        g.Target=null;
        int moveTrack=g.Block.Track;
        if(g.Op=="move" && !host.Life && !host.Partial && !host.Group(g.Block).Skip(1).Any()){
            var target=RowAt(p);
            if(target!=null && target.Path==null && target!=g.Block.AutoRow){
                g.Target=target;
                moveTrack=RowIndex(p);
                g.Invalid=target.Locked;
            }
        }
        bool multi=g.Op=="move" && host.Grouped(g.Block);
        if(multi){
            int min=host.Group(g.Block).Min(b=>b.Track);
            g.RowShift=Math.Max(-min,RowIndex(p)-g.Block.Track);
        }
        long delta=pointer-g.Origin;
        bool left=g.Op=="left"||g.Op=="move";
        long edge=left?g.Start:g.End;
        if(g.Op=="left" || g.Op=="right" || g.Op=="gap"){
            // 拖动量始终使用正常缩放比例，指针越过折叠区或原子列时不改变调时速度。
            delta=(long)Math.Round((p.X-g.Down+host.Left-g.DownScroll)/host.Zoom);
        }
        g.Snap=double.NaN;
        if(folded){
            // Keep the grab offset for a whole key. Do not snap proportional positions to ticks.
            delta=g.Op=="move"?pointer-g.Origin:pointer-edge;
        }else if(g.Op=="move" && dy>dx*2)delta=0;
        else if(multi){
            long from=host.Group(g.Block).Min(b=>b.Start),to=host.Group(g.Block).Max(b=>b.End);
            double l,r;
            long a=SnapTime(Math.Max(0,from+delta),g.Block.Segment,-1,out l);
            long z=SnapTime(Math.Max(0,to+delta),g.Block.Segment,-1,out r);
            if(!double.IsNaN(l) && (double.IsNaN(r)||Math.Abs(a-from-delta)<=Math.Abs(z-to-delta))){
                delta=a-from;g.Snap=l;
            }else if(!double.IsNaN(r)){delta=z-to;g.Snap=r;}
            g.Boundary="";
        }
        else if(g.Op=="move"){
            long start=Math.Max(0,g.Start+delta),snapped;
            double x=host.At(start,g.Block.Segment);
            double width=g.Block.DrawAsAtom?TimelineHost.MinBlockWidth:
                Math.Max(TimelineHost.MinBlockWidth,host.Project(start+(g.End-g.Start),false)-x);
            delta=(SnapMovingBlock(g,x,width,moveTrack,out snapped)?snapped:start)-g.Start;
        }
        else {
            long unsnapped=delta;
            delta=(g.Op=="gap"?SnapGapTime(Math.Max(0,edge+delta),g.Block.Segment,out g.Snap):SnapTime(Math.Max(0,edge+delta),g.Block.Segment,g.Block.Track,out g.Snap))-edge;
            // 刻度或光标恰好在原边缘时，已开始的调时拖动不应又吸回原位。
            if(ResizingKey && g.Boundary=="" && dx>=4 && delta==0 && unsnapped!=0){
                delta=unsnapped;
                g.Snap=double.NaN;
            }
        }
        if(g.Op=="move")delta=Math.Max(-host.Group(g.Block).Min(b=>b.Start),delta);
        g.A=left?Math.Max(0,g.Start+delta):g.Start;
        g.Z=g.Op=="left"?g.End:Math.Max(0,g.End+delta);
        if(g.Op=="left"){
            g.LimitHint="";
            if(g.Start+delta<=0)g.LimitHint=host.EditWord(5);
            else if(g.A>=g.Z)g.LimitHint=host.EditWord(6)+"  0 ms";
            g.A=Math.Min(g.A,g.Z);
        }
        else g.Z=Math.Max(g.A,g.Z);
        if(ResizingKey && g.Block.Count>1){
            // 一次连点的最小变化可能超过鼠标拖过的距离。越过拖动阈值后至少调整一档。
            long span=g.Z-g.A,original=g.End-g.Start;
            if(dx>=4 && span!=original && RepeatSpan(g)==original){
                long unit=Math.Max(g.Block.Hold,g.Block.Pause);
                if(unit>0){
                    long step=(long)Math.Round((double)original/unit,MidpointRounding.AwayFromZero);
                    long next=original+(span>original?step:-step);
                    if(left)g.A=Math.Max(0,g.End-next);
                    else g.Z=g.Start+next;
                }
            }
            if(g.RepeatLimit<0)g.RepeatLimit=left?host.RepeatLeftLimit(g.Block):long.MaxValue-g.Start;
            if(left && (RepeatSpan(g)>g.RepeatLimit || g.Z-g.A>=g.RepeatLimit))
                g.LimitHint=g.RepeatLimit<g.End?host.EditWord(2):host.EditWord(5);
            long lo=0,hi=Math.Min(g.Z-g.A,g.RepeatLimit),requested=hi;
            while(true){
                if(left)g.A=g.End-requested;
                else g.Z=g.Start+requested;
                long actual=RepeatSpan(g);
                if(actual<=g.RepeatLimit){
                    if(requested==hi){
                        if(actual!=span)g.Snap=double.NaN;
                        if(actual==original){g.A=g.Start;g.Z=g.End;}
                        break;
                    }
                    lo=requested;
                }else hi=requested-1;
                requested=lo+(hi-lo+1)/2;
            }
        }
        if(host.Partial && ResizingKey){
            if(left){
                if(g.RepeatLimit<0)g.RepeatLimit=host.RepeatLeftLimit(g.Block);
                long min=Math.Max(0,g.Z-g.RepeatLimit);
                if(g.A<min)g.LimitHint=host.EditWord(2);
                g.A=Math.Max(min,Math.Min(g.A,g.Z-1));
            }
            else g.Z=Math.Max(g.A+1,g.Z);
        }
        if(g.Block.TimedKey && ResizingKey){
            if(g.Blocked)host.ClearMessage();
            g.Blocked=host.InBlockedGap(g.A,g.Block.Segment) || host.InvalidEnd(g.Block,g.Z,out g.RepeatEnd);
            if(g.Blocked){
                g.Invalid=true;
                host.CancelPreview();
            }
        }
        if(g.Op=="move"){
            if(g.Blocked)host.ClearMessage();
            g.Occupied=false;g.Blocked=false;
            var ends=new Dictionary<int,long>();
            foreach(var item in host.Group(g.Block).OrderBy(b=>b.Start)){
                int lane=g.Target==null?item.Track+g.RowShift:moveTrack;
                long a=item.Start+delta,z;
                if(!MovedEnd(item,a,out z))g.Blocked=true;
                if(item==g.Block)g.Z=z;
                long previous;
                if(ends.TryGetValue(lane,out previous) && previous>a)g.Occupied=true;
                ends[lane]=z;
                if(host.InBlockedGap(a,item.Segment)||host.InBlockedGap(z,item.Segment))g.Blocked=true;
                if(lane<0 || host.Locked(item)){g.Invalid=true;break;}
                if(lane>=host.VisibleRows.Count)continue;
                var row=host.VisibleRows[lane];
                if(row.Locked || row.Path!=null){g.Invalid=true;break;}
                if(row.Blocks.Any(other=>other!=item && !host.Chosen(other) && other.Segment==item.Segment &&
                    a<other.End && other.Start<z))g.Occupied=true;
            }
            if(g.Occupied || g.Blocked)g.Invalid=true;
            // 落到锁定轨道时也要取消上一个合法落点的预览，避免迟到的响应清空提示。
            if(g.Invalid)host.CancelPreview();
        }
        if(!g.Invalid && g.Op=="gap")ProjectResize(g);
        g.Level=g.Invalid?2:1;
        if(g.Block.Kind=="gap" && (!host.LocalResize || first))Refresh();
        else CursorLayer();
        if(g.Invalid){host.Message(InvalidReason(g),2);return;}
        if(ResizingKey || (host.LocalResize && g.Op=="gap"))return;
        if(g.Target!=null && g.A==g.Start)return;
        if(!host.Life && g.Block.Paths.Count>0 && g.Op=="move")host.Transfer(g.Block.Id,g.A,g.Block.Segment,"path~",true);
        else host.Edit(g.Block,g.Op,g.A,g.Z,true,g.Boundary);
    }
    // 与 _TLPlan 相同，分别按毫秒取整，末次点击不计间隔。提交原始跨度以免二次取整。
    static long RepeatValue(Gesture g,long value){
        return g.Block.RepeatValue(g.Z-g.A,value);
    }
    static long RepeatSpan(Gesture g){
        var b=g.Block;
        return RepeatValue(g,b.RatioHold)*b.Count+RepeatValue(g,b.RatioPause)*(b.Count-1);
    }
    void DrawKeyResize(DrawingContext dc,Gesture g){
        DrawDuration(dc,g.Block,g.Block.Count>1 && g.RepeatEnd>=0?g.RepeatEnd:g.Z);
    }
    void DrawDuration(DrawingContext dc,TimelineItem b,long end){
        if(b.Compact)return;
        double y=host.Header+b.Track*Row-host.TopOffset;
        if(y<host.Header)return;
        var rect=new Rect(b.X+Offset,y+2,Math.Max(0,b.Right-b.X),Row-4);
        dc.DrawRoundedRectangle(ColorFor(b),new Pen(accent,1),rect,3,3);
        var preview=b.PreviewCopy();
        preview.End=end;
        DrawKeyFace(dc,preview,rect,Math.Max(Label,rect.Left));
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
        Brush brush=g.Level==0?Brushes.SeaGreen:g.Level==1?Brushes.DarkOrange:Brushes.Firebrick;
        if(MovingBlock && g.Level!=2 && g.Swap==null)brush=ColorFor(g.Block);
        if(g.Swap!=null){
            var other=g.Swap;
            // 同时预览目标原子回到原位置。
            double cy=host.Header+(g.Block.Track+.5)*Row-host.TopOffset;
            double half=TimelineHost.MinBlockWidth/2,ry=Math.Min(half,(Row-2)/2);
            double cx=g.Block.X+Offset+half;
            dc.DrawGeometry(ColorFor(other),new Pen(brush,2),DiamondGeometry(cx,cy,half,ry));
            DrawDiamondIcon(dc,cx,cy,other);
        }
        if(!double.IsNaN(g.Snap))dc.DrawLine(new Pen(brush,1),new Point(g.Snap+Offset,0),new Point(g.Snap+Offset,ActualHeight));
        if(ResizingKey){DrawKeyResize(dc,g);return;}
        if(g.DiamondMove){
            var b=g.Block;
            int track=g.Swap!=null?g.Swap.Track:g.Target==null?b.Track:host.VisibleRows.IndexOf(g.Target);
            double y=host.Header+track*Row-host.TopOffset;
            if(y>=host.Header){
                double half=TimelineHost.MinBlockWidth/2,ry=Math.Min(half,(Row-2)/2);
                double cx=g.GhostX;
                var ghost=DiamondGeometry(cx,y+Row/2,half,ry);
                dc.DrawGeometry(g.Level==2?brush:ColorFor(b),new Pen(brush,2),ghost);
                DrawDiamondIcon(dc,cx,y+Row/2,b);
            }
            return;
        }
        // 参数预览使用自身单位，不能把超时上限或重试间隔画成确定的结束时间。
        if(g.Op=="retry" || g.Block.IsWait){
            var item=g.Block;
            double x0=Math.Max(Label,Math.Min(ActualWidth-1,last.X));
            double y0=host.Header+item.Track*Row-host.TopOffset;
            dc.DrawLine(new Pen(brush,2),new Point(x0,y0+2),new Point(x0,y0+Row-2));
            return;
        }
        foreach(var b in host.Group(g.Block)){
            long a=g.Op=="move"?b.Start+g.A-g.Start:g.A;
            long z=g.Z;
            if(g.Op=="move")MovedEnd(b,a,out z);
            bool isRand=b.Mark=="random" || b.Mark=="randvar";
            long lo=b.Low,hi=b.High;
            if(isRand){
                lo=g.Op=="lower"?g.Z:(b.LowVar && g.Op=="upper"?Math.Min(b.Low,g.Z):b.Low);
                hi=g.Op=="upper"?g.Z:Math.Max(b.High,lo);
                a=b.Start;z=b.Start+hi;
            }
            if(b.Paths.Count>0 && g.Op!="move")z=b.Start+g.Z;
            double x=host.At(a,b.Segment)+Offset,r=host.Project(z,false)+Offset;
            int track=g.Target==null?b.Track+g.RowShift:host.VisibleRows.IndexOf(g.Target);
            double y=b.Kind=="gap"?0:host.Header+track*Row-host.TopOffset;
            if(b.Kind!="gap" && y<host.Header)continue;
            if(g.Op=="move" && b.DrawAsAtom){
                double half=TimelineHost.MinBlockWidth/2;
                dc.DrawGeometry(brush,new Pen(brush,1),DiamondGeometry(x+half,y+Row/2,half,(Row-2)/2));
                DrawDiamondIcon(dc,x+half,y+Row/2,b);
                continue;
            }
            double width=Math.Max(TimelineHost.MinBlockWidth,r-x);
            var rect=b.Kind=="gap"?new Rect(x,0,width,TimelineHost.TickHeight):new Rect(x,y+2,width,Row-4);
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
            }else if(b.TimedKey){
                if(g.Op=="move" && !g.Invalid)DrawRepeatPauses(dc,b,rect,a,z);
                DrawKeyFace(dc,b,rect,Math.Max(Label,x),a,z);
            }
            else CommandFace(dc,rect,b.IconKey,b.Label);
        }
    }
    string InvalidReason(Gesture g){
        if(g.Blocked && (host.InBarrier(g.A,g.Block.Segment) || host.InBarrier(g.Z,g.Block.Segment)))return host.T(3);
        if(g.Blocked)return g.Block.TimedKey?host.EditWord(4):host.T(2);
        if(g.FoldPending)return host.T(6);
        if(g.Target!=null && g.Target.Locked)return host.T(44);
        if(g.Occupied)return host.T(3);
        if(g.DiamondMove && g.Drop==null)return host.T(2);
        return host.EditWord(3);
    }
    static bool ShiftPressed { get {return (Keyboard.Modifiers&ModifierKeys.Shift)!=0;} }
    void FinishBlock(){
        var g=drag;
        bool shift=ShiftPressed;
        Stop();
        if(g==null)return;
        if(!g.Moved){if(g.ToggleOnClick)host.ToggleGroup(g.Block);return;}
        if(g.Invalid || g.FoldPending){host.Message(InvalidReason(g),2);return;}
        bool collapse=shift && (g.Op=="move" || (g.Op=="right" && g.Z<g.End));
        if(g.Drop!=null){host.Transfer(g.Ids,g.At,g.Seg,g.Drop,false,collapse);return;}
        if(g.Swap!=null){host.SwapBlocks(g.Block,g.Swap);return;}
        if(g.DiamondMove){
            int column=g.After!=null && !g.Parallel?host.PointColumn(g.After)+1:g.SharedColumn;
            if(g.LayoutOnly){
                if(g.Target!=null)host.Relocate(g.Block,g.Target,column,g.Dock);
                return;
            }
            if(g.Target!=null)host.DropOn(g.Target,g.Block.Id,column,g.Dock);
            host.Edit(g.Block,g.Op,g.A,g.Z,false,g.AtomAnchor,collapse);
            return;
        }
        if(g.RowShift!=0 && host.Grouped(g.Block)){
            host.PlaceGroup(g.Block,g.RowShift,g.A==g.Start);
            if(g.A==g.Start)return;
        }
        if(g.Target!=null && (g.Op=="row" || g.A==g.Start)){
            host.Relocate(g.Block,g.Target);return;
        }
        if(!host.Life && g.Op=="move" && g.Block.Paths.Count>0){
            host.Transfer(g.Block.Id,g.A,g.Block.Segment,"path~",false,collapse);
            return;
        }
        if(g.Block.IsWait){
            if(g.Z!=g.Block.WaitValue(g.Op))host.Edit(g.Block,g.Op,g.A,g.Z,false);
            return;
        }
        if(g.Block.Mark=="random" || g.Block.Mark=="randvar" || g.Block.Mark=="uncertain" || g.Block.Paths.Count>0){host.Edit(g.Block,g.Op,g.A,g.Z,false,"",collapse);return;}
        if(g.Target!=null)host.DropOn(g.Target,g.Block.Id);
        if(g.A!=g.Start || g.Z!=g.End || g.Boundary!="")
            host.Edit(g.Block,g.Op,g.A,g.Z,false,g.Boundary,collapse);
    }
    // 只绘制可见的固定间隔。每段随机或变量等待替代一次停顿，右界是下一次按下的起点。
    void DrawRepeatPauses(DrawingContext dc,TimelineItem b,Rect rect,long start,long end){
        long period=b.Hold+b.Pause;
        if(b.Count<=1 || period<=0)return;
        long origin=start,first=0;
        int segment;
        long visible=host.Time(host.Left,out segment);
        dc.PushOpacity(.6);
        for(int i=host.FirstRulerGap(host.At(start,b.Segment));;i++){
            var gap=i<host.Gaps.Count?host.Gaps[i]:null;
            long limit=b.Count-1;
            if(gap!=null && gap.Start<end){
                if(gap.Segment!=b.Segment || gap.End<=start || !gap.IsBlockedGap)continue;
                long elapsed=gap.Start-origin-b.Hold;
                if(elapsed<0 || elapsed%period!=0 || elapsed/period>=limit)continue;
                limit=elapsed/period;
            }else gap=null;
            long k=Math.Max(first,(visible-origin)/period);
            while(k<limit){
                double x=host.At(origin+period*k+b.Hold,b.Segment)+Offset;
                if(x>ActualWidth)break;
                double right=host.Project(origin+period*(k+1),false)+Offset;
                dc.DrawRectangle(host.Background,null,new Rect(x,rect.Y,Math.Max(1,right-x),rect.Height));
                k=Math.Max(k+1,(long)((host.Inverse(x-Offset+1)-origin-b.Hold)/period));
            }
            if(gap==null)break;
            double left=host.At(gap.Start,b.Segment)+Offset;
            if(left>ActualWidth)break;
            double edge=host.Project(gap.End,false)+Offset;
            dc.DrawRectangle(host.Background,null,new Rect(left,rect.Y,Math.Max(1,edge-left),rect.Height));
            origin+=gap.End-gap.Start-b.Pause;
            first=limit+1;
        }
        dc.Pop();
    }
    void DrawSegments(DrawingContext dc,TimelineItem b,Rect rect,bool selected){
        if(!selected)DrawRepeatPauses(dc,b,rect,b.Start,b.End);
        if(selected && !host.Grouped(b) && b.Editable && !b.IsBarrier && !b.Compact){
            dc.DrawRectangle(Brushes.White,null,new Rect(b.Right+Offset-4,rect.Y+4,3,rect.Height-8));
        }
    }
}
