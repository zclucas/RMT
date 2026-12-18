using System;
using System.Linq;
using System.Windows.Controls;

internal sealed partial class TimelineSurface {
    internal long FromTime { get { return Math.Min(anchor,cursor); } }
    internal long ToTime { get { return Math.Max(anchor,cursor); } }
    internal bool HasRange { get { return anchor!=cursor; } }
    internal bool FixedRange { get { return origin==segment && segment==0; } }
    internal void ClearRange(){ anchor=cursor; origin=segment; }
}

internal sealed partial class TimelineHost {
    string B(int index){ return pathWords[25+index]; }

    internal void PreciseScale(bool left){
        var blocks=ChosenKeys.ToList();
        long duration=blocks.Max(b=>b.End)-blocks.Min(b=>b.Start);
        string ids=string.Join("+",blocks.Select(b=>b.Id));
        Number(B(11),duration,n=>Request("range",ids,0,0,0,(left?"leftTotal":"total")+"~"+n));
    }
    internal void RangeAction(string op,TimelineItem b=null){
        if(surface.HasRange && !surface.FixedRange){Message(EditWord(3),2);return;}
        string ids=surface.HasRange || b==null ? "" : string.Join("+",Group(b).Select(x=>x.Id));
        Request("range",ids,surface.FromTime,surface.ToTime,0,op);
    }
    void BatchMenu(ContextMenu menu,TimelineItem b){
        if(ReadOnly)return;
        b=b??Selected;
        Action<ItemsControl,int,string> add=(parent,index,op)=>Entry(parent,B(index),()=>RangeAction(op,b));
        if(surface.HasRange || b!=null){
            var range=Sub(menu,surface.HasRange?B(43)+"  "+surface.FromTime+"–"+surface.ToTime+" ms":Word(4)+" × "+Group(b).Count());
            var create=Sub(range,B(0));
            add(create,1,"loop");add(create,2,"if");add(create,3,"pro");add(create,4,"block");add(create,5,"extract");
            Entry(create,B(7),delegate{},false);
            var batch=Sub(range,B(8));
            add(batch,9,"speed");add(batch,10,"ratio");add(batch,11,"total");add(batch,12,"shift");
            var holdMenu=Sub(batch,B(11)+" ±");
            add(holdMenu,14,"hold");add(holdMenu,15,"holdEnd");add(holdMenu,16,"holdMid");
            Entry(holdMenu,"± ms",()=>RangeAction("delta",b));
            Entry(batch,"⇤ "+B(17),()=>RangeAction("left",b));
            Entry(batch,"⇥ "+B(18),()=>RangeAction("right",b));
            add(batch,16,"center");add(batch,19,"spread");add(batch,20,"chain");add(batch,21,"reverse");
            foreach(bool all in new[]{false,true}){
                var gaps=Sub(range,B(all?23:22));
                string prefix=all?"all.":"idle.";
                add(gaps,13,prefix+"gap");add(gaps,24,prefix+"cap");add(gaps,25,prefix+"zero");
                var random=Sub(gaps,B(26));
                add(random,27,prefix+"runtime");add(random,28,prefix+"roll");add(random,29,prefix+"width");
                add(random,10,prefix+"percent");add(random,30,prefix+"average");
                add(random,31,prefix+"min");add(random,24,prefix+"max");
            }
            add(range,32,"clip");add(range,33,"shared");
            if(surface.HasRange){add(range,34,"expand");add(range,35,"whole");}
            add(range,36,"cut");
        }
        var paste=Sub(menu,B(37));
        add(paste,38,"overlay");add(paste,39,"insert");add(paste,41,"repeat");
        if(surface.HasRange){add(paste,40,"replace");add(paste,42,"fit");}
    }
}
