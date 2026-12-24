// 星梦书桌。坐标来自 1254×1254 原画，键位和高亮共享同一平面。
#define NOMINMAX
#include <windows.h>
#include <gdiplus.h>
#include <cmath>
#include <algorithm>
#include <cwchar>
#include <cstring>
using namespace Gdiplus;

namespace {
struct RectI { int x,y,w,h; };
struct Key { int vk,x,y,w; };
static const RectI layers[] = {
    {578,266,553,939},
    {242,258,757,981},
    {122,742,849,511},
    {259,673,573,156},
    {522,10,92,250},
    {716,20,153,255},
    {470,169,391,429},
    {514,413,190,85},
    {299,754,534,171},
    {247,738,137,76},
    {272,740,77,57},
    {255,748,44,43},
    {276,758,21,23},
    {273,657,293,116},
    {704,686,125,147},
    {878,225,110,99},
};
static const Key keys[] = {
    {27,392,115,28},
    {112,364,115,28},
    {113,336,115,28},
    {114,308,115,28},
    {115,280,115,28},
    {116,252,115,28},
    {117,224,115,28},
    {118,196,115,28},
    {119,168,115,28},
    {120,140,115,28},
    {121,112,115,28},
    {122,84,115,28},
    {123,56,115,28},
    {45,28,115,28},
    {46,0,115,28},
    {192,392,92,28},
    {49,364,92,28},
    {50,336,92,28},
    {51,308,92,28},
    {52,280,92,28},
    {53,252,92,28},
    {54,224,92,28},
    {55,196,92,28},
    {56,168,92,28},
    {57,140,92,28},
    {48,112,92,28},
    {189,84,92,28},
    {187,56,92,28},
    {8,0,92,56},
    {9,378,69,42},
    {81,350,69,28},
    {87,322,69,28},
    {69,294,69,28},
    {82,266,69,28},
    {84,238,69,28},
    {89,210,69,28},
    {85,182,69,28},
    {73,154,69,28},
    {79,126,69,28},
    {80,98,69,28},
    {219,70,69,28},
    {221,42,69,28},
    {220,0,69,42},
    {20,371,46,49},
    {65,343,46,28},
    {83,315,46,28},
    {68,287,46,28},
    {70,259,46,28},
    {71,231,46,28},
    {72,203,46,28},
    {74,175,46,28},
    {75,147,46,28},
    {76,119,46,28},
    {186,91,46,28},
    {222,63,46,28},
    {13,0,46,63},
    {160,371,23,49},
    {90,343,23,28},
    {88,315,23,28},
    {67,287,23,28},
    {86,259,23,28},
    {66,231,23,28},
    {78,203,23,28},
    {77,175,23,28},
    {188,147,23,28},
    {190,119,23,28},
    {191,91,23,28},
    {161,56,23,35},
    {38,28,23,28},
    {35,0,23,28},
    {162,378,0,42},
    {91,350,0,28},
    {164,308,0,42},
    {32,168,0,140},
    {165,140,0,28},
    {92,112,0,28},
    {163,84,0,28},
    {37,56,0,28},
    {40,28,0,28},
    {39,0,0,28},
};
ULONG_PTR token;
Bitmap *art[18], *canvas;
BYTE *frame, *background;
size_t frameBytes;
float scale, top, wrist, tap, press, mx, my, mouth, aimX, aimY;
DWORD actionAt, faceAt, aimAt, lipAt;
char action[32], face[32];
bool working;
DWORD held[256];
int target;
float approach(float from,float to,float dt,float time) {
    return from+(to-from)*(1.f-expf(-dt/time));
}
void setup(Graphics &g) {
    g.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    g.SetPixelOffsetMode(PixelOffsetModeHalf);
    g.SetSmoothingMode(SmoothingModeAntiAlias);
}
void transform(Graphics &g,float a=1,float b=0,float c=0,float d=1,float x=0,float y=0) {
    Matrix m(scale*a,scale*b,scale*c,scale*d,scale*x,top+scale*y);
    g.SetTransform(&m);
}
void layer(Graphics &g,int i) {
    const auto &r=layers[i];
    g.DrawImage(art[i],Rect(r.x,r.y,r.w,r.h),0,0,r.w,r.h,UnitPixel);
}
// 沿肘腕骨轴分配位移，靠近袖口的顶点固定。
void reach(Graphics &g,int i,float x,float y,float u,float v,float dx,float dy) {
    float den=u*u+v*v;
    u/=den;
    v/=den;
    transform(g,1+dx*u,dy*u,dx*v,1+dy*v,-dx*(x*u+y*v),-dy*(x*u+y*v));
    layer(g,i);
}
bool active(int vk,DWORD now) {
    return (GetAsyncKeyState(vk)&0x8000) || (held[vk] && now-held[vk]<108);
}
}

