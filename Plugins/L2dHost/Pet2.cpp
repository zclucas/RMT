// 桌宠2。按资源包定义的顺序播放透明帧，交互层使用 320 DIP 画布。
#define NOMINMAX
#include <windows.h>
#include <gdiplus.h>
#include <Xinput.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <array>
#include <vector>
#include <filesystem>
#pragma comment(lib,"Xinput9_1_0.lib")
using namespace Gdiplus;

namespace {
constexpr float pi=3.14159265f;
ULONG_PTR token;
Bitmap *canvas;
std::unique_ptr<Bitmap> keyboard;
float scale,top;
constexpr int keyboardOnly=5;
int mode=1;
bool peripheral=false;
bool working;
ULONGLONG idleStart;
ARGB *output;
int width,offsetY;
constexpr int cell=300,anchorX=150,anchorY=284;
constexpr int idleStep=100,purseStep=100,transitionStep=70;
using Frames=std::vector<std::unique_ptr<Bitmap>>;
Frames idleFrames,purseInFrames,purseFrames,purseOutFrames;
ULONGLONG purseAt;
bool loadFrames(const std::filesystem::path &path,int columns,int rows,Frames &frames){
    Bitmap sheet(path.c_str());
    if(sheet.GetLastStatus()!=Ok || sheet.GetWidth()!=cell*columns || sheet.GetHeight()!=cell*rows)return false;
    Frames loaded(columns*rows);
    for(int i=0;i<columns*rows;i++){
        loaded[i].reset(sheet.Clone(i%columns*cell,i/columns*cell,cell,cell,PixelFormat32bppPARGB));
        if(!loaded[i] || loaded[i]->GetLastStatus()!=Ok)return false;
    }
    frames.swap(loaded);
    return true;
}
float approach(float from,float to,float dt){return from+(to-from)*(1-expf(-dt*24));}
void oval(Graphics &g,ARGB c,float x,float y,float rx,float ry){
    SolidBrush b(c);
    g.FillEllipse(&b,x-rx,y-ry,2*rx,2*ry);
}
void box(Graphics &g,ARGB c,float x,float y,float w,float h,float radius){
    GraphicsPath path;
    float d=radius*2;
    path.AddArc(x,y,d,d,180,90);
    path.AddArc(x+w-d,y,d,d,270,90);
    path.AddArc(x+w-d,y+h-d,d,d,0,90);
    path.AddArc(x,y+h-d,d,d,90,90);
    path.CloseFigure();
    SolidBrush b(c);
    g.FillPath(&b,&path);
}
void text(Graphics &g,const wchar_t *s,float x,float y,float size,ARGB c){
    Font font(L"Segoe UI",size,FontStyleBold,UnitPixel);
    StringFormat fmt;
    fmt.SetAlignment(StringAlignmentCenter);
    fmt.SetLineAlignment(StringAlignmentCenter);
    SolidBrush b(c);
    g.DrawString(s,-1,&font,PointF(x,y),&fmt,&b);
}
inline ARGB mix(ARGB a,ARGB b,unsigned weight){
    constexpr unsigned mask=0x00ff00ff;
    const unsigned rb=((a&mask)*(256-weight)+(b&mask)*weight)>>8;
    const unsigned ag=((a>>8&mask)*(256-weight)+(b>>8&mask)*weight);
    return (rb&mask)|(ag&~mask);
}
// 原帧验收：只缓存当前雪碧图帧的缩放结果，不做时间插值或跨动作叠画。
struct ScaledFrame {
    Bitmap *source=nullptr;
    std::vector<ARGB> pixels;
    void render(Bitmap *frame){
        if(source==frame)return;
        pixels.resize(width*width);
        Bitmap surface(width,width,width*4,PixelFormat32bppPARGB,(BYTE*)pixels.data());
        Graphics g(&surface);
        g.Clear(Color(0,0,0,0));
        g.SetInterpolationMode(InterpolationModeHighQualityBicubic);
        g.SetPixelOffsetMode(PixelOffsetModeHalf);
        float zoom=scale*1.05f;
        g.DrawImage(frame,RectF(width*.5f-anchorX*zoom,width-anchorY*zoom,cell*zoom,cell*zoom));
        source=frame;
    }
} currentFrame;

Bitmap *animationFrame(ULONGLONG now){
    // 共用时间轴，按完整帧时长依次播放进入、钱包循环和退出。
    if(!purseFrames.empty() && now>=purseAt){
        auto elapsed=now-purseAt;
        if(elapsed<purseInFrames.size()*transitionStep)
            return purseInFrames[elapsed/transitionStep].get();
        elapsed-=purseInFrames.size()*transitionStep;
        if(elapsed<purseFrames.size()*purseStep)
            return purseFrames[elapsed/purseStep].get();
        elapsed-=purseFrames.size()*purseStep;
        if(elapsed<purseOutFrames.size()*transitionStep)
            return purseOutFrames[elapsed/transitionStep].get();
        idleStart=now;
        purseAt=now+(6+now%7)*idleFrames.size()*idleStep;
    }
    return idleFrames[((now-idleStart)/idleStep)%idleFrames.size()].get();
}
void character(ULONGLONG now){
    currentFrame.render(animationFrame(now));
    memcpy(output+offsetY*width,currentFrame.pixels.data(),currentFrame.pixels.size()*sizeof(ARGB));
}

DWORD pressed[256];
// 垫内预留鼠标轮廓和包边，中心点在余下范围内移动。
constexpr float padY=196, padW=86, padH=88, mouseZoom=.39f;
constexpr float mouseLeft=15,mouseRight=padW-15,mouseCenter=padW/2;
constexpr float mouseTop=padY+21,mouseBottom=padY+padH-21;
float boardWidth(bool game){return game?140.f:210.f;}
float boardLeft(bool game){return (320-boardWidth(game)-(mode==keyboardOnly?0:padW))/2;}
float padLeft(bool game){return boardLeft(game)+boardWidth(game);}
float mouseX=mouseCenter,mouseY=240;
struct MouseMotion {
    POINT last{};
    bool ready=false;
    DWORD moved=0;
    float x=mouseCenter,y=240;
    void update(POINT p,DWORD now){
        if(now-moved>=700){x=mouseCenter;y=240;}
        if(ready && (p.x!=last.x || p.y!=last.y)){
            x=std::clamp(x+(p.x-last.x)*.08f,mouseLeft,mouseRight);
            y=std::clamp(y+(p.y-last.y)*.08f,mouseTop,mouseBottom);
            moved=now;
        }
        last=p;
        ready=true;
    }
} mouseMotion;
bool lit(int vk,DWORD now){
    return (GetAsyncKeyState(vk)&0x8000) || (pressed[vk] && now-pressed[vk]<180);
}

void surface(Graphics &g,GraphicsPath &shape,int y1,int y2,ARGB a,ARGB b,ARGB edge,float size){
    LinearGradientBrush fill(Point(0,y1),Point(0,y2),Color(a),Color(b));
    Pen line(Color(edge),size);
    line.SetLineJoin(LineJoinRound);
    g.FillPath(&fill,&shape);
    g.DrawPath(&line,&shape);
}
// 关闭跟随主题时沿用若梦兔原配色。主题开启时从 RMT 的控件和文字色生成同一套设备配色。
struct DevicePalette {
    ARGB accent=0xff9873ce, outline=0xff704573, panel=0xfffffbfa, key=0xfffffaff;
    ARGB label=0xff513657, special=0xffefe4ff, shade=0xffd0b1ef, tint=0xffffcde2;
    ARGB trigger=0xffffa5c7, paw=0xffeb84ae, pressed=0xffffc454, pressedText=0xff513657;
    ARGB indicator=0xffffb553, shine=0xfffffaff;
    ARGB xbox[4]={0xffffe395,0xffffb7cc,0xffb3efcf,0xffaddfff};
    ARGB sony[4]={0xff319e88,0xffdb5780,0xff3982d2,0xffa563c4};
} colors;
float lightness(ARGB c){
    auto channel=[](unsigned v){
        float t=(v&255)/255.f;
        return t<=.04045f?t/12.92f:powf((t+.055f)/1.055f,2.4f);
    };
    return .2126f*channel(c>>16)+.7152f*channel(c>>8)+.0722f*channel(c);
}
float contrast(ARGB a,ARGB b){
    float x=lightness(a),y=lightness(b);
    return (std::max(x,y)+.05f)/(std::min(x,y)+.05f);
}
ARGB readable(ARGB fg,ARGB bg,float target=4.5f){
    if(contrast(fg,bg)>=target)return fg;
    return lightness(bg)>.179f?0xff000000:0xffffffff;
}
void applyColors(unsigned rgb,const unsigned *extra){
    DevicePalette p;
    p.accent=0xff000000|rgb;
    if(extra){
        ARGB soft=extra[0],window=extra[1],key=extra[2],border=extra[3],text=extra[4];
        ARGB onAccent=extra[5],indicator=extra[6];
        p.panel=mix(window,key,120);
        p.key=mix(key,window,28);
        p.label=readable(text,p.key);
        p.special=mix(soft,key,70);
        if(contrast(p.special,p.label)<4.5f)p.special=mix(key,p.label,24);
        p.outline=mix(mix(border,p.accent,144),p.label,105);
        p.shade=mix(soft,p.accent,90);
        p.tint=mix(window,p.accent,55);
        p.trigger=mix(key,p.accent,52);
        p.paw=mix(p.accent,p.label,32);
        if(contrast(p.paw,p.panel)<3.f)p.paw=mix(p.accent,p.label,140);
        p.pressed=contrast(p.accent,p.key)>=2.f?p.accent:mix(p.accent,p.label,128);
        p.pressedText=readable(onAccent,p.pressed);
        p.indicator=indicator;
        p.shine=mix(p.panel,0xffffffff,129);
        for(int i=0;i<4;i++){
            p.xbox[i]=mix(key,p.xbox[i],65);
            if(contrast(p.xbox[i],p.label)<4.5f)p.xbox[i]=key;
            p.sony[i]=mix(p.sony[i],p.label,96);
            if(contrast(p.sony[i],key)<3.f)p.sony[i]=p.label;
        }
    }
    // 配置下发时一并刷新桌垫、外壳和键帽，主色相同的主题也可能使用不同底色。
    keyboard.reset();
    colors=p;
}
// 坐标均为外设画布上的脚底位置。短按由原始输入补齐，长按不重复起跳。
bool ps5=false,showMini=true;
struct MiniPet {
    bool held[256+16]{},rawHeld[256]{};
    int recent=0,target=-1,pending=-1;
    PointF pos,goal,next;
    float remaining=0,duration=0,height=0;
    DWORD lastInput=0,restAt=0;
    int spot=0;
    bool resting=false;

