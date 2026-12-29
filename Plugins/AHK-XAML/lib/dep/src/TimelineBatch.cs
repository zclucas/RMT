using System;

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
    internal void RangeAction(string op,bool collapse=false){
        if(!surface.FixedRange){Message(EditWord(3),2);return;}
        Request("range","",surface.FromTime,surface.ToTime,0,op,collapse);
    }
}
