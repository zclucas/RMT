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
    readonly CheckBox keep = new CheckBox(), snap = new CheckBox();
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
    internal bool Snapping {get{return snap.IsChecked==true && (Keyboard.Modifiers&ModifierKeys.Shift)==0;}}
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
        int i=0;
        foreach(var box in new[]{keep,snap}){
            box.Content=EditWord(i);
            box.IsChecked=h[35+i]=="1";
            box.VerticalAlignment=VerticalAlignment.Center;
            box.Margin=new Thickness(3,0,7,0);
            box.SetResourceReference(Control.ForegroundProperty,"TextMain");
            box.Click+=delegate{Request("prefs","",snap.IsChecked==true?1:0,0,0,"");};
            group.Children.Add(box);
            i++;
        }
    }
    internal void ToggleGroup(TimelineItem b){
        if(!b.Editable || b.Kind=="gap")return;
        if(Selected!=null && Selected.Editable && Selected.Kind!="gap")groupSelection.Add(Selected.Id);
        if(!groupSelection.Add(b.Id))groupSelection.Remove(b.Id);
        Selected=groupSelection.Count==0?null:byId[groupSelection.First()];
        PublishSelection();
    }
    internal void Message(string text,int level){
        status.Foreground=level==2?Brushes.IndianRed:level==1?Brushes.DarkOrange:Brushes.SeaGreen;
        status.Text=text;status.ToolTip=text;
    }
    internal void CancelPreview(){
        pending=0;deferred=null;retry.Stop();
        status.ClearValue(TextBlock.ForegroundProperty);
    }
    void Result(string value){
        var f=value.Split('|');
        if(f.Length!=4||f[0]!=Revision)return;
        long seq=long.Parse(f[1]);
        if(seq!=pending || deferred!=null)return;
        int level=int.Parse(f[2]);
        string msg=Decode(f[3]);
        if(seq==0 && level==2){dropRow=null;dropId=null;}
        if(seq==0 && msg==EditWord(4) && conflict!=null){
            var b=conflict;
            var menu=new ContextMenu();
            Option(menu,9,delegate{Request("union",b.Id,conflictStart,conflictEnd,0,"");});
            menu.IsOpen=true;
        }
        surface.Feedback(level);
        Message((level==0?"✓ "+EditWord(10):level==1?"⚠ "+EditWord(30):"×")+"   "+msg,level);
    }
    void Request(string op,string ids,long a,long z,long seq,string input){
        if(Waiting || (Partial && op!="left" && op!="right"))return;
        if(Recording||Debugging)return;
        if(ReadOnly && op!="navigate" && op!="view" && op!="refresh" && op!="basis" && op!="prefs")return;
        if(seq==0 && op!="prefs" && op!="copy" && op!="picker")Waiting=true;
        bool preserve=keep.IsChecked==true;
        if(op!="prefs" && op!="picker"){
            if((Keyboard.Modifiers&ModifierKeys.Alt)!=0)preserve=!preserve;
            if(op=="delete" && (Keyboard.Modifiers&ModifierKeys.Shift)!=0)preserve=false;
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
    internal void Edit(TimelineItem b,string op,long a,long z,bool preview){
        if(preview && pending!=0 && watch.ElapsedMilliseconds-lastPreview<60){
            deferred=delegate{Edit(b,op,a,z,true);};
            retry.Start();
            return;
        }
        deferred=null;retry.Stop();
        if(preview)lastPreview=watch.ElapsedMilliseconds;
        string ids=b.Id;
        if(op=="move"||op=="delete"||op=="cut"||op=="copy")ids=string.Join("+",Group(b).Select(x=>x.Id));
        conflict=ids==b.Id && b.Count==1 && (op=="move"||op=="left"||op=="right")?b:null;
        conflictStart=a;conflictEnd=z;
        Request(op,ids,a,z,preview?++ticket:0,"");
    }
    void Prompt(string title,string value,Action<string> done){
        accept=done;
        status.Margin=new Thickness(275,0,0,0);status.Text=title;
        entry.LostKeyboardFocus-=EndPrompt;
        entry.LostKeyboardFocus+=EndPrompt;
        entry.ToolTip=title;entry.Text=value;entry.Width=260;
        entry.Visibility=Visibility.Visible;entry.Focus();entry.SelectAll();
    }
    void EndPrompt(object sender,KeyboardFocusChangedEventArgs e){
        status.Margin=new Thickness(8,0,6,0);
        surface.Refresh();
    }
    void Number(string title,long value,Action<long> done){
        Prompt(title,value.ToString(),delegate(string text){
            long n;
            if(long.TryParse(text,out n)&&n>=0&&n<=long.MaxValue/4)done(n);
            else Message(EditWord(3),2);
        });
    }
    void Option(ContextMenu menu,int word,Action run){
        var item=new MenuItem{Header=EditWord(word)};
        string rev=Revision;
        item.Click+=delegate{
            Dispatcher.BeginInvoke(new Action(delegate{if(rev==Revision && IsVisible)run();}));
        };
        menu.Items.Add(item);
    }
    internal void Shortcut(string key){
        if(!surface.IsKeyboardFocused || surface.IsMouseCaptured || Waiting || Partial || Recording || Debugging)return;
        if(key=="Delete" && Selected!=null && Locked(Selected)){Message(T(44),2);return;}
        if(key=="^c" && surface.HasRange)RangeAction("clip");
        else if(key=="^v")Request("paste","",surface.CursorTime,surface.CursorSegment,0,"");
        else if(key=="^z"||key=="^y")Request(key=="^z"?"undo":"redo","",0,0,0,"");
        else if(Selected!=null && (key=="^c" || (Selected.Editable && Selected.Kind!="gap")))
            Edit(Selected,key=="Delete"?"delete":"copy",0,0,false);
    }
    internal void Actions(TimelineItem b){
        var popup=new ContextMenu();
        DebugMenu(popup,b);
        if(Debugging){popup.IsOpen=true;return;}
        if(!ReadOnly){
            RecordMenu(popup);
            SignalMenu(popup,b);
            BatchMenu(popup,b);
        }else if(b==null){
            Option(popup,27,Fit);
            popup.IsOpen=true;
            return;
        }
        if(b==null){
            foreach(int i in new[]{23,24,25}){
                int word=i;
                Option(popup,i,delegate{
                    Prompt(EditWord(word),word==24?"100":"",delegate(string text){
                        Request(word==23?"add":word==24?"wait":"comment","",surface.CursorTime,surface.CursorSegment,0,text);
                    });
                });
            }
            Option(popup,26,delegate{Request("paste","",surface.CursorTime,surface.CursorSegment,0,"");});
            Option(popup,27,Fit);
        }else{
            PathMenu(popup,b);
            if(!Locked(b) && !ReadOnly)Option(popup,(b.Flags&2)!=0?33:12,delegate{Pick(b,2);});
            if(b.Editable && b.Kind!="gap" && b.Count==1)
                Entry(popup,T(45),delegate{Sample(b);});
            if(Locked(b))Option(popup,16,delegate{Edit(b,"copy",0,0,false);});
            var locate=new MenuItem{Header=Word(2)+" → "+b.Start+" ms"};
            locate.Click+=delegate{surface.Seek(b.Start);Pick(b,1);};
            popup.Items.Add(locate);
            var zoom=new MenuItem{Header="⊕  ×2"};
            zoom.Click+=delegate{ZoomBy(2,b.X-Left);Reveal(b.X,b.Track);};
            popup.Items.Add(zoom);
            if(b.Editable && !Locked(b) && b.Mark!="random"){
                bool gap=b.Kind=="gap";
                if(!gap)Option(popup,13,delegate{Number(EditWord(13),b.Start,n=>Edit(b,"left",n,b.End,false));});
                Option(popup,14,delegate{Number(EditWord(14),b.End,n=>Edit(b,gap?"gap":"right",b.Start,n,false));});
                Option(popup,6,delegate{Number(EditWord(6),b.End-b.Start,n=>Edit(b,gap?"gap":"right",b.Start,b.Start+n,false));});
                if(!gap){
                    if(b.Pair==""){
                        Option(popup,15,delegate{Number(EditWord(15),b.Count,n=>Edit(b,"count",b.Start,n,false));});
                        if(b.Count>1){
                            Option(popup,11,delegate{Number(EditWord(11),b.Pause,n=>Edit(b,"pause",b.Start,n,false));});
                            Option(popup,7,delegate{Edit(b,"separate",b.Start,b.End,false);});
                        }
                        var split=new MenuItem{Header=EditWord(21)+" / "+EditWord(22)};
                        split.Click+=delegate{Edit(b,"split",b.Start,b.End,false);};
                        popup.Items.Add(split);
                    }else Option(popup,8,delegate{Edit(b,"merge",b.Start,b.End,false);});
                    if((b.Flags&4)!=0){
                        var combo=new MenuItem{Header=EditWord(31)};
                        foreach(var key in b.Key.Split('⎖'))combo.Items.Add(new MenuItem{Header=key,IsEnabled=false});
                        popup.Items.Add(combo);
                        if(b.Count==1 && b.Kind=="key" && (b.Flags&2)==0)
                            Option(popup,34,delegate{Edit(b,"chord",b.Start,b.End,false);});
                    }
                    Option(popup,16,delegate{Edit(b,"copy",0,0,false);});
                    Option(popup,17,delegate{Edit(b,"cut",0,0,false);});
                    Option(popup,18,delegate{Edit(b,"disable",0,0,false);});
                    Option(popup,19,delegate{Edit(b,"delete",0,0,false);});
                }
            }
        }
        if(!ReadOnly){
            Option(popup,28,delegate{Request("undo","",0,0,0,"");});
            Option(popup,29,delegate{Request("redo","",0,0,0,"");});
        }
        popup.IsOpen=true;
    }
}

internal sealed partial class TimelineSurface
{
    sealed class Gesture {
        public TimelineItem Block;
        public string Op;
        public long Start,End,Origin,A,Z;
        public int Level=1;
        public double Snap=double.NaN, Down;
        public bool Moved,Copy,Invalid,Extend;
        public double DownY;
        public TimelineRow Target;
        public string Drop,Ids;
        public long At;
        public int Seg;
    }
    Gesture drag;
    internal int CursorSegment {get{return segment;}}
    internal void Feedback(int level){
        if(drag!=null){drag.Level=level;CursorLayer();}
        else if(stroke!=null){stroke.Level=level;CursorLayer();}
    }
    string Handle(TimelineItem b,double x){
        if(host.ReadOnly || host.Locked(b) || (b.Flags&16)!=0 || host.Waiting || host.Debugging || host.Recording)return "";
        if(b.Paths.Count>0 && x<Math.Max(b.Right,b.X+58)-9)return "move";
        if(b.Paths.Count>0 && b.Mark=="call")return "times";
        if(b.Mark=="display" && x>=b.Right-7)return "display";
        if(b.Retry>=0)return "retry";
        if(b.Timeout>=0)return "timeout";
        if(b.Mark=="uncertain" && !host.ReadOnly)
            return Math.Abs(x-b.X)<7?"downEdge":Math.Abs(x-b.Right)<7?"upEdge":"";
        if(!b.Editable)return "";
        if(b.Mark=="random"){
            if(Math.Abs(x-b.X)<5)return "origin";
            return Math.Abs(x-b.X-b.Low*host.Zoom)<6?"lower":"upper";
        }
        if(b.Kind=="gap")return Math.Abs(x-b.Right)<=6?"gap":"";
        double edge=Math.Min(6,(b.Right-b.X)/3);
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
        if(clicks>1 && b.Samples!=null && b.Count==1){host.OpenSignal(b);return;}
        bool copy=(Keyboard.Modifiers&ModifierKeys.Control)!=0;
        string op=Handle(b,p.X-Offset);
        bool extend=!copy && clicks==1 && op!="" && b.Kind!="gap" && host.ToolMode==TimelineTool.Select && (Keyboard.Modifiers&ModifierKeys.Shift)!=0;
        if(!copy && !extend)host.Pick(b,clicks,clicks==1 && op=="move" && host.Chosen(b));
        if(clicks!=1 || op=="")return;
        int seg;
        drag=new Gesture{Block=b,Op=op,Origin=host.Time(p.X-Offset,out seg),Down=p.X,DownY=p.Y,Copy=copy,Extend=extend,Start=b.Start,End=b.End,A=b.Start,Z=b.End};
        if(CaptureMouse()){
            Cursor=op=="move"?Cursors.SizeAll:Cursors.SizeWE;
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
        if(!host.Partial && TransferMove(g,p))return;
        if(RangeMove(g,p.X-g.Down))return;
        int s;
        long delta=host.Time(p.X-Offset,out s)-g.Origin;
        bool left=g.Op=="left"||g.Op=="move";
        long edge=left?g.Start:g.End;
        g.Snap=double.NaN;
        if(g.Op=="move" && dy>dx*2)delta=0;
        else if(g.Op!="pause")delta=SnapTime(Math.Max(0,edge+delta),g.Block.Segment,g.Block.Track,out g.Snap)-edge;
        if(g.Op=="move")delta=Math.Max(-host.Group(g.Block).Min(b=>b.Start),delta);
        g.A=left?Math.Max(0,g.Start+delta):g.Start;
        g.Z=g.Op=="left"?g.End:Math.Max(0,g.End+delta);
        if(g.Op=="pause")g.Z=Math.Max(0,g.Block.Pause+delta);
        if(g.Op=="left")g.A=Math.Min(g.A,g.Z);
        else if(g.Op!="pause")g.Z=Math.Max(g.A,g.Z);
        g.Target=null;g.Invalid=false;
        if(g.Op=="move" && dy>=4 && dy*2>dx && host.Group(g.Block).Count()==1){
            var target=RowAt(p);
            if(target!=null && target!=host.VisibleRows[g.Block.Track]){
                g.Target=target;
                g.Invalid=target.Locked || (host.ByKey && (target.Key=="" || target.Kind!=g.Block.Kind || target.Target!=g.Block.Target || g.Copy));
            }
        }
        g.Level=g.Invalid?2:1;
        CursorLayer();
        if(g.Invalid){host.Message(host.EditWord(3),2);return;}
        if(g.Target!=null && host.ByKey)host.Transform("rekey",g.Block,g.A,g.Z,true,g.Target);
        else if(g.Copy)host.Transform("duplicate",g.Block,g.A,g.Z,true);
        else if(g.Block.Paths.Count>0 && g.Op=="move")host.Transfer(g.Block.Id,g.A,g.Block.Segment,"path~0~",true);
        else host.Edit(g.Block,g.Op,g.A,g.Z,true);
    }
    void DrawGesture(DrawingContext dc){
        var g=drag;
        if(g==null||!g.Moved||g.Drop!=null)return;
        var brush=g.Level==0?Brushes.SeaGreen:g.Level==1?Brushes.DarkOrange:Brushes.Firebrick;
        if(!double.IsNaN(g.Snap))dc.DrawLine(new Pen(brush,1),new Point(g.Snap+Offset,0),new Point(g.Snap+Offset,ActualHeight));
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
            bool gap=b.Kind=="gap";
            long a=g.Op=="move"?b.Start+g.A-g.Start:g.A;
            long z=g.Op=="move"?b.End+g.A-g.Start:g.Op=="pause"?g.End+(g.Z-b.Pause)*(b.Count-1):g.Z;
            if(g.Op=="display")z=b.Start+g.Z;
            if(b.Mark=="random" && g.Op!="origin")z+=b.Start;
            if(b.Paths.Count>0 && g.Op!="move")z=b.Start+g.Z;
            double x=host.At(a,b.Segment)+Offset,r=host.At(z,b.Last)+Offset;
            int track=g.Target==null?b.Track:host.VisibleRows.IndexOf(g.Target);
            double y=gap?host.Header-20:host.Header+track*Row-host.TopOffset;
            if(y<host.Header&&!gap)continue;
            var rect=new Rect(x,y+2,Math.Max(3,r-x),gap?16:Row-4);
            dc.PushOpacity(.8);dc.DrawRoundedRectangle(brush,new Pen(brush,2),rect,3,3);dc.Pop();
            Text(dc,g.Target!=null && host.ByKey?b.Label+" → "+g.Target.Key:b.Label,x+4,y+(gap?10:15),r-x-5,Brushes.White);
            if(b==g.Block)host.Message(a+"–"+z+" ms   ("+(z-a)+" ms)   Δ "+(g.Op=="left"?a-g.Start:z-g.End)+" ms",g.Level);
        }
    }
    void FinishBlock(){
        var g=drag;
        drag=null;
        Stop();
        if(g==null)return;
        if(!g.Moved){if(g.Copy)host.ToggleGroup(g.Block);else if(g.Extend)host.ChooseTo(g.Block);return;}
        if(g.Invalid){host.Message(host.EditWord(3),2);return;}
        if(g.Drop!=null){host.Transfer(g.Ids,g.At,g.Seg,g.Drop,false);return;}
        if(g.Op=="move" && g.Block.Paths.Count>0){
            if(!g.Copy)host.Transfer(g.Block.Id,g.A,g.Block.Segment,"path~0~",false);
            return;
        }
        if(g.Block.Mark=="random" || g.Block.Mark=="uncertain" || g.Block.Paths.Count>0){host.Edit(g.Block,g.Op,g.A,g.Z,false);return;}
        if(g.Target!=null){
            if(host.ByKey){host.Transform("rekey",g.Block,g.A,g.Z,false,g.Target);return;}
            if(g.A==g.Start && !g.Copy){host.Relocate(g.Block,g.Target);return;}
            host.DropOn(g.Target,g.Block.Id);
        }
        if(g.Copy)host.Transform("duplicate",g.Block,g.A,g.Z,false);
        else if(g.A!=g.Start || g.Z!=(g.Op=="pause"?g.Block.Pause:g.End))
            host.Edit(g.Block,g.Op,g.A,g.Z,false);
    }
    void DrawSegments(DrawingContext dc,TimelineItem b,Rect rect,bool selected){
        if(b.Count>1 && b.Hold+b.Pause>0){
            int s;
            long period=b.Hold+b.Pause;
            long first=Math.Max(0,(host.Time(host.Left,out s)-b.Start)/period);
            long step=Math.Max(1,(long)(1/(host.Zoom*period)));
            dc.PushOpacity(.6);
            for(long k=first;k<b.Count-1;k+=step){
                double x=host.At(b.Start+period*k+b.Hold,b.Segment)+Offset;
                if(x>ActualWidth)break;
                double right=host.At(b.Start+period*(k+1),b.Segment)+Offset;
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