    void input(int vk,bool down){
        if(!showMini)return;
        if(down && !rawHeld[vk])recent=vk;
        rawHeld[vk]=down;
    }
    void button(int id,bool down,float x,float y){
        if(!showMini)return;
        PointF feet(std::clamp(x,16.f,304.f),y);
        if(down){
            // 同一帧多个键亮起时，优先响应最后一次实际按下的键。
            if(id==recent || (!held[id] && pending!=recent)){
                pending=id;
            }
            if(target==id)goal=feet;
            if(pending==id)next=feet;
        }
        held[id]=down;
    }
    PointF rest() const {
        if(mode==4){
            const PointF places[]={{160,175},{82,126},{160,ps5?215.f:175.f},{238,126}};
            return places[spot];
        }
        bool game=mode==3;
        float left=boardLeft(game),w=boardWidth(game);
        const PointF places[]={{left+w*.5f,padY},{left+20,padY},
            {left+w-20,padY},{left+w*.5f,316}};
        return places[spot];
    }
    void jump(PointF to,float seconds,float lift){
        goal=to;
        remaining=duration=seconds;
        height=lift;
    }
    void draw(Graphics &g,DWORD now,float dt){
        if(idleFrames.empty())return;
        auto tick=GetTickCount64();
        if(!resting && target<0){
            pos=goal=rest();
            resting=true;
            restAt=now;
        }
        recent=0;
        if(pending>=0 && (resting || remaining<=0)){
            target=pending;
            pending=-1;
            resting=false;
            lastInput=now;
            jump(next,.16f,17);
        }
        if(std::any_of(std::begin(held),std::end(held),[](bool b){return b;}))lastInput=now;
        if(!resting && now-lastInput>=3000){
            resting=true;
            target=-1;
            restAt=now;
            idleStart=tick;
            purseAt=idleStart+2*idleFrames.size()*idleStep;
            jump(rest(),.35f,28);
        }else if(resting && now-restAt>=5800 && (purseFrames.empty() || tick<purseAt)){
            spot=(spot+1)%4;
            restAt=now;
            jump(rest(),.42f,30);
        }
        // 连按只保留最新目标，落地后再起跳，避免连续输入时悬空。
        float lift=0;
        if(remaining>0){
            float step=std::min(dt/remaining,1.f);
            pos.X+=(goal.X-pos.X)*step;
            pos.Y+=(goal.Y-pos.Y)*step;
            remaining=std::max(0.f,remaining-dt);
            float t=remaining/duration;
            lift=4*height*t*(1-t);
        }else pos=goal;
        Bitmap *frame=resting?animationFrame(tick):idleFrames[(tick/idleStep)%idleFrames.size()].get();
        constexpr float zoom=.132f;
        oval(g,0x45000000,pos.X,pos.Y,10-lift*.2f,1.6f);
        g.DrawImage(frame,RectF(pos.X-anchorX*zoom,pos.Y-anchorY*zoom-lift,cell*zoom,cell*zoom));
    }
} mini;

void drawMouse(Graphics &g,DWORD now){
    auto state=g.Save();g.TranslateTransform(padLeft(mode==3)+mouseX,mouseY);
    g.ScaleTransform(mouseZoom,mouseZoom);
    GraphicsPath shell;
    shell.AddBezier(0,-42,22,-42,27,-32,26,-15);
    shell.AddBezier(26,-15,25,1,29,5,29,18);
    shell.AddBezier(29,18,29,36,15,43,0,43);
    shell.AddBezier(0,43,-15,43,-29,36,-29,18);
    shell.AddBezier(-29,18,-29,5,-25,1,-26,-15);
    shell.AddBezier(-26,-15,-27,-32,-22,-42,0,-42);
    shell.CloseFigure();
    surface(g,shell,-43,45,colors.shade,colors.tint,colors.outline,2.6f);
    oval(g,colors.panel,0,15,26,24);
    for(int i=0;i<2;i++){
        auto side=g.Save();
        if(!i)g.ScaleTransform(-1,1);
        // 分隔线两侧独立裁剪，缩小时抗锯齿不能把按下色带到另一侧。
        g.SetClip(RectF(0,-44,30,48),CombineModeIntersect);
        int vk=i?VK_RBUTTON:VK_LBUTTON;
        bool down=lit(vk,now);
        GraphicsPath cap;
        int y=down?-36:-41;
        cap.AddBezier(2,y,22,y,26,-31,26,-17);
        cap.AddLine(26,-17,25,-5);
        cap.AddBezier(25,-5,18,2,10,2,2,-2);
        cap.CloseFigure();
        surface(g,cap,-41,2,down?mix(colors.pressed,colors.key,56):colors.panel,down?colors.pressed:colors.shade,colors.outline,1.9f);
        Pen highlight(Color(colors.shine),2.5f);
        g.DrawBezier(&highlight,6,y+4,14,y+4,18,y+7,20,y+10);
        g.Restore(side);
    }
    box(g,colors.outline,-2,-41,4,40,2);
    box(g,colors.outline,-5,-32,10,22,5);
    bool middle=lit(VK_MBUTTON,now);
    box(g,middle?colors.pressed:colors.trigger,-3,-30,6,18,3);
    Pen groove(Color(colors.shine),1.1f);
    for(int y=-26;y<-14;y+=4)g.DrawLine(&groove,-2,y,2,y);
    if(working)box(g,colors.indicator,-6,23,12,3,1.5f);
    g.Restore(state);
}
// 键盘与独立鼠标垫共用上下边界，交界处共用一条描边。
void drawDesk(Graphics &g,bool game){
    float x=boardLeft(game),w=boardWidth(game),padX=padLeft(game);
    bool withMouse=mode!=keyboardOnly;
    box(g,colors.outline,x,padY,w+(withMouse?padW:0),padH,7);
    if(withMouse){
        box(g,mix(colors.panel,colors.shade,125),padX+0.75f,padY+1.5f,padW-2.25f,padH-3,6);
        box(g,mix(colors.tint,colors.accent,30),padX+2.25f,padY+3,padW-5.25f,padH-6,5);
    }
    float innerWidth=w-(withMouse?2.25f:3.f);
    box(g,mix(colors.shade,colors.outline,96),x+1.5f,padY+1.5f,innerWidth,padH-3,6);
    box(g,mix(colors.panel,colors.shade,105),x+1.5f,padY+1.5f,innerWidth,padH-5,6);
}
// 小键帽上的系统图标按实际键宽绘制，避免字体回退或符号撑满整个键帽。
bool hasKeySymbol(int vk){
    return vk==VK_BACK || vk==VK_APPS || vk==VK_SNAPSHOT || vk==VK_SCROLL || vk==VK_PAUSE
        || vk==VK_INSERT || vk==VK_DELETE || (vk>=VK_PRIOR && vk<=VK_DOWN);
}
void keySymbol(Graphics &g,int vk,float cx,float cy,ARGB ink,ARGB face){
    auto saved=g.Save();
    g.TranslateTransform(cx,cy);
    Pen pen(Color(ink),1.05f);
    pen.SetLineJoin(LineJoinRound);
    pen.SetStartCap(LineCapRound);
    pen.SetEndCap(LineCapRound);
    if(vk==VK_BACK){
        PointF path[]={{-5,0},{-2.5f,-3},{5,-3},{5,3},{-2.5f,3}};
        g.DrawPolygon(&pen,path,5);
        g.DrawLine(&pen,0.f,-1.25f,2.5f,1.25f);
        g.DrawLine(&pen,0.f,1.25f,2.5f,-1.25f);
    }else if(vk==VK_SNAPSHOT){
        PointF camera[]={{-3.2f,-1.7f},{-1.7f,-1.7f},{-1,-2.8f},{1,-2.8f},
                         {1.7f,-1.7f},{3.2f,-1.7f},{3.2f,2.5f},{-3.2f,2.5f}};
        g.DrawPolygon(&pen,camera,8);
        g.DrawEllipse(&pen,-1.1f,-.8f,2.2f,2.2f);
    }else if(vk==VK_SCROLL){
        g.DrawArc(&pen,-1.65f,-3.1f,3.3f,4.6f,180.f,180.f);
        g.DrawRectangle(&pen,-2.5f,-.8f,5.f,3.7f);
        g.DrawLine(&pen,0.f,.8f,0.f,1.4f);
    }else if(vk==VK_PAUSE){
        for(float x:{-1.5f,1.5f})box(g,ink,x-.8f,-2.7f,1.6f,5.4f,.45f);
    }else if(vk==VK_INSERT){
        // Fluent System Icons / Text Add 20 Regular，针对小键帽加粗。许可见 Docs/Licenses/Fluent-System-Icons.txt。
        PointF stem[]={{-3.4f,-2.f},{-3.4f,-3.f},{.8f,-3.f},{.8f,-2.f}};
        g.DrawLines(&pen,stem,4);
        g.DrawLine(&pen,-1.3f,-3.f,-1.3f,2.6f);
        g.DrawLine(&pen,-2.2f,2.6f,-.6f,2.6f);
        oval(g,ink,1.7f,1.6f,2.15f,2.15f);
        Pen mark(Color(face),.74f);
        g.DrawLine(&mark,.4f,1.6f,3.f,1.6f);
        g.DrawLine(&mark,1.7f,.3f,1.7f,2.9f);
    }else if(vk==VK_DELETE){
        PointF bin[]={{-2.2f,-1.6f},{-1.8f,2.8f},{1.8f,2.8f},{2.2f,-1.6f}};
        g.DrawLines(&pen,bin,4);
        g.DrawLine(&pen,-2.9f,-1.7f,2.9f,-1.7f);
        g.DrawLine(&pen,-.9f,-3.f,.9f,-3.f);
        g.DrawLine(&pen,0.f,-.1f,0.f,1.3f);
    }else if(vk==VK_PRIOR || vk==VK_NEXT){
        if(vk==VK_NEXT)g.ScaleTransform(1.f,-1.f);
        for(float y:{-2.5f,.4f}){
            PointF chevron[]={{-2.5f,y+2},{0,y},{2.5f,y+2}};
            g.DrawLines(&pen,chevron,3);
        }
    }else if(vk==VK_END){
        g.DrawLine(&pen,-3.f,0.f,1.f,0.f);
        PointF end[]={{-.7f,-2},{1.3f,0},{-.7f,2}};
        g.DrawLines(&pen,end,3);
        g.DrawLine(&pen,3.f,-2.6f,3.f,2.6f);
    }else if(vk>=VK_LEFT && vk<=VK_DOWN){
        g.RotateTransform((vk-VK_UP)*90.f);
        g.DrawLine(&pen,0.f,2.7f,0.f,-2.6f);
        PointF arrow[]={{-2.4f,-.3f},{0,-2.7f},{2.4f,-.3f}};
        g.DrawLines(&pen,arrow,3);
    }else if(vk==VK_HOME){
        g.ScaleTransform(.84f,.84f);
        PointF roof[]={{-3.3f,-.3f},{0,-3.2f},{3.3f,-.3f}};
        PointF house[]={{-2.5f,-.9f},{-2.5f,2.8f},{2.5f,2.8f},{2.5f,-.9f}};
        g.DrawLines(&pen,roof,3);
        g.DrawLines(&pen,house,4);
        g.DrawLine(&pen,0.f,1.f,0.f,2.6f);
    }else{
        for(float y:{-2.f,0.f,2.f})g.DrawLine(&pen,-2.65f,y,2.65f,y);
    }
    g.Restore(saved);
}
void board(Graphics &g,DWORD now,float dt) {
    bool game=mode==3;
    if(mode!=keyboardOnly){
        POINT p{};
        if(GetCursorPos(&p))mouseMotion.update(p,now);
        mouseX=approach(mouseX,mouseMotion.x,dt);
        mouseY=approach(mouseY,mouseMotion.y,dt);
    }
    // 底图按物理像素对齐，奇数宽度时保留半像素偏移，确保高亮与原键帽重合。
    const int matTop=width/2;
    static int layout;
    bool rebuild=!keyboard || layout!=mode;
    if(rebuild){
        layout=mode;
        keyboard.reset(new Bitmap(width,width-matTop,PixelFormat32bppPARGB));
    }
    std::unique_ptr<Graphics> base;
    if(rebuild){
        base.reset(new Graphics(keyboard.get()));
        base->SetSmoothingMode(SmoothingModeAntiAlias);
        base->SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
        base->Clear(Color(0,0,0,0));
        base->TranslateTransform(0,(REAL)-matTop);
        base->ScaleTransform(scale,scale);
        drawDesk(*base,game);
    }
    auto drawKeys=[&](Graphics &target,bool background){
        auto transform=target.Save();
        if(game){
            target.TranslateTransform(boardLeft(game)+1.f,109.f);
            target.ScaleTransform(.57f,.54f);
        }else target.TranslateTransform(boardLeft(game)-9.f,0);
        auto key=[&](int vk,float x,float y,float w,float h,const wchar_t *name){
            bool active=!background && (lit(vk,now) ||
                (game && vk==VK_LSHIFT && lit(VK_RSHIFT,now)) ||
                (game && vk==VK_LCONTROL && lit(VK_RCONTROL,now)));
            if(!background){
                float cx=x+w/2;
                mini.button(vk,active,boardLeft(game)+(game?1+.57f*cx:cx-9),game?109+.54f*y:y);
                if(!active)return;
            }
            float depth=game?2.f:1.f, faceY=y+(active?depth:0);
            box(target,colors.outline,x-1,y-1,w+2,h+2+depth,game?3.f:2.f);
            box(target,active?colors.pressed:((game && (vk==87 || vk==65 || vk==83 || vk==68))?colors.special:colors.key),x,faceY,w,h,game?2.f:1.4f);
            ARGB ink=active?colors.pressedText:colors.label;
            if(!game && hasKeySymbol(vk)){
                keySymbol(target,vk,x+w/2,faceY+h/2,ink,active?colors.pressed:colors.key);
            }else if(game){
                text(target,name,x+w/2,faceY+h*.48f,std::min(h*.70f,w*1.35f/wcslen(name)),ink);
            }else{
                // 单字符尽量填满键帽，多字符仅收窄横向排版。
                auto saved=target.Save();
                bool functionKey=vk>=VK_F1 && vk<=VK_F12;
                float size=functionKey?8.3f:wcslen(name)==1?9.1f:8.f;
                float squeeze=functionKey?.69f:std::min(1.f,(w-1.f)/(size*.7f*wcslen(name)));
                target.TranslateTransform(x+w/2,faceY+h*.48f);
                target.ScaleTransform(squeeze,1.f);
                text(target,name,0,0,size,ink);
                target.Restore(saved);
            }
        };
        if(game){
            // 保持左手键区的行错位，左右 Ctrl 和 Shift 各共用一个键帽。
            auto row=[&](const wchar_t *letters,float x,float y){
                for(;*letters;++letters,x+=35){
                    wchar_t label[]={*letters,0};
                    key(*letters,x+1.5f,y,28,25,label);
                }
            };
            key(VK_ESCAPE,7,169,39,25,L"Esc");
            key(VK_OEM_3,51.5f,169,28,25,L"~");
            row(L"1234",85,169);
            key(VK_TAB,7,199,44,25,L"Tab");
            row(L"QWERT",55,199);
            row(L"ASDFG",60,229);
            key(VK_LSHIFT,7,259,54,25,L"Shift");
            row(L"ZXCVB",65,259);
            key(VK_LCONTROL,7,289,54,25,L"Ctrl");
            key(VK_SPACE,65,289,171,25,L"Space");
        }else{
            // 每行 15 个主键位和 3 个导航键位，空位只占宽度。
            struct Key { int vk; const wchar_t *name; int span=1; };
            static const Key rows[][18]={
                {{27,L"Esc"},{112,L"F1"},{113,L"F2"},{114,L"F3"},{115,L"F4"},{116,L"F5"},{117,L"F6"},{118,L"F7"},{119,L"F8"},{120,L"F9"},{121,L"F10"},{122,L"F11"},{123,L"F12"},{0,nullptr,2},{44,L"Prt"},{145,L"Scr"},{19,L"Pau"}},
                {{192,L"~"},{49,L"1"},{50,L"2"},{51,L"3"},{52,L"4"},{53,L"5"},{54,L"6"},{55,L"7"},{56,L"8"},{57,L"9"},{48,L"0"},{189,L"-"},{187,L"="},{VK_BACK,L"Back",2},{VK_INSERT,L"Ins"},{VK_HOME,L"Home"},{33,L"Pg↑"}},
                {{9,L"Tab",2},{81,L"Q"},{87,L"W"},{69,L"E"},{82,L"R"},{84,L"T"},{89,L"Y"},{85,L"U"},{73,L"I"},{79,L"O"},{80,L"P"},{219,L"["},{221,L"]"},{220,L"\\"},{VK_DELETE,L"Del"},{35,L"End"},{34,L"Pg↓"}},
                {{20,L"Caps",2},{65,L"A"},{83,L"S"},{68,L"D"},{70,L"F"},{71,L"G"},{72,L"H"},{74,L"J"},{75,L"K"},{76,L"L"},{186,L";"},{222,L"'"},{13,L"Enter",2}},
                {{160,L"Shift",2},{90,L"Z"},{88,L"X"},{67,L"C"},{86,L"V"},{66,L"B"},{78,L"N"},{77,L"M"},{188,L","},{190,L"."},{191,L"/"},{161,L"Shift",3},{0,nullptr},{38,L"↑"}},
                {{162,L"Ctrl",2},{91,L"Win"},{164,L"Alt"},{32,L"Space",6},{165,L"Alt"},{92,L"Win"},{VK_APPS,L"App"},{163,L"Ctrl",2},{37,L"←"},{40,L"↓"},{39,L"→"}}
            };
            constexpr float pitch=11.25f;
            for(int r=0;r<6;r++){
                float x=13.5f;
                for(auto &k:rows[r]){
                    // 将功能行的空余键位分给 F1～F12，所有功能键使用相同字号与字宽。
                    float advance=pitch*k.span;
                    if(r==0 && k.vk>=VK_F1 && k.vk<=VK_F12)advance+=1.5f;
                    if(r==0 && !k.vk)advance-=18.f;
                    if(k.vk)key(k.vk,x,202.f+13*r,advance-1.35f,10.f,k.name);
                    x+=advance;
                }
            }
        }
        target.Restore(transform);
    };
    if(rebuild){
        drawKeys(*base,true);
        base.reset();
    }
    auto state=g.Save();
    g.ResetTransform();
    g.DrawImage(keyboard.get(),0,offsetY+matTop,width,width-matTop);
    g.Restore(state);
    drawKeys(g,false);
    if(mode!=keyboardOnly)drawMouse(g,now);
}
// 显示布局仅跟随「手柄映射」，按键按相同物理位置显示。
void stick(Graphics &g,float x,float y,SHORT rawX,SHORT rawY,bool down,bool right){
    float dx=rawX/32768.f,dy=-rawY/32768.f;
    if(dx*dx+dy*dy<.04f)dx=dy=0;
    oval(g,colors.outline,x,y+1,23,23);
    oval(g,colors.panel,x,y,21,21);
    oval(g,colors.shade,x,y,18,18);
    x+=dx*6;y+=dy*6;
    mini.button(270+right,down,x,y-14);
    oval(g,colors.outline,x,y+1,16,16);
    oval(g,down?colors.pressed:colors.panel,x,y,14,14);
    ARGB padColor=down?colors.pressedText:colors.paw;
    oval(g,padColor,x,y+4,6.8f,4.8f);
    for(int i=-1;i<=1;i++)oval(g,padColor,x+i*6,y-5+abs(i)*2,2.5f,3);
}
void dpad(Graphics &g,float x,float y,WORD bits){
    auto state=g.Save();
    g.TranslateTransform(x,y);
    if(!ps5){
        oval(g,colors.outline,0,0,22,22);
        oval(g,colors.shade,0,0,20,20);
    }
    constexpr WORD dirs[]={XINPUT_GAMEPAD_DPAD_UP,XINPUT_GAMEPAD_DPAD_RIGHT,
                           XINPUT_GAMEPAD_DPAD_DOWN,XINPUT_GAMEPAD_DPAD_LEFT};
    int index=0;
    for(auto dir:dirs){
        GraphicsPath key;
        int end=ps5?-4:0;
        Point polygon[]={{-7,-19},{7,-19},{7,-9},{0,end},{-7,-9}};
        key.AddPolygon(polygon,5);
        bool on=(bits&dir)!=0;
        mini.button(256+index,on,x+13*sinf(index*pi/2),y-13*cosf(index*pi/2)-6);
        ++index;
        surface(g,key,-21,1,on?colors.pressed:colors.panel,on?colors.pressed:colors.trigger,colors.outline,1.5f);
        Point arrow[]={{-3,-12},{0,-16},{3,-12}};
        SolidBrush icon(Color(on?colors.pressedText:colors.label));
        g.FillPolygon(&icon,arrow,3);
        g.RotateTransform(90);
    }
    g.Restore(state);
}
void faceKeys(Graphics &g,float cx,float cy,WORD bits){
    constexpr WORD masks[]={XINPUT_GAMEPAD_Y,XINPUT_GAMEPAD_B,XINPUT_GAMEPAD_A,XINPUT_GAMEPAD_X};
    for(int i=0;i<4;i++){
        float x=cx+21*sinf(i*pi/2),y=cy-21*cosf(i*pi/2);
        bool on=(bits&masks[i])!=0;
        mini.button(260+i,on,x,y-10);
        oval(g,colors.outline,x,y+1,11.4f,11.4f);
        oval(g,colors.panel,x,y,10,10);
        oval(g,on?colors.pressed:(ps5?colors.panel:colors.xbox[i]),x,y+.6f,on?10.f:9.f,on?10.f:9.f);
        if(!ps5){
            wchar_t name[]={L"YBAX"[i],0};
            text(g,name,x,y-.5f,14,on?colors.pressedText:colors.label);
            continue;
        }
        Pen symbol(Color(on?colors.pressedText:colors.sony[i]),2.1f);
        if(i==0){
            PointF tri[]={{x,y-6},{x+6,y+4},{x-6,y+4}};
            g.DrawPolygon(&symbol,tri,3);
        }else if(i==1)g.DrawEllipse(&symbol,x-5,y-5,10.f,10.f);
        else if(i==2){
            g.DrawLine(&symbol,x-5,y-5,x+5,y+5);
            g.DrawLine(&symbol,x+5,y-5,x-5,y+5);
        }else g.DrawRectangle(&symbol,x-4.5f,y-4.5f,9.f,9.f);
    }
}
// 扳机显示模拟行程，肩键独立显示按下深度。两者不与正面外壳共用可见区域。
void shoulder(Graphics &g,bool right,bool down,BYTE value){
    float x=right?238.f:82.f;
    mini.button(264+right,down,x,149);
    mini.button(266+right,value>XINPUT_GAMEPAD_TRIGGER_THRESHOLD,x,126);
    float travel=value/255.f;
    const wchar_t *trigger=ps5?(right?L"R2":L"L2"):(right?L"RT":L"LT");
    const wchar_t *bumper=ps5?(right?L"R1":L"L1"):(right?L"RB":L"LB");
    box(g,colors.outline,x-25,126,50,32,11);
    box(g,colors.panel,x-23,128,46,26,9);
    text(g,trigger,x,136,12,colors.label);
    box(g,colors.shade,x-16,144,32,3,1.5f);
    if(value){
        float length=std::max(3.f,32*travel);
        box(g,colors.pressed,x-16,144,length,3,1.5f);
    }
    float y=down?154.f:151.f;
    box(g,colors.outline,x-34,149,68,38,12);
    box(g,down?colors.pressed:colors.trigger,x-31.5f,y,63,22,9);
    text(g,bumper,x,y+10.5f,14,down?colors.pressedText:colors.label);
}
void drawController(Graphics &g,const XINPUT_GAMEPAD &p){
    auto bits=p.wButtons;
    shoulder(g,false,(bits&XINPUT_GAMEPAD_LEFT_SHOULDER)!=0,p.bLeftTrigger);
    shoulder(g,true,(bits&XINPUT_GAMEPAD_RIGHT_SHOULDER)!=0,p.bRightTrigger);
    GraphicsPath shell;
    if(ps5){
        shell.AddBezier(160,175,127,175,90,174,73,177);
        shell.AddBezier(73,177,45,180,34,232,29,270);
        shell.AddBezier(29,270,23,322,47,324,69,290);
        shell.AddBezier(69,290,87,262,98,266,160,266);
        shell.AddBezier(160,266,222,266,233,262,251,290);
        shell.AddBezier(251,290,273,324,297,322,291,270);
        shell.AddBezier(291,270,286,232,275,180,247,177);
        shell.AddBezier(247,177,230,174,193,175,160,175);
        surface(g,shell,172,314,colors.panel,colors.tint,colors.outline,2.6f);
        GraphicsPath middle;
        middle.AddBezier(94,177,113,212,92,241,60,300);
        middle.AddBezier(60,300,94,255,113,268,160,268);
        middle.AddBezier(160,268,207,268,226,255,260,300);
        middle.AddBezier(260,300,228,241,207,212,226,177);
        middle.CloseFigure();
        surface(g,middle,177,281,colors.special,colors.shade,colors.outline,2.f);
        GraphicsPath touch;
        touch.AddBezier(113,179,128,177,192,177,207,179);
        touch.AddBezier(207,179,201,213,199,218,190,218);
        touch.AddLine(190,218,130,218);
        touch.AddBezier(130,218,121,218,119,213,113,179);
        surface(g,touch,175,220,colors.panel,colors.key,colors.outline,2);
        Pen stripe(Color(colors.accent),2.f);
        stripe.SetLineCap(LineCapRound,LineCapRound,DashCapRound);
        g.DrawLine(&stripe,132,215,188,215);
        for(int row=0;row<2;row++)
            for(int j=-2;j<=2;j++)oval(g,colors.outline,159.f+5*j+2*row,226.f+4*row,1,1);
        box(g,working?colors.indicator:colors.outline,151,244,18,4,2);
    }else{
        shell.AddBezier(160,180,111,180,80,166,62,184);
        shell.AddBezier(62,184,41,204,29,260,33,289);
        shell.AddBezier(33,289,36,318,57,318,76,292);
        shell.AddBezier(76,292,94,266,115,279,160,279);
        shell.AddBezier(160,279,205,279,226,266,244,292);
        shell.AddBezier(244,292,263,318,284,318,287,289);
        shell.AddBezier(287,289,291,260,279,204,258,184);
        shell.AddBezier(258,184,240,166,209,180,160,180);
        surface(g,shell,172,315,colors.panel,colors.shade,colors.outline,2.6f);
        oval(g,colors.outline,160,203,13,13);
        oval(g,colors.panel,160,203,11,11);
        oval(g,working?colors.indicator:colors.accent,160,203,7,7);
    }
    // 掌托内侧的分色线沿握把弧度收尾，避免干扰面键。
    for(int side:{-1,1}){
        auto s=g.Save();
        if(side>0){g.TranslateTransform(320,0);g.ScaleTransform(-1,1);}
        Pen edge(Color(mix(colors.outline,colors.panel,135)),1.6f);
        edge.SetLineCap(LineCapRound,LineCapRound,DashCapRound);
        if(ps5)g.DrawBezier(&edge,39,263,42,250,65,256,84,236);
        else g.DrawBezier(&edge,44,222,46,252,73,246,89,282);
        Pen gleam(Color(colors.shine),3.f);
        gleam.SetLineCap(LineCapRound,LineCapRound,DashCapRound);
        if(ps5)g.DrawBezier(&gleam,37,278,35,302,44,313,58,292);
        else g.DrawBezier(&gleam,41,276,39,300,51,310,67,290);
        g.Restore(s);
    }
    for(int i=0;i<2;i++){
        float x=160.f+(i?1.f:-1.f)*(ps5?55.f:28.f),y=ps5?194.f:214.f;
        bool down=(bits&(i?XINPUT_GAMEPAD_START:XINPUT_GAMEPAD_BACK))!=0;
        mini.button(268+i,down,x,y-9);
        oval(g,down?colors.pressed:colors.outline,x,y,ps5?5.f:9.f,9.f);
        Pen line(Color(bits&(i?XINPUT_GAMEPAD_START:XINPUT_GAMEPAD_BACK)?colors.pressedText:colors.key),1.3f);
        if(ps5)g.DrawLine(&line,x,y-4,x,y+4);
        else if(i)for(int n=-1;n<=1;n++)g.DrawLine(&line,x-4,y+n*3.f,x+4,y+n*3.f);
        else g.DrawRectangle(&line,x-4,y-3,8.f,6.f);
    }
    stick(g,ps5?116.f:82.f,ps5?242.f:213.f,p.sThumbLX,p.sThumbLY,bits&XINPUT_GAMEPAD_LEFT_THUMB,false);
    stick(g,ps5?204.f:198.f,ps5?242.f:249.f,p.sThumbRX,p.sThumbRY,bits&XINPUT_GAMEPAD_RIGHT_THUMB,true);
    dpad(g,ps5?74.f:122.f,ps5?211.f:249.f,bits);
    faceKeys(g,ps5?246.f:238.f,215,bits);
}
XINPUT_STATE pad{};
int slot=-1;
DWORD scanAt;
void controller(Graphics &g,DWORD now){
    if(slot>=0 && XInputGetState(slot,&pad)!=ERROR_SUCCESS){slot=-1;pad={};}
    if(slot<0 && (!scanAt || (LONG)(now-scanAt)>=0)){
        scanAt=now+900;
        for(int i=0;i<4;i++)if(XInputGetState(i,&pad)==ERROR_SUCCESS){slot=i;break;}
    }
    drawController(g,pad.Gamepad);
}
}
extern "C" void desk_close(){
    idleFrames.clear();
    purseInFrames.clear();
    purseFrames.clear();
    purseOutFrames.clear();
    currentFrame=ScaledFrame{};
    keyboard.reset();
    delete canvas;
    if(token)GdiplusShutdown(token);
}
// 宿主预留最大缓冲区，模式切换只重建位图视图，无需重新解码动画。
extern "C" int desk_fit(int normal,int enlarged){
    int size=(mode==2 || mode==3 || mode==keyboardOnly)?enlarged:normal;
    if(width==size)return width;
    auto next=std::make_unique<Bitmap>(size,size+offsetY,size*4,PixelFormat32bppPARGB,(BYTE*)output);
    if(next->GetLastStatus()!=Ok)return width;
    delete canvas;
    canvas=next.release();
    width=size;
    scale=size/320.f;
    keyboard.reset();
    currentFrame.source=nullptr;
    return width;
}
extern "C" void desk_peripheral(){
    peripheral=true;
    mode=0; // 收到首次配置后再绘制，避免短暂显示错误的外设。
}
extern "C" int desk_init(const wchar_t *dir,BYTE *pixels,int size,int padTop){
    GdiplusStartupInput init;
    if(GdiplusStartup(&token,&init,nullptr)!=Ok)return 0;
    output=(ARGB*)pixels;width=size;offsetY=padTop;
    scale=size/320.f;top=(float)padTop;
    canvas=new Bitmap(size,size+padTop,size*4,PixelFormat32bppPARGB,pixels);
    if(canvas->GetLastStatus()!=Ok)return 0;
    auto root=std::filesystem::path(dir).parent_path().parent_path()/L"Images"/L"Soft"/L"Pet2";
    if(!loadFrames(root/L"RMT_idle_Pink.png",6,3,idleFrames)){
        if(peripheral)return 1;
        desk_close();
        return 0;
    }
    // 附加动作缺失时仍可正常待机。
    if(loadFrames(root/L"RMT_IdleToEmptyPurse_5_Pink.png",5,1,purseInFrames) &&
       loadFrames(root/L"RMT_EmptyPurseToIdle_5_Pink.png",5,1,purseOutFrames))
        loadFrames(root/L"RMT_EmptyPurse_30_Loop_Pink.png",6,5,purseFrames);
    idleStart=GetTickCount64();
    purseAt=idleStart+2*idleFrames.size()*idleStep;
    return 1;
}
extern "C" void desk_command(const char *cmd,const char *name,float x,float){
    if(!_stricmp(cmd,"pet2")){
        int m;
        unsigned rgb;
        int layout=0,visible=1; // 旧版配置未传末尾开关时默认显示
        unsigned extra[7]{};
        int fields=sscanf_s(name,"%d,%*d,%*d,%x,%d,%x,%x,%x,%x,%x,%x,%x,%d",&m,&rgb,&layout,
            &extra[0],&extra[1],&extra[2],&extra[3],&extra[4],&extra[5],&extra[6],&visible);
        if(fields<2)return;
        for(auto &c:extra)c|=0xff000000;
        if(mode!=m || ps5!=(layout==1) || showMini!=(visible!=0))mini=MiniPet{};
        showMini=visible!=0;
        ps5=layout==1;
        m=peripheral?std::clamp(m,2,keyboardOnly):1;
        if(mode!=m){
            mouseMotion={};
            mouseX=mouseCenter;
            mouseY=240;
            mode=m;
            ZeroMemory(pressed,sizeof pressed);
        }
        applyColors(rgb,fields>=10?extra:nullptr);
    }else if(!_stricmp(cmd,"macro"))working=x!=0;
}
extern "C" void desk_input(HRAWINPUT h){
    if(mode!=2&&mode!=3&&mode!=keyboardOnly)return;
    RAWINPUT input{};
    UINT len=sizeof input;
    if(GetRawInputData(h,RID_INPUT,&input,&len,sizeof(RAWINPUTHEADER))==(UINT)-1)return;
    auto now=GetTickCount();
    if(input.header.dwType==RIM_TYPEKEYBOARD){
        auto k=input.data.keyboard;
        if(k.VKey>=255)return;
        int vk=k.VKey;
        if(vk==VK_SHIFT)vk=MapVirtualKeyW(k.MakeCode,MAPVK_VSC_TO_VK_EX);
        if(vk==VK_CONTROL)vk=k.Flags&RI_KEY_E0?VK_RCONTROL:VK_LCONTROL;
        if(vk==VK_MENU)vk=k.Flags&RI_KEY_E0?VK_RMENU:VK_LMENU;
        if(vk==VK_RETURN && (k.Flags&RI_KEY_E0))return;
        if(vk>=VK_NUMPAD0 && vk<=VK_DIVIDE)return;
        if(mode==3 && vk==VK_RSHIFT)vk=VK_LSHIFT;
        if(mode==3 && vk==VK_RCONTROL)vk=VK_LCONTROL;
        if(vk>0 && vk<256){
            bool down=!(k.Flags&RI_KEY_BREAK);
            mini.input(vk,down);
            if(down)pressed[vk]=now;
        }
    }else if(mode!=keyboardOnly && input.header.dwType==RIM_TYPEMOUSE){
        auto f=input.data.mouse.usButtonFlags;
        if(f&RI_MOUSE_LEFT_BUTTON_DOWN)pressed[VK_LBUTTON]=now;
        if(f&RI_MOUSE_RIGHT_BUTTON_DOWN)pressed[VK_RBUTTON]=now;
        if(f&RI_MOUSE_MIDDLE_BUTTON_DOWN)pressed[VK_MBUTTON]=now;
    }
}
extern "C" void desk_draw(float dt){
    DWORD now=GetTickCount();
    ZeroMemory(output,sizeof(ARGB)*width*(width+offsetY));
    if(!mode)return;
    if(mode==1){character(GetTickCount64());return;}
    Graphics g(canvas);
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    g.TranslateTransform(0,top);g.ScaleTransform(scale,scale);
    if(mode==4){g.TranslateTransform(0,5);controller(g,now);}
    else board(g,now,dt);
    if(showMini)mini.draw(g,now,dt);
}
