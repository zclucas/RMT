// 星梦书桌。坐标来自 1254×1254 原画，键位和高亮共享同一平面。
#define NOMINMAX
#include <windows.h>
#include <gdiplus.h>
#include <cmath>
#include <algorithm>
#include <cwchar>
#include <cstring>
#include <memory>
#include <d2d1_1.h>
#include <d3d11.h>
#include <wrl/client.h>
#include <dxgi1_2.h>
#include <wrl/wrappers/corewrappers.h>
#pragma comment(lib,"d2d1.lib")
#pragma comment(lib,"d3d11.lib")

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
Bitmap *head;
// 每个显示位置只缓存最后一个键名，按键改变时按原比例重新绘制。
struct Label {
    Bitmap *bitmap=nullptr;
    int key=-1;
    int x=0,y=0;
} labels[4];
int headTop;
BYTE *hands;
size_t handOffset;
float lastX,lastY,lastWrist,lastTap,lastPress;
bool handsReady;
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

using Microsoft::WRL::ComPtr;

// 仅接受硬件设备。透明窗口和逐像素命中测试共用回读后的预乘 BGRA。
struct Hardware {
    ComPtr<ID2D1DeviceContext> dc;
    ComPtr<ID2D1Bitmap1> target,readback,base,images[18];
    ComPtr<ID2D1SolidColorBrush> brush;
    ComPtr<IDXGIDevice2> queue;
    Microsoft::WRL::Wrappers::Event ready;
    UINT width=0,height=0;

    bool init(UINT w,UINT h) {
        width=w;
        height=h;
        ComPtr<ID3D11Device> device;
        ComPtr<IDXGIDevice> dxgi;
        // 仅窗口线程提交绘制，小画布无需驱动额外调度工作线程。
        ComPtr<ID2D1Factory1> factory;
        ComPtr<ID2D1Device> d2d;
        if(FAILED(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_SINGLETHREADED |
            D3D11_CREATE_DEVICE_PREVENT_INTERNAL_THREADING_OPTIMIZATIONS,
            nullptr,0,D3D11_SDK_VERSION,&device,nullptr,nullptr)) ||
           FAILED(device.As(&dxgi)) ||
           FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,factory.GetAddressOf())) ||
           FAILED(factory->CreateDevice(dxgi.Get(),&d2d)) ||
           FAILED(d2d->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE,&dc))) return false;
        auto fmt=D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_PREMULTIPLIED);
        auto props=D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET,fmt);
        auto size=D2D1::SizeU(w,h);
        if(FAILED(dc->CreateBitmap(size,nullptr,0,props,&target))) return false;
        props.bitmapOptions=D2D1_BITMAP_OPTIONS_CPU_READ|D2D1_BITMAP_OPTIONS_CANNOT_DRAW;
        if(FAILED(dc->CreateBitmap(size,nullptr,0,props,&readback))) return false;
        props.bitmapOptions=D2D1_BITMAP_OPTIONS_NONE;
        if(FAILED(dc->CreateBitmap(size,background,w*4,props,&base)) ||
           FAILED(dc->CreateSolidColorBrush(D2D1::ColorF(0u),&brush))) return false;
        for(int i=4;i<17;i++) {
            if(i==8) continue;
            Bitmap *src=i==6 ? head : art[i];
            // 闭眼和宏标识的位置固定，沿用原画的像素对齐。
            std::unique_ptr<Bitmap> fixed;
            if(i==7 || i==15) {
                fixed.reset(new Bitmap(w,h,PixelFormat32bppPARGB));
                if(fixed->GetLastStatus()!=Ok) return false;
                Graphics g(fixed.get());
                setup(g);
                transform(g);
                g.Clear(Color(0,0,0,0));
                layer(g,i);
                src=fixed.get();
            }
            BitmapData data={};
            Rect r(0,0,src->GetWidth(),src->GetHeight());
            if(src->LockBits(&r,ImageLockModeRead,PixelFormat32bppPARGB,&data)!=Ok) return false;
            HRESULT hr=dc->CreateBitmap(D2D1::SizeU(r.Width,r.Height),data.Scan0,data.Stride,props,&images[i]);
            src->UnlockBits(&data);
            if(FAILED(hr)) return false;
        }
        if(SUCCEEDED(dxgi.As(&queue))) ready.Attach(CreateEventW(nullptr,FALSE,FALSE,nullptr));
        dc->SetTarget(target.Get());
        dc->SetDpi(96,96);
        return true;
    }

    void begin() {
        dc->BeginDraw();
        dc->SetTransform(D2D1::Matrix3x2F::Identity());
        dc->Clear(D2D1::ColorF(0u,0.f));
        dc->DrawBitmap(base.Get());
    }
    bool finish() {
        if(FAILED(dc->EndDraw()) || FAILED(readback->CopyFromBitmap(nullptr,target.Get(),nullptr)))
            return false;
        // 驱动在同步 Map 时可能忙等，先让线程休眠到回读完成。
        if(ready.IsValid() && SUCCEEDED(queue->EnqueueSetEvent(ready.Get())))
            WaitForSingleObject(ready.Get(),8);
        D2D1_MAPPED_RECT map={};
        if(FAILED(readback->Map(D2D1_MAP_OPTIONS_READ,&map))) return false;
        for(UINT y=0;y<height;y++)
            memcpy(frame+y*width*4,map.bits+y*map.pitch,width*4);
        return SUCCEEDED(readback->Unmap());
    }
};
Hardware gpu;

