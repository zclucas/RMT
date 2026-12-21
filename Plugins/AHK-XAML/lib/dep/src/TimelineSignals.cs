using System.Windows;
using System.Windows.Media;

internal sealed partial class TimelineItem {
    internal long AxisValue,Display;
    internal bool OpenEnd;
}

internal sealed partial class TimelineHost {
    internal string S(int n){return pathWords[69+n];}

    void ReadSignal(TimelineItem b,string raw){
        if(raw=="")return;
        var f=raw.Split(',');
        if(b.Mark=="display" || b.Mark=="lock"){
            b.Display=long.Parse(f[1]);
            b.End=b.Start+b.Display;
        }else if(b.Mark=="wait"){
            b.Timeout=long.Parse(f[1]);
        }else if(b.Mark=="axis"){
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
