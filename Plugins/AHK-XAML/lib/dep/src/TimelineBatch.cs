using System;
using System.Linq;
using System.Windows.Controls;

internal sealed partial class TimelineSurface {
    internal long FromTime { get { return Math.Min(anchor,cursor); } }
    internal long ToTime { get { return Math.Max(anchor,cursor); } }
    internal bool HasRange { get { return anchor!=cursor; } }
    internal bool FixedRange { get { return origin==segment && segment==0; } }
    internal void ClearRange(){ anchor=cursor; origin=segment; }
    bool InsideTimeSelection(double x){
        return HasRange && FixedRange && x>=Label &&
            x>=host.At(FromTime,segment)+Offset && x<=host.At(ToTime,segment)+Offset;
    }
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
    void SelectionMenu(ContextMenu menu,TimelineItem b){
        Action<ItemsControl,int,string> add=(parent,index,op)=>Entry(parent,B(index),()=>RangeAction(op,b));
        var create=Sub(menu,B(0));
        add(create,1,"loop");add(create,2,"if");add(create,3,"pro");add(create,4,"block");add(create,5,"extract");
        var batch=Sub(menu,B(8));
        add(batch,9,"speed");add(batch,10,"ratio");add(batch,11,"total");add(batch,12,"shift");
        var holdMenu=Sub(batch,B(11)+" ±");
        add(holdMenu,14,"hold");add(holdMenu,15,"holdEnd");add(holdMenu,16,"holdMid");
        Entry(holdMenu,"± ms",()=>RangeAction("delta",b));
        Entry(batch,"⇤ "+B(17),()=>RangeAction("left",b));
        Entry(batch,"⇥ "+B(18),()=>RangeAction("right",b));
        add(batch,16,"center");add(batch,19,"spread");add(batch,20,"chain");add(batch,21,"reverse");
        foreach(bool all in new[]{false,true}){
            var gaps=Sub(menu,B(all?23:22));
            string prefix=all?"all.":"idle.";
            add(gaps,13,prefix+"gap");add(gaps,24,prefix+"cap");add(gaps,25,prefix+"zero");
            var random=Sub(gaps,B(26));
            add(random,27,prefix+"runtime");add(random,28,prefix+"roll");add(random,29,prefix+"width");
            add(random,10,prefix+"percent");add(random,30,prefix+"average");
            add(random,31,prefix+"min");add(random,24,prefix+"max");
        }
        if(surface.HasRange || groupSelection.Count>1){add(menu,32,"clip");add(menu,36,"cut");}
        add(menu,33,"shared");
        if(surface.HasRange){add(menu,34,"expand");add(menu,35,"whole");}
        var paste=Sub(menu,B(37));
        add(paste,38,"overlay");add(paste,39,"insert");add(paste,41,"repeat");
        if(surface.HasRange){add(paste,40,"replace");add(paste,42,"fit");}
    }
}