// 共用同一套动画、坐标和图层顺序。设备失效时用同一帧参数重绘。
struct Painter {
    Graphics &g;
    ID2D1DeviceContext *dc;

    void image(int i,Rect dst,Rect src) {
        if(!dc) {
            g.DrawImage(i==6?head:art[i],dst,src.X,src.Y,src.Width,src.Height,UnitPixel);
            return;
        }
        auto rect=[](Rect r) {
            return D2D1::RectF((float)r.X,(float)r.Y,(float)r.GetRight(),(float)r.GetBottom());
        };
        Matrix m;
        float v[6];
        g.GetTransform(&m);
        m.GetElements(v);
        dc->SetTransform(D2D1::Matrix3x2F(v[0],v[1],v[2],v[3],v[4],v[5]));
        auto d=rect(dst),s=rect(src);
        dc->DrawBitmap(gpu.images[i].Get(),&d,1.f,i==6 ? D2D1_INTERPOLATION_MODE_NEAREST_NEIGHBOR :
                       D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC,&s,nullptr);
    }
    void layer(int i) {
        if(dc && (i==7 || i==15)) {
            dc->SetTransform(D2D1::Matrix3x2F::Identity());
            dc->DrawBitmap(gpu.images[i].Get());
            return;
        }
        auto r=layers[i];
        image(i,Rect(r.x,r.y,r.w,r.h),Rect(0,0,r.w,r.h));
    }
    void ellipse(Color c,int x,int y,int w,int h) {
        if(!dc) {
            SolidBrush b(c);
            g.FillEllipse(&b,x,y,w,h);
            return;
        }
        dc->SetTransform(D2D1::Matrix3x2F(scale,0,0,scale,0,top));
        gpu.brush->SetColor(D2D1::ColorF(c.GetValue()&0xffffff,c.GetA()/255.f));
        dc->FillEllipse(D2D1::Ellipse(D2D1::Point2F(x+w*.5f,y+h*.5f),w*.5f,h*.5f),gpu.brush.Get());
    }
    void brow(int x,int y,int u,int v) {
        if(!dc) {
            Pen pen(Color(255,81,48,68),5);
            g.DrawLine(&pen,x,y,u,v);
            return;
        }
        dc->SetTransform(D2D1::Matrix3x2F(scale,0,0,scale,0,top));
        gpu.brush->SetColor(D2D1::ColorF(0x513044u));
        dc->DrawLine(D2D1::Point2F((float)x,(float)y),D2D1::Point2F((float)u,(float)v),gpu.brush.Get(),5);
    }
};

// 沿肘腕骨轴分配位移，靠近袖口的顶点固定。
void reach(Painter &paint,int i,float x,float y,float u,float v,float dx,float dy) {
    float den=u*u+v*v;
    u/=den;
    v/=den;
    transform(paint.g,1+dx*u,dy*u,dx*v,1+dy*v,-dx*(x*u+y*v),-dy*(x*u+y*v));
    paint.layer(i);
}
bool active(int vk,DWORD now) {
    return (GetAsyncKeyState(vk)&0x8000) || (held[vk] && now-held[vk]<108);
}
}

