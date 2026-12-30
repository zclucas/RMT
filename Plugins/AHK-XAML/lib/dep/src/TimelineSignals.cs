using System;
using System.Windows;
using System.Windows.Media;

internal sealed partial class TimelineItem {
    internal long AxisValue;
    internal bool OpenEnd,WaitInSeconds;
    internal string WaitTip;
    internal bool IsWait {get{return Kind=="wait";}}
    internal bool IsMacroCall {get{return Mark=="call" || Mark=="trigger";}}
    internal bool IsInlineOwner {get{return Mark=="search" || Mark=="loop" || IsMacroCall;}}
    internal bool IsBarrier {get{return IsWait || IsInlineOwner;}}
    internal bool AdjustableWait {get{return Mark=="fixedWait" || Mark=="randomWait";}}
    internal long WaitValue(string op){
        return op=="waitLow"?Low:op=="waitHigh"?High:End-Start;
    }
}

internal sealed partial class TimelineHost {
    internal string S(int n){return pathWords[69+n];}
    internal double WaitBoundary(TimelineItem b){
        // 斜纹和手柄均从块的最终左缘定位，保留压缩刻度下的非线性距离。
        return b.X+(At(b.Start+b.Low,b.Segment)-At(b.Start,b.Segment));
    }
    internal double WaitLowX(TimelineItem b){
        // 范围仅相差几毫秒时，也要保留两个可独立命中的手柄。
        return Math.Max(b.X+4,Math.Min(b.Right-14,WaitBoundary(b)));
    }
    internal bool CanAdjustWait(TimelineItem b){
        return b.AdjustableWait && b.Editable && !Grouped(b) && !Partial && !ReadOnly && !Locked(b) && (b.Flags&16)==0;
    }

    void ReadSignal(TimelineItem b,string raw){
        if(raw=="")return;
        if(b.IsWait){
            int i=raw.IndexOf(',');
            b.WaitInSeconds=i==1 && raw[0]=='1';
            if(i>=0)b.WaitTip=Decode(raw.Substring(i+1));
            return;
        }
        var f=raw.Split(',');
        if(b.Mark=="axis"){
            b.AxisValue=long.Parse(f[1]);
            b.End=long.Parse(f[3]);
            b.OpenEnd=f[4]=="1";
        }
    }

}

internal sealed partial class TimelineSurface {
    void DrawAxis(DrawingContext dc,TimelineItem b,Rect rect){
        double y=rect.Bottom-3-(rect.Height-6)*(b.Key.EndsWith("T")?b.AxisValue/100.0:(100+b.AxisValue)/200.0);
        var pen=new Pen(Brushes.White,1.5);
        if(b.OpenEnd)pen.DashStyle=DashStyles.Dash;
        pen.Freeze();
        dc.DrawLine(pen,new Point(rect.Left,y),new Point(rect.Right,y));
        dc.DrawLine(pen,new Point(rect.Left,rect.Bottom-3),new Point(rect.Left,y));
        dc.DrawEllipse(Brushes.White,null,new Point(rect.Left+2,y),2.5,2.5);
    }
}
