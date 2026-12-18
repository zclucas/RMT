using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;

internal sealed partial class TimelineHost
{
    string[] recWords;
    internal bool Recording;
    RecordWindow recordingWindow;
    readonly Dictionary<UIElement,bool> frozen = new Dictionary<UIElement,bool>();
    void RecordMenu(ItemsControl list){
        if(recWords==null || Recording)return;
        var rec=Sub(list,recWords[0]);
        Action<string,long,long> begin=(target,a,z)=>{
            if(!Recording && !Waiting)
                send(string.Join(",",new[]{"R",Revision,"begin",target,a.ToString(),z.ToString(),LockedIds()}));
        };
        Entry(rec,recWords[1],()=>begin("current",0,0));
        Entry(rec,recWords[2]+"  "+surface.CursorTime+" ms",()=>begin("cursor",surface.CursorTime,surface.CursorTime),!ReadOnly);
        Entry(rec,recWords[3],()=>begin("range",surface.FromTime,surface.ToTime),!ReadOnly && surface.HasRange && surface.FixedRange);
        Entry(rec,recWords[4],()=>begin("end",total,total),!ReadOnly);
        Entry(rec,recWords[5],()=>begin("settings",0,0));
    }
    void RecordPacket(string command,string value){
        if(command=="TL_REC_LABELS"){
            recWords=value.Split('|').Select(Decode).ToArray();
            if(recWords.Length!=51){recWords=null;return;}
            recordTool.ToolTip=recWords[0];
            return;
        }
        if(command=="TL_REC_LOCK"){
            Recording=value=="1";
            FreezeEditor(Recording,false);
            return;
        }
        if(command=="TL_REC_OPEN" && Recording && recWords!=null){
            var win=new RecordWindow(this,value);
            recordingWindow=win;
            win.Closed+=delegate{if(recordingWindow==win)recordingWindow=null;};
            win.Show();
        }
        if(command=="TL_REC_PLAN" && recordingWindow!=null)recordingWindow.Plan(value);
    }
    void FreezeEditor(bool locked,bool debug){
            recordTool.IsEnabled=!locked;
            if(!locked){
                if(!debug && recordingWindow!=null)recordingWindow.Finish();
                foreach(var item in frozen)item.Key.IsEnabled=item.Value;
                frozen.Clear();
                return;
            }
            surface.Stop();
            var owner=Window.GetWindow(this);
            if(owner==null)return;
            foreach(string name in new[]{"MacroCommandPanel","MacroTree","BtnModeText","BtnModeTree","BtnDebugToolbar","BtnTimeline","BtnUndo","BtnRedo","BtnClear","BtnOk","BtnGraphNode","BtnRecord"}){
                if(debug ? name=="BtnDebugToolbar" : name=="BtnRecord")continue;
                var element=owner.FindName(name) as UIElement;
                if(element==null || frozen.ContainsKey(element))continue;
                frozen[element]=element.IsEnabled;element.IsEnabled=false;
            }
    }
    Button recordTool;
    void SetupRecord(Panel panel){
        recordTool=Tool("● ▾","",delegate{
            var popup=new ContextMenu();
            RecordMenu(popup);
            if(popup.Items.Count==0)return;
            var root=(MenuItem)popup.Items[0];
            while(root.Items.Count>0){
                var child=root.Items[0];root.Items.RemoveAt(0);popup.Items.Add(child);
            }
            popup.PlacementTarget=recordTool;popup.IsOpen=true;
        });
        recordTool.Foreground=Brushes.IndianRed;
        panel.Children.Add(recordTool);
    }