extern "C" void desk_close() {
    gpu=Hardware{};
    free(hands);
    for(auto &label:labels) delete label.bitmap;
    delete head;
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
        // 键盘与耳朵、脸部没有重叠，直接并入底图。
        layer(g,8);
    }
    // 原画 y=620 以下仅有手部和键鼠动画。
    handOffset=(size_t)(pad+(int)(620*scale))*size*4;
    hands=(BYTE *)malloc(frameBytes-handOffset);
    memcpy(background,frame,frameBytes);
    // 头部压在耳朵上方，保留透明度，按输出分辨率缓存。
    headTop=pad+(int)(150*scale);
    head=new Bitmap(size,(int)(470*scale)+2,PixelFormat32bppPARGB);
    if(head->GetLastStatus()!=Ok) return 0;
    {
        Graphics g(head);
        setup(g);
        g.Clear(Color(0,0,0,0));
        Matrix m(scale,0,0,scale,0,top-headTop);
        g.SetTransform(&m);
        layer(g,6);
    }
    if(!gpu.init(size,size+pad)) gpu=Hardware{};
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
    auto draw=[&](ID2D1DeviceContext *dc) {
        Graphics g(canvas);
        setup(g);
        Painter paint{g,dc};
        for(int i=0;i<2;i++) {
            transform(g);
            float pivot=i?750.f:580.f;
            g.TranslateTransform(pivot,249);
            g.RotateTransform((i?.8f:-.9f)*(sinf(phase)+tap+press+4*nod)+shake*6);
            g.TranslateTransform(-pivot,-249);
            paint.layer(i+4);
        }
        g.ResetTransform();
        paint.image(6,Rect(0,headTop,head->GetWidth(),head->GetHeight()),Rect(0,0,head->GetWidth(),head->GetHeight()));
        transform(g);
        if(now%3900<135 || (motion && !_stricmp(action,"blink")) || (expr && !_stricmp(face,"smile"))) paint.layer(7);
        if(expr && !_stricmp(face,"shy")) {
            Color blush(94,255,132,149);
            paint.ellipse(blush,612,498,49,18);
            paint.ellipse(blush,534,482,20,10);
        }
        if(expr && !_stricmp(face,"angry")) {
            paint.brow(615,422,658,406);
            paint.brow(528,397,550,412);
        }
        float open=lipAt && now-lipAt<350 ? mouth : 0;
        if(expr && !_stricmp(face,"surprised")) open=1;
        if(open>.05f) {
            Color lip(255,132,59,77);
            paint.ellipse(lip,564,512,24,4+(int)(15*std::clamp(open,0.f,1.f)));
        }
        // 只复用无按键且姿态完全相同的帧，输入和回弹仍逐帧更新。
        bool cacheable=!dc && hands && !count && !left && !right && !middle;
        if(cacheable && handsReady && mx==lastX && my==lastY && wrist==lastWrist &&
           tap==lastTap && press==lastPress) {
            memcpy(frame+handOffset,hands,frameBytes-handOffset);
        } else {
            transform(g,1.06f,.173f,-.465f,.60f,378,757);
            for(int i=0;i<count;i++) {
                auto k=keys[on[i]];
                paint.image(16,Rect(k.x,k.y,k.w,23),Rect(k.x,k.y,k.w,23));
            }
            transform(g,1,0,0,1,mx,my);
            paint.layer(9);
            if(left) paint.layer(10);
            if(right) paint.layer(11);
            if(middle) paint.layer(12);
            reach(paint,13,538,671,-210,73,mx,my+6*press);
            reach(paint,14,776,697,-33,115,wrist,9*tap+wrist*.18f);
            handsReady=cacheable;
            if(cacheable) {
                g.Flush(FlushIntentionSync);
                memcpy(hands,frame+handOffset,frameBytes-handOffset);
                lastX=mx; lastY=my; lastWrist=wrist; lastTap=tap; lastPress=press;
            }
        }
        transform(g);
        if(working) paint.layer(15);
    };
    if(gpu.dc) {
        gpu.begin();
        draw(gpu.dc.Get());
        if(!gpu.finish()) gpu=Hardware{};
    }
    if(!gpu.dc) {
        memcpy(frame,background,frameBytes);
        draw(nullptr);
    }
    if(count) {
        Graphics g(canvas);
        for(int i=0;i<std::min(count,4);i++) {
            int k=on[i];
            auto &label=labels[i];
            int y=434-i*123;
            if(!label.bitmap) {
                label.x=(int)(160*scale)-2;
                label.y=(int)(top+y*scale)-2;
                label.bitmap=new Bitmap((int)(226*scale)+6,(int)(113*scale)+6,PixelFormat32bppPARGB);
            }
            if(k!=label.key) {
                Graphics text(label.bitmap);
                setup(text);
                text.Clear(Color(0,0,0,0));
                Matrix m(scale,0,0,scale,(float)-label.x,top-label.y);
                text.SetTransform(&m);
                text.DrawImage(art[17],Rect(160,y,226,113),k%10*168,k/10*84,168,84,UnitPixel);
                label.key=k;
            }
            g.DrawImage(label.bitmap,label.x,label.y,(int)label.bitmap->GetWidth(),(int)label.bitmap->GetHeight());
        }
    }
}