extern "C" void desk_close() {
    free(background);
    delete canvas;
    for(auto p:art) delete p;
    if(token) GdiplusShutdown(token);
}

extern "C" int desk_init(const wchar_t *dir,BYTE *pixels,int size,int pad) {
    GdiplusStartupInput input;
    if(GdiplusStartup(&token,&input,nullptr)!=Ok) return 0;
    top=(float)pad;
    scale=size/1254.f;
    canvas=new Bitmap(size,size+pad,size*4,PixelFormat32bppPARGB,pixels);
    if(canvas->GetLastStatus()!=Ok) return 0;
    for(int i=0;i<18;i++) {
        wchar_t file[MAX_PATH], name[16];
        if(i<16) swprintf_s(name,L"%d",i);
        else wcscpy_s(name,i==16 ? L"Keys" : L"Labels");
        if(_snwprintf_s(file,_countof(file),_TRUNCATE,L"%s\\..\\..\\Images\\Soft\\DeskPet\\%s.png",dir,name)<0) return 0;
        art[i]=new Bitmap(file);
        if(art[i]->GetLastStatus()!=Ok) return 0;
        int w=i<16 ? layers[i].w : (i==16 ? 420 : 1680);
        int h=i<16 ? layers[i].h : (i==16 ? 138 : 672);
        if(art[i]->GetWidth()!=(UINT)w || art[i]->GetHeight()!=(UINT)h) return 0;
    }
    // 尺寸与 DPI 在宿主启动时确定。底部四层始终在兔耳后方，只合成一次。
    frame=pixels;
    frameBytes=(size_t)size*(size+pad)*4;
    background=(BYTE *)malloc(frameBytes);
    if(!background) return 0;
    {
        Graphics g(canvas);
        setup(g);
        g.Clear(Color(0,0,0,0));
        transform(g);
        for(int i=0;i<4;i++) layer(g,i);
    }
    memcpy(background,frame,frameBytes);
    return 1;
}

extern "C" void desk_command(const char *cmd,const char *name,float x,float y) {
    DWORD now=GetTickCount();
    if(!_stricmp(cmd,"macro")) working=x!=0;
    if(!_stricmp(cmd,"lipsync")) { mouth=x; lipAt=now; }
    if(!_stricmp(cmd,"look_at")) { aimX=x; aimY=y; aimAt=now; }
    if(!_stricmp(cmd,"motion")) { strncpy_s(action,name,_TRUNCATE); actionAt=now; }
    if(!_stricmp(cmd,"expression")) { strncpy_s(face,name,_TRUNCATE); faceAt=now; }
}

// 只记当前键帽的最短亮起时间，不生成文本，不保存按键历史。
extern "C" void desk_input(HRAWINPUT handle) {
    RAWINPUT in={};
    UINT len=sizeof in;
    if(GetRawInputData(handle,RID_INPUT,&in,&len,sizeof(RAWINPUTHEADER))==(UINT)-1) return;
    DWORD now=GetTickCount();
    if(in.header.dwType==RIM_TYPEKEYBOARD) {
        auto &k=in.data.keyboard;
        if(k.Flags&RI_KEY_BREAK) return;
        int vk=k.VKey;
        if(vk==VK_SHIFT) vk=MapVirtualKeyW(k.MakeCode,MAPVK_VSC_TO_VK_EX);
        if(vk==VK_CONTROL) vk=k.Flags&RI_KEY_E0 ? VK_RCONTROL : VK_LCONTROL;
        if(vk==VK_MENU) vk=k.Flags&RI_KEY_E0 ? VK_RMENU : VK_LMENU;
        for(auto &key:keys) if(key.vk==vk) {
            target=key.x+key.w/2-220;
            held[vk]=now;
            break;
        }
    } else if(in.header.dwType==RIM_TYPEMOUSE) {
        int f=in.data.mouse.usButtonFlags;
        if(f&RI_MOUSE_LEFT_BUTTON_DOWN) held[1]=now;
        if(f&RI_MOUSE_RIGHT_BUTTON_DOWN) held[2]=now;
        if(f&RI_MOUSE_MIDDLE_BUTTON_DOWN) held[4]=now;
    }
}