    sealed class RecordWindow : Window
    {
        readonly TimelineHost host;
        readonly string id;
        readonly bool range;
        readonly TextBox at=new TextBox(), offset=new TextBox(), length=new TextBox();
        readonly ComboBox mode=new ComboBox(),align=new ComboBox(),fitMode=new ComboBox(),conflict=new ComboBox();
        readonly CheckBox head=new CheckBox(),tail=new CheckBox();
        readonly TextBlock info=new TextBlock(),hint=new TextBlock();
        readonly ListBox list=new ListBox();
        readonly DispatcherTimer debounce=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(130)};
        readonly Dictionary<int,string> edits=new Dictionary<int,string>();
        readonly List<string[]> rows=new List<string[]>();
        readonly Button apply;
        readonly Graph graph=new Graph();
        int serial;
        bool ready,done,committing;
        string Word(int i){return host.recWords[i];}
        WrapPanel Bar(DockPanel parent,Dock dock){
            var bar=new WrapPanel{Margin=new Thickness(0,3,0,3)};
            DockPanel.SetDock(bar,dock);parent.Children.Add(bar);return bar;
        }
        Button AddButton(Panel bar,int index,Action onClick){
            var b=new Button{Content=Word(index),MinWidth=68,Margin=new Thickness(3),Padding=new Thickness(9,5,9,5)};
            b.Click+=delegate{onClick();};bar.Children.Add(b);return b;
        }
        void Field(Panel row,TextBox box,int label,string value){
            box.Width=98;box.Text=value;
            AddField(row,Word(label==27?49:50),Word(label),FontSize,box);
            row.Children.Add(new TextBlock{Text="ms",VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,6,0)});
        }
        void Options(Panel bar,ComboBox box,int first,int n){
            for(int i=0;i<n;i++)box.Items.Add(Word(first+i));
            box.SelectedIndex=0;box.MinWidth=90;box.Margin=new Thickness(3);bar.Children.Add(box);
            box.SelectionChanged+=delegate{Changed();};
        }
        internal RecordWindow(TimelineHost owner,string packet){
            host=owner;Owner=Window.GetWindow(owner);Resources=Owner.Resources;
            Background=Owner.Background;Foreground=Owner.Foreground;FontFamily=Owner.FontFamily;FontSize=Owner.FontSize;
            Title=Word(6);WindowStartupLocation=WindowStartupLocation.CenterOwner;
            Width=Math.Min(960,SystemParameters.WorkArea.Width*.94);Height=Math.Min(710,SystemParameters.WorkArea.Height*.94);
            MinWidth=640;MinHeight=480;
            var parts=packet.Split('\n');var h=parts[0].Split('|');id=h[0];range=h[1]!=h[2];
            var panel=new DockPanel{Margin=new Thickness(14)};
            Content=panel;
            Bar(panel,Dock.Top).Children.Add(new TextBlock{Text=Decode(h[3])+"    "+(range?Word(43)+" "+h[1]+"–"+h[2]:"+"+h[1])+" ms    ·    "+Word(42)+" "+(h[5]=="1"?"✓":"×")+"    "+Word(45)+" ×"+h[6],TextWrapping=TextWrapping.Wrap});
            var bar=Bar(panel,Dock.Top);
            Field(bar,at,27,h[1]);at.TextChanged+=delegate{Changed();};
            Options(bar,mode,7,range?3:2);
            if(range){Options(bar,align,10,3);Options(bar,fitMode,13,3);}
            Options(bar,conflict,16,5);
            bar=Bar(panel,Dock.Top);
            foreach(var box in new[]{head,tail}){
                box.Content=Word(box==head?21:22);box.Margin=new Thickness(6,2,10,2);
                box.Click+=delegate{Changed();};bar.Children.Add(box);
            }
            bar.Children.Add(hint);
            info.TextWrapping=TextWrapping.Wrap;info.Margin=new Thickness(4);info.MinHeight=28;
            DockPanel.SetDock(info,Dock.Top);panel.Children.Add(info);
            graph.Height=154;graph.ClipToBounds=true;
            graph.Before=Word(31);graph.After=Word(32);
            graph.Original=host.items.Where(b=>b.Kind!="gap").Select(b=>new Span{A=b.Start,Z=b.End,Name=b.Label}).ToList();
            DockPanel.SetDock(graph,Dock.Top);panel.Children.Add(graph);
            bar=Bar(panel,Dock.Bottom);
            AddButton(bar,23,()=>Send("again"));AddButton(bar,24,()=>Send("copy")).ToolTip=Word(44);
            apply=AddButton(bar,25,()=>Send("apply"));apply.IsEnabled=false;
            AddButton(bar,26,Close);
            bar=Bar(panel,Dock.Bottom);
            Field(bar,offset,27,"0");Field(bar,length,28,"0");
            AddButton(bar,39,EditSelected);
            AddButton(bar,29,delegate{if(list.SelectedIndex>=0){edits[list.SelectedIndex+1]="-";UpdateRow(list.SelectedIndex);Changed();}});
            AddButton(bar,30,delegate{edits.Clear();for(int i=0;i<rows.Count;i++)UpdateRow(i);Changed();});
            for(int i=1;i<parts.Length;i++){
                var row=parts[i].Split('|');rows.Add(row);list.Items.Add(new TextBlock());UpdateRow(i-1);
            }
            list.SelectionChanged+=delegate{SelectRow();};
            Bar(panel,Dock.Top).Children.Add(new TextBlock{Text=Word(33)+" (ms)     →     "+Word(38)+" (ms)",Margin=new Thickness(6,0,0,0)});
            panel.Children.Add(list);if(rows.Count>0)list.SelectedIndex=0;
            debounce.Tick+=delegate{debounce.Stop();Send("preview");};
            Closed+=delegate{debounce.Stop();if(!done)host.send("R,"+id+",cancel,0,");};
            Loaded+=delegate{ready=true;Changed();};
        }
        void UpdateRow(int i){
            var row=rows[i];string edit;
            if(!edits.TryGetValue(i+1,out edit))edit=row[1]+":"+row[2];
            var item=(TextBlock)list.Items[i];
            item.Text="  "+(i+1)+"     "+edit.Replace(":"," – ")+" ms     "+Decode(row[3]);
            item.Opacity=edit=="-"?.4:1;
        }
        void SelectRow(){
            int i=list.SelectedIndex;if(i<0)return;
            var row=rows[i];string edit;
            var v=edits.TryGetValue(i+1,out edit)&&edit!="-"?edit.Split(':'):new[]{row[1],row[2]};
            offset.Text=v[0];length.Text=(long.Parse(v[1])-long.Parse(v[0])).ToString();length.IsEnabled=row[4]=="1";
        }
        void EditSelected(){
            int i=list.SelectedIndex;int a,d;
            if(i<0||!int.TryParse(offset.Text,out a)||!int.TryParse(length.Text,out d)||a<0||d<0||a>int.MaxValue-d){info.Text=Word(36);return;}
            edits[i+1]=a+":"+(a+d);UpdateRow(i);Changed();
        }
        void Changed(){
            if(!ready||done)return;
            serial++;apply.IsEnabled=false;debounce.Stop();debounce.Start();
            hint.Text=Word(46+mode.SelectedIndex)+"  ·  "+(head.IsChecked==true?Word(21):Word(41));
        }
        void Send(string action){
            if(done||committing)return;
            long t;
            if(!long.TryParse(at.Text,out t)||t<0){
                if(action=="preview"||action=="apply"){info.Text=Word(36);return;}
                t=0;
            }
            if(action!="preview"){serial++;committing=true;debounce.Stop();IsEnabled=false;}
            string args=string.Join("~",new[]{mode.SelectedIndex.ToString(),t.ToString(),range?align.SelectedIndex.ToString():"0",
                range?fitMode.SelectedIndex.ToString():"0",conflict.SelectedIndex.ToString(),head.IsChecked==true?"1":"0",tail.IsChecked==true?"1":"0",
                string.Join(";",edits.Select(x=>x.Key+"="+x.Value))});
            host.send("R,"+id+","+action+","+serial+","+args);
        }
        internal void Finish(){done=true;Close();}
        internal void Plan(string value){
            var lines=value.Split('\n');var h=lines[0].Split('|');
            if(h[0]!=id||h[1]!=serial.ToString())return;
            committing=false;IsEnabled=true;
            info.Text=Decode(h[3]);apply.IsEnabled=h[2]=="1";
            info.Foreground=apply.IsEnabled?Foreground:Brushes.IndianRed;
            for(int i=0;i<rows.Count;i++)UpdateRow(i);
            foreach(string line in lines.Skip(1)){
                var v=line.Split('|');int index=int.Parse(v[0])-1;
                if(index<rows.Count)((TextBlock)list.Items[index]).Text+="     →     "+v[1]+" – "+v[2]+" ms";
            }
            graph.Fresh=lines.Skip(1).Select(line=>line.Split('|')).Select(v=>new Span{A=long.Parse(v[1]),Z=long.Parse(v[2]),Name=Decode(v[3])}).ToList();
            graph.InvalidateVisual();
        }
        internal class Span {internal long A,Z;internal string Name;}
        sealed class Graph : FrameworkElement {
            internal List<Span> Original,Fresh=new List<Span>();
            internal string Before,After;
            protected override void OnRender(DrawingContext dc){
                var width=Math.Max(1,ActualWidth-18);
                long total=Math.Max(1,Original.Concat(Fresh).Select(s=>s.Z).DefaultIfEmpty().Max());
                for(int n=0;n<2;n++){
                    double y=n*76;
                    var brush=n==0?Brushes.SteelBlue:Brushes.Teal;
                    dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(24,110,130,140)),null,new Rect(0,y,ActualWidth,73));
                    Action<string,double,double,Brush> label=(s,x,top,b)=>dc.DrawText(new FormattedText(s,System.Globalization.CultureInfo.CurrentCulture,FlowDirection.LeftToRight,new Typeface("Segoe UI"),12,b),new Point(x,top));
                    label(n==0?Before:After,9,y+2,brush);
                    label(total+" ms",Math.Max(90,width-95),y+2,brush);
                    double[] end={-1,-1,-1};
                    dc.PushOpacity(n==0?.94:.68);
                    foreach(var s in n==0?Original:Fresh){
                        double x=9+width*s.A/total,w=Math.Max(3,width*(s.Z-s.A)/total);
                        int lane=Array.FindIndex(end,z=>z<=x);if(lane<0)lane=2;end[lane]=x+w;
                        double top=y+20+lane*17;
                        dc.DrawRoundedRectangle(brush,null,new Rect(x,top,w,16),3,3);
                        if(w>16)label(s.Name.Substring(0,Math.Min(s.Name.Length,(int)((w-4)/12))),x+2,top,Brushes.White);
                    }
                    dc.Pop();
                }
            }
        }
    }
}
