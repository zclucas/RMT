#pragma once
#include <cmath>
#include <numbers>

// 鼠标坐标以双眼中点为原点，换算到 320 DIP 画布。屏幕向下为正，顺时针返回 1，逆时针返回 -1。
struct MouseOrbit {
    void reset(){*this=MouseOrbit{};}

    int update(unsigned long long now,float dx,float dy){
        const float r2=dx*dx+dy*dy;
        if(!(r2>=30*30 && r2<=260*260)){
            reset();
            return 0;
        }
        auto begin=[&](){
            start=progress=last=now;
            x=dx;y=dy;angle=peak=0;
            return 0;
        };
        if((x==0 && y==0) || now-progress>420 || now-start>5200)return begin();

        // 即使跨过 ±π，也只累计两点之间的有符号小角。过滤瞬移和穿过圆心的直线。
        const float dt=float(now-last);
        const float step=std::atan2(x*dy-y*dx,x*dx+y*dy);
        const float limit=24.f+4.5f*dt;
        const float mx=dx-x,my=dy-y;
        if(std::abs(step)>1.3f || std::abs(step)>.32f+.023f*dt || mx*mx+my*my>limit*limit)
            return begin();

        last=now;x=dx;y=dy;
        angle+=step;
        const float advance=angle-peak;
        // 小回摆抵消此前的进度，明显反向则从上一个拐点重新计数。
        if(advance*peak<0 && std::abs(advance)>.9f){
            start=progress;
            angle=peak=advance;
            progress=now;
        }else if(advance*peak>=0 && std::abs(advance)>.04f){
            peak=angle;
            progress=now;
        }
        // 快速连续转圈也能触发，但不能在鼠标停下后补触发。
        constexpr float target=1.95f*2*std::numbers::pi_v<float>;
        if(now-start<650 || progress!=now || std::abs(peak)<target)return 0;
        const int direction=angle>0?1:-1;
        reset();
        return direction;
    }
private:
    unsigned long long start=0,last=0,progress=0;
    float x=0,y=0,angle=0,peak=0;
};