extern "C" void desk_draw(float dt) {
    DWORD now=GetTickCount();
    memcpy(frame,background,frameBytes);
    Graphics g(canvas);
    setup(g);
    POINT cursor={};
    GetCursorPos(&cursor);
    float tx=1-2.f*cursor.x/GetSystemMetrics(SM_CXSCREEN);
    float ty=1-2.f*cursor.y/GetSystemMetrics(SM_CYSCREEN);
    if(aimAt && now-aimAt<500) {tx=aimX;ty=aimY;}
    mx=approach(mx,6*std::clamp(tx,-1.f,1.f),dt,.055f);
    my=approach(my,5*std::clamp(ty,-1.f,1.f),dt,.055f);
    int on[80],count=0;
    bool hit=false;
    for(int i=0;i<(int)_countof(keys);i++) {
        int vk=keys[i].vk;
        if(!active(vk,now)) continue;
        on[count++]=i;
        hit|=held[vk] && now-held[vk]<100;
    }
    bool left=active(1,now),right=active(2,now),middle=active(4,now);
    press=approach(press,(float)(left||right||middle),dt,.04f);
    tap=approach(tap,hit?1.f:count?.28f:0.f,dt,.045f);
    wrist=approach(wrist,count?target*.07f:0.f,dt,.06f);
    float phase=now%60000*.002f;
    float motion=actionAt && now-actionAt<650 ? sinf((now-actionAt)*.009666f) : 0;
    float shake=!_stricmp(action,"shake") ? motion : 0;
    float nod=motion-shake;
    bool expr=faceAt && now-faceAt<1600;
    for(int i=0;i<2;i++) {
        transform(g);
        float pivot=i?750.f:580.f;
        g.TranslateTransform(pivot,249);
        g.RotateTransform((i?.8f:-.9f)*(sinf(phase)+tap+press+4*nod)+shake*6);
        g.TranslateTransform(-pivot,-249);
        layer(g,i+4);
    }
    transform(g);
    layer(g,6);
    if(now%3900<135 || (motion && !_stricmp(action,"blink")) || (expr && !_stricmp(face,"smile"))) layer(g,7);
    if(expr && !_stricmp(face,"shy")) {
        SolidBrush blush(Color(94,255,132,149));
        g.FillEllipse(&blush,612,498,49,18);
        g.FillEllipse(&blush,534,482,20,10);
    }
    if(expr && !_stricmp(face,"angry")) {
        Pen brow(Color(255,81,48,68),5);
        g.DrawLine(&brow,615,422,658,406);
        g.DrawLine(&brow,528,397,550,412);
    }
    float open=lipAt && now-lipAt<350 ? mouth : 0;
    if(expr && !_stricmp(face,"surprised")) open=1;
    if(open>.05f) {
        SolidBrush lip(Color(255,132,59,77));
        g.FillEllipse(&lip,564,512,24,4+(int)(15*std::clamp(open,0.f,1.f)));
    }
    layer(g,8);
    transform(g,1.06f,.173f,-.465f,.60f,378,757);
    for(int i=0;i<count;i++) {
        auto k=keys[on[i]];
        g.DrawImage(art[16],Rect(k.x,k.y,k.w,23),k.x,k.y,k.w,23,UnitPixel);
    }
    transform(g,1,0,0,1,mx,my);
    layer(g,9);
    if(left) layer(g,10);
    if(right) layer(g,11);
    if(middle) layer(g,12);
    reach(g,13,538,671,-210,73,mx,my+6*press);
    reach(g,14,776,697,-33,115,wrist,9*tap+wrist*.18f);
    transform(g);
    if(working) layer(g,15);
    for(int i=0;i<std::min(count,4);i++) {
        int k=on[i];
        g.DrawImage(art[17],Rect(160,434-i*123,226,113),k%10*168,k/10*84,168,84,UnitPixel);
    }
}
