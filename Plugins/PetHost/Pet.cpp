// 桌宠。按资源包定义的顺序播放透明帧，交互层使用 320 DIP 画布。
#define NOMINMAX
#include <windows.h>
#include <gdiplus.h>
#include <Xinput.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <memory_resource>
#include <random>
#include <sstream>
#include <string>
#include <string_view>
#include <array>
#include <bit>
#include <vector>
#include <unordered_map>
#include <filesystem>
#include <fstream>
#include <webp/decode.h>
#include <emmintrin.h>
#include "Orbit.h"
#include "LegacyActions.h"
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
bool anime=false;
bool working;
ULONGLONG idleStart;
ARGB *output;
int width,offsetY;
constexpr int cell=300,miniCell=80,anchorX=150,anchorY=284;
// 保留每个播放位置。只共享像素逐字节相同的图块，包括透明留白和静止部分。
struct Frames {
    static constexpr int side=10;
    static_assert(cell%side==0 && miniCell%side==0);
    using Tile=std::array<ARGB,side*side>;
    struct Hash {
        size_t operator()(const Tile &t) const noexcept {
            unsigned h=2166136261u;
            for(ARGB pixel:t)h=(h^pixel)*16777619u;
            return h;
        }
    };
    // 每行按位标记非零像素。整行不透明时只存 BGR，其余保留原始预乘 BGRA。
    static constexpr WORD fullRow=(1u<<side)-1,opaqueRow=0xffff;
    static_assert(side<16);
    struct PackedTile {
        unsigned offset;
        WORD masks[side];

        unsigned measure(const Tile &tile){
            unsigned bytes=0;
            for(int y=0;y<side;y++){
                WORD mask=0;
                bool opaque=true;
                for(int x=0;x<side;x++){
                    ARGB p=tile[y*side+x];
                    if(p)mask|=1u<<x;
                    if((p>>24)!=255)opaque=false;
                }
                masks[y]=opaque?opaqueRow:mask;
                bytes+=opaque?side*3:std::popcount(mask)*sizeof(ARGB);
            }
            return bytes;
        }
        void store(const Tile &tile,BYTE *dst) const {
            for(int y=0;y<side;y++){
                const unsigned bytes=masks[y]==opaqueRow?3:sizeof(ARGB);
                for(int x=0;x<side;x++){
                    if(!(masks[y]&(1u<<x)))continue;
                    memcpy(dst,&tile[y*side+x],bytes);
                    dst+=bytes;
                }
            }
        }
        void draw(const BYTE *src,BYTE *dst,int stride) const {
            for(int y=0;y<side;y++){
                const WORD mask=masks[y];
                auto *row=reinterpret_cast<ARGB*>(dst+y*stride);
                if(!mask)memset(row,0,side*sizeof(ARGB));
                else if(mask==fullRow){
                    memcpy(row,src,side*sizeof(ARGB));
                    src+=side*sizeof(ARGB);
                }else if(mask==opaqueRow){
                    for(int x=0;x<side;x++,src+=3)
                        row[x]=0xff000000u|src[0]|(src[1]<<8)|(src[2]<<16);
                }else{
                    for(int x=0;x<side;x++){
                        if(mask&(1u<<x)){
                            memcpy(row+x,src,sizeof(ARGB));
                            src+=sizeof(ARGB);
                        }else row[x]=0;
                    }
                }
            }
        }
    };
    std::vector<PackedTile> tiles;
    std::vector<BYTE> pixels;
    std::vector<unsigned> indices;
    int count=0;
    bool empty() const {return !count;}
    Bitmap *frame(int index) const;
};
Frames idleFrames,idleBlinkFrames;
Frames actionFrames,followupFrames;
constexpr ULONGLONG dozeDurationMs=30000;
std::filesystem::path petRoot;
const char *packName(bool longForm,int number){
    if(longForm)return number==1?"Anime1":"Anime2";
    return number==1?"Chibi1":"Chibi2";
}
std::filesystem::path chibiExtras(){
    return petRoot/L"Extensions"/L"Chibi1";
}
enum class DeskAction { Idle, Read, Iaido, Soccer, Doze, Sleep, Sequence };
DeskAction deskAction=DeskAction::Idle;
ULONGLONG actionStart=0;
// Idle V2 每轮 18 帧，按 83、84、83 ms 重复，第三轮替换第 12～14 帧。
constexpr int idleCount=18,idleCycleMs=1500;
int idleIndex(ULONGLONG elapsed){
    return int((elapsed%(3*idleCycleMs)*idleCount+idleCount/2)/idleCycleMs);
}
bool idleBlink(int index){
    return index>=2*idleCount+11 && index<2*idleCount+14 && !idleBlinkFrames.empty();
}
Bitmap *idleFrame(ULONGLONG elapsed){
    int index=idleIndex(elapsed);
    return idleBlink(index)?idleBlinkFrames.frame(index%idleCount-11):idleFrames.frame(index%idleCount);
}
std::unique_ptr<Bitmap> loadSheet(const std::filesystem::path &path,int w,int h){
    std::ifstream file(path,std::ios::binary|std::ios::ate);
    auto bytes=file.tellg();
    if(bytes<=0 || bytes>16*1024*1024)return nullptr;
    std::vector<BYTE> encoded(static_cast<size_t>(bytes));
    if(!file.seekg(0).read(reinterpret_cast<char*>(encoded.data()),bytes))return nullptr;
    int sw,sh;
    if(!WebPGetInfo(encoded.data(),encoded.size(),&sw,&sh) || sw!=w || sh!=h)return nullptr;
    auto sheet=std::make_unique<Bitmap>(w,h,PixelFormat32bppARGB);
    Rect rect(0,0,w,h);
    BitmapData data{};
    if(sheet->LockBits(&rect,ImageLockModeWrite,PixelFormat32bppARGB,&data)!=Ok)return nullptr;
    bool ok=data.Stride>=4*w && WebPDecodeBGRAInto(encoded.data(),encoded.size(),
        static_cast<BYTE*>(data.Scan0),size_t(data.Stride)*h,data.Stride);
    if(sheet->UnlockBits(&data)!=Ok || !ok)return nullptr;
    return sheet;
}
bool loadFrames(const std::filesystem::path &path,int columns,int rows,Frames &frames,int size=cell){
    const int w=size*columns,h=size*rows;
    auto sheet=loadSheet(path,w,h);
    if(!sheet)return false;
    constexpr int side=Frames::side;
    // 加载后一次性释放临时查重表，避免大量小对象滞留在进程堆中。
    std::pmr::monotonic_buffer_resource scratch(64*1024);
    std::pmr::unordered_map<Frames::Tile,unsigned,Frames::Hash> dictionary{&scratch};
    Frames loaded;
    loaded.count=columns*rows;
    loaded.indices.reserve(loaded.count*(size/side)*(size/side));
    const Frames::Tile blank{};
    dictionary.emplace(blank,0);
    for(int i=0;i<loaded.count;i++){
        Rect bounds(i%columns*size,i/columns*size,size,size);
        BitmapData data{};
        if(sheet->LockBits(&bounds,ImageLockModeRead,PixelFormat32bppPARGB,&data)!=Ok)return false;
        for(int y=0;y<size;y+=side){
            for(int x=0;x<size;x+=side){
                Frames::Tile tile;
                for(int j=0;j<side;j++){
                    auto *row=(const ARGB*)((const BYTE*)data.Scan0+(y+j)*data.Stride);
                    memcpy(tile.data()+j*side,row+x,side*sizeof(ARGB));
                }
                // 透明块最多，命中时跳过散列计算。其余块由完整像素比较确认相等。
                unsigned id=0;
                if(tile!=blank)
                    id=dictionary.try_emplace(tile,unsigned(dictionary.size())).first->second;
                loaded.indices.push_back(id);
            }
        }
        if(sheet->UnlockBits(&data)!=Ok)return false;
    }
    sheet.reset();
    loaded.tiles.resize(dictionary.size());
    // 先算出每个图块的位置，一次分配，避免扩容时同时持有两份像素。
    unsigned bytes=0;
    for(const auto &[tile,id]:dictionary){
        auto &packed=loaded.tiles[id];
        packed.offset=bytes;
        bytes+=packed.measure(tile);
    }
    loaded.pixels.resize(std::max(1u,bytes));
    for(const auto &[tile,id]:dictionary)
        loaded.tiles[id].store(tile,loaded.pixels.data()+loaded.tiles[id].offset);
    frames=std::move(loaded);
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
// 以像素中心为采样点。缩小时拓宽 Lanczos 窗口以抑制锯齿，权重只在尺寸变化时计算。
struct SampleSpan {
    int first;
    std::vector<float> weights;
};
std::vector<SampleSpan> frameAxis(float origin,float zoom){
    std::vector<SampleSpan> axis(width);
    float bandwidth=std::min(1.f,zoom);
    auto sinc=[](float x){
        float a=x*3.14159265f;
        return fabsf(a)<1e-5f?1.f:sinf(a)/a;
    };
    for(int i=0;i<width;i++){
        float center=(i+.5f-origin)/zoom-.5f;
        auto &span=axis[i];
        span.first=std::max(0,int(ceilf(center-2/bandwidth)));
        int last=std::min(cell-1,int(floorf(center+2/bandwidth)));
        float sum=0;
        for(int j=span.first;j<=last;j++){
            float x=(j-center)*bandwidth;
            float weight=sinc(x)*sinc(x/2);
            span.weights.push_back(weight);
            sum+=weight;
        }
        // 画布外侧是透明留白，不放大边缘残余权重。
        if(sum<.5f)span.weights.clear();
        else for(float &weight:span.weights)weight/=sum;
    }
    return axis;
}

struct ScaledFrame {
    Bitmap *source=nullptr;
    std::vector<ARGB> pixels;
    std::vector<SampleSpan> horizontal,vertical;
    std::vector<__m128> rows;
    std::array<__m128*,cell> scanlines{};
    void render(Bitmap *frame){
        if(source==frame)return;
        if(horizontal.size()!=size_t(width)){
            float zoom=scale*1.05f;
            horizontal=frameAxis(width*.5f-anchorX*zoom,zoom);
            vertical=frameAxis(width-anchorY*zoom,zoom);
            // 纵向滤波只读相邻几行，循环使用横向滤波结果。
            int rowCount=1;
            for(const auto &span:vertical)rowCount=std::max(rowCount,int(span.weights.size()));
            rows.resize(width*rowCount);
            for(int i=0;i<cell;i++)scanlines[i]=rows.data()+(i%rowCount)*width;
            pixels.resize(width*width);
        }
        Rect bounds(0,0,cell,cell);
        BitmapData data{};
        if(frame->LockBits(&bounds,ImageLockModeRead,PixelFormat32bppPARGB,&data)!=Ok)return;
        // BGRA 四通道一起滤波，保留预乘透明度和中间结果的小数精度。
        const auto zero=_mm_setzero_si128();
        auto filterRow=[&](int y){
            auto *target=scanlines[y];
            auto *line=(const ARGB*)((BYTE*)data.Scan0+y*data.Stride);
            for(int x=0;x<width;x++){
                const auto &span=horizontal[x];
                auto value=_mm_setzero_ps();
                int i=span.first;
                for(float weight:span.weights){
                    auto bytes=_mm_cvtsi32_si128(line[i++]);
                    auto channels=_mm_unpacklo_epi16(_mm_unpacklo_epi8(bytes,zero),zero);
                    value=_mm_add_ps(value,_mm_mul_ps(_mm_cvtepi32_ps(channels),_mm_set1_ps(weight)));
                }
                target[x]=value;
            }
        };
        int next=0;
        for(int y=0;y<width;y++){
            const auto &span=vertical[y];
            const int end=span.first+int(span.weights.size());
            next=std::max(next,span.first);
            while(next<end)filterRow(next++);
            for(int x=0;x<width;x++){
                auto value=_mm_setzero_ps();
                int i=span.first;
                for(float weight:span.weights)
                    value=_mm_add_ps(value,_mm_mul_ps(scanlines[i++][x],_mm_set1_ps(weight)));
                // 负瓣可能使颜色越过 alpha，限制后再打包，防止透明轮廓出现亮边。
                value=_mm_min_ps(value,_mm_shuffle_ps(value,value,0xff));
                auto words=_mm_packs_epi32(_mm_cvtps_epi32(value),zero);
                pixels[y*width+x]=_mm_cvtsi128_si32(_mm_packus_epi16(words,zero));
            }
        }
        frame->UnlockBits(&data);
        source=frame;
    }
} currentFrame;

// Idle V2 每帧的双眼中点。以原画像素为单位，呼吸时瞳孔随头部移动。
struct EyeCenter { float x,y; };
constexpr EyeCenter eyeCenters[idleCount]={
    {147.4f,148.6f},{147.6f,148.2f},{147.7f,147.5f},{147.8f,147.2f},{147.8f,147.0f},{147.8f,147.0f},
    {147.7f,147.0f},{147.6f,147.3f},{147.5f,147.9f},{147.4f,148.6f},{147.3f,149.3f},{147.1f,149.8f},
    {147.0f,150.1f},{146.9f,150.5f},{147.0f,150.6f},{147.1f,150.4f},{147.3f,149.8f},{147.3f,149.2f},
};

// 从已缩放的静态帧中分离虹膜和高光，鼠标移动只改变整层的位置。
struct IrisLayer {
    std::vector<ARGB> iris;
    std::vector<BYTE> lid;
    int left=0,top=0,size=0;
    static constexpr ARGB white=0xffffeeed;
    static unsigned opacity(float a){
        return unsigned(std::clamp(a,0.f,1.f)*255+.5f);
    }
    void extract(EyeCenter center,float side,float z){
        float cx=width*.5f+(center.x-anchorX+side*18.9f)*z;
        float cy=width+(center.y-anchorY-side*.65f)*z;
        int radius=int(ceilf(17*z))+2;
        left=int(cx)-radius;
        top=int(cy)-radius;
        size=2*radius+1;
        if(left<0 || top<0 || left+size>width || top+size>width){
            size=0;
            return;
        }
        iris.resize(size*size);
        lid.resize(size*size);
        for(int j=0;j<size;j++){
            for(int i=0;i<size;i++){
                int k=j*size+i;
                float u=(left+i+.5f-cx)/z,v=(top+j+.5f-cy)/z;
                // 眼眶向外侧稍宽，上眼睑遮住虹膜顶部，保留原画睫毛。
                float a=u-side*1.5f;
                float socket=1-a*a/139.f-v*v/127.f;
                float upper=v+8.6f-.034f*a*a;
                lid[k]=BYTE(opacity(std::min(socket*4.5f,upper*.75f)));
                float vv=std::max(v,-5.5f)+std::min(0.f,v+5.5f)*.24f;
                float r=1-u*u/79.f-vv*vv/115.f;
                ARGB pixel=currentFrame.pixels[(top+j)*width+left+i];
                // 原画未画出眼睑下方的隐藏部分，向下看时以虹膜上缘的深色补齐。
                unsigned cap=opacity((-v-6.4f+.035f*u*u)*.8f);
                pixel=mix(pixel,0xff871831,cap);
                iris[k]=mix(white,pixel,opacity(r*4+.5f));
            }
        }
    }
    void draw(ARGB *dest,float dx,float dy,float strength) const {
        int ox=int(floorf(-dx)),oy=int(floorf(-dy));
        unsigned fx=unsigned((-dx-ox)*256),fy=unsigned((-dy-oy)*256);
        // 只遍历双线性采样的四个邻点都在图层内的区域。
        int endX=std::min(size,size-1-ox),endY=std::min(size,size-1-oy);
        for(int j=std::max(0,-oy);j<endY;j++){
            for(int i=std::max(0,-ox);i<endX;i++){
                int k=j*size+i;
                if(!lid[k])continue;
                const auto *q=iris.data()+k+oy*size+ox;
                auto color=mix(mix(q[0],q[1],fx),mix(q[size],q[size+1],fx),fy);
                auto &pixel=dest[(top+j)*width+left+i];
                pixel=mix(pixel,color,unsigned(lid[k]*strength+.5f));
            }
        }
    }
};

// 晕头转向只在待机中触发，不占用中键动作序列。退出后释放图集。
struct Dizzy {
    MouseOrbit orbit;
    Frames poses;
    ULONGLONG start=0,readyAt=0;
    int direction=0;
    static constexpr int fps=24,blink=4,columns=4,rows=8,period=columns*rows;
    static constexpr int duration=(2*period+2*blink)*1000/fps;

    bool update(ULONGLONG now,float dx,float dy,bool busy){
        if(!poses.empty()){
            if(!busy && now-start<duration)return true;
            poses=Frames{};
            readyAt=now+1200;
            idleStart=now;
        }
        if(busy || now<readyAt){
            orbit.reset();
            return false;
        }
        direction=orbit.update(now,dx/scale,dy/scale);
        if(!direction)return false;
        if(!loadFrames(chibiExtras()/L"RMT_Dizzy.webp",columns,rows,poses)){
            readyAt=now+5000;
            return false;
        }
        start=now;
        return true;
    }

    Bitmap *frame(ULONGLONG now) const {
        // 起止各眨眼一次。逆时针倒放中间的循环，发饰一直在原来的一侧。
        int t=int((now-start)*fps/1000)-blink;
        if(t<0 || t>=2*period){
            if(idleBlinkFrames.empty())return idleFrames.frame(12);
            return idleBlinkFrames.frame(t<-2?0:t>=2*period+2?2:1);
        }
        int index=t%period;
        return poses.frame(direction>0?index:(period-index)%period);
    }
};

struct Attention {
    Dizzy dizzy;
    ULONGLONG nearbySince=0,lastFrame=0;
    float x=0,y=0;

    void update(ULONGLONG now,float dt,POINT p,bool occupied){
        // 隐藏或休眠期间不补播错过的动作。
        if(lastFrame && now-lastFrame>1000){
            *this=Attention{};
            idleStart=now;
        }
        lastFrame=now;
        bool busy=occupied || working;
        // 视线从双眼中心出发。进入、离开使用不同半径，避免在边缘来回触发。
        float dx=p.x-width*.5f,dy=p.y-offsetY-width+136*scale*1.05f;
        if(!anime && dizzy.update(now,dx,dy,busy)){
            nearbySince=0;
            x=y=0;
            return;
        }
        float radius=width*(nearbySince?1.8f:1.65f);
        if(busy || hypotf(dx,dy)>radius)
            nearbySince=0;
        else if(!nearbySince)
            nearbySince=now;

        // 在附近停留半秒后持续注视，鼠标静止或眨眼时也保留目标。
        bool tracking=nearbySince && now-nearbySince>=500;
        float tx=0,ty=0;
        if(tracking){
            tx=dx/(width*.30f);
            ty=dy/(width*.23f);
            float length=std::max(1.f,hypotf(tx,ty));
            tx/=length;
            ty/=length;
        }
        float blend=1-expf(-dt*(tracking?12.f:7.f));
        x+=(tx-x)*blend;
        y+=(ty-y)*blend;
    }

    IrisLayer leftEye,rightEye;
    Bitmap *source=nullptr;
    int lastWidth=0;
    void eyes(ARGB *dest,int index){
        if(idleBlink(index) || fabsf(x)+fabsf(y)<.015f)return;
        float z=scale*1.05f;
        if(source!=currentFrame.source || lastWidth!=width){
            const auto center=eyeCenters[index%idleCount];
            leftEye.extract(center,-1,z);
            rightEye.extract(center,1,z);
            source=currentFrame.source;
            lastWidth=width;
        }
        float dx=x*2.6f*z,dy=y*2.3f*z;
        float strength=std::min(1.f,hypotf(x,y)*5);
        leftEye.draw(dest,dx,dy,strength);
        rightEye.draw(dest,dx,dy,strength);
    }
} attention;

// 待机、外设和扩展共用一张工作位图。切换图集时全量填充，连续播放时仅写变动的块。
struct Playback {
    std::unique_ptr<Bitmap> bitmap;
    const Frames *clip=nullptr;
    int index=-1;
} playback;

Bitmap *Frames::frame(int index) const {
    auto *image=playback.bitmap.get();
    const bool same=playback.clip==this;
    if(same && playback.index==index)return image;
    const int size=peripheral?miniCell:cell;
    const int blocks=size/side;
    const auto *src=indices.data()+index*blocks*blocks;
    const auto *last=same?indices.data()+playback.index*blocks*blocks:nullptr;
    if(last && !memcmp(last,src,blocks*blocks*sizeof(*src))){
        playback.index=index;
        attention.source=nullptr;
        return image;
    }
    Rect bounds(0,0,size,size);
    BitmapData data{};
    if(image->LockBits(&bounds,ImageLockModeRead|ImageLockModeWrite,PixelFormat32bppPARGB,&data)!=Ok)
        return image;
    for(int i=0;i<blocks*blocks;i++){
        if(last && last[i]==src[i])continue;
        const auto &tile=tiles[src[i]];
        auto *dest=(BYTE*)data.Scan0+(i/blocks)*side*data.Stride+(i%blocks)*side*sizeof(ARGB);
        tile.draw(pixels.data()+tile.offset,dest,data.Stride);
    }
    image->UnlockBits(&data);
    playback.clip=this;
    playback.index=index;
    // 工作位图地址固定，切帧时必须同时刷新缩放结果和视线遮罩。
    currentFrame.source=nullptr;
    attention.source=nullptr;
    return image;
}

// 外设左右散步共用左走 V15，第三轮仅替换第 8～10 帧。
struct Walk {
    Frames loop,blink;
    static constexpr unsigned cycleMs=2000;
    static int frame12(ULONGLONG ms){return int((ms*12+6)/1000);}
    bool load(){
        if(!peripheral)return false;
        if(!loop.empty())return true;
        const auto root=petRoot/L"Mini"/L"WalkLeft";
        // 外设只缓存缩小的步态和眨眼帧。最后加载本体，非空即表示依赖就绪。
        return loadFrames(root/L"RMT_WalkLeft_Blink_8-10_Pink_V15.webp",3,1,blink,miniCell)
            && loadFrames(root/L"RMT_WalkLeft_24_Loop_Pink_V15.webp",6,4,loop,miniCell);
    }
    Bitmap *stepFrame(ULONGLONG elapsed) const {
        int j=frame12(elapsed%cycleMs);
        if(elapsed/cycleMs%3==2 && j>=7 && j<=9)return blink.frame(j-7);
        return loop.frame(j);
    }
} walk;

// 看书只替换头部矩形。图集顶部为完整底图，下方两列存放去重后的局部帧。
struct Reading {
    static constexpr int patchWidth=160,patchHeight=176,firstRow=304,patchCount=40,fps=24;
    static constexpr BYTE timeline[]={
        0,1,2,27,3,4,25,5,6,7,8,9,10,23,11,12,13,14,15,16,17,17,18,19,
        20,20,21,21,21,21,21,21,21,20,19,17,16,22,13,11,23,9,24,6,25,26,27,28,
        0,29,30,36,35,35,31,32,33,33,34,31,35,35,35,35,35,35,35,36,37,38,29,39
    };
    std::unique_ptr<Bitmap> sheet,work;
    int last=-1;

    bool load(const std::filesystem::path &path){
        auto image=loadSheet(path,2*patchWidth,firstRow+patchCount/2*patchHeight);
        if(!image)return false;
        std::unique_ptr<Bitmap> frame(image->Clone(0,0,cell,cell,PixelFormat32bppPARGB));
        if(!frame || frame->GetLastStatus()!=Ok)return false;
        sheet=std::move(image);
        work=std::move(frame);
        return true;
    }
    void render(ULONGLONG elapsed){
        const auto tick=(elapsed*fps+fps/2)/1000;
        const int id=timeline[tick%std::size(timeline)];
        auto *frame=work.get();
        if(id!=last){
            Graphics g(frame);
            // 连同透明像素一起覆盖，避免发梢和耳尖残留上一帧。
            g.SetCompositingMode(CompositingModeSourceCopy);
            const Rect dst(48,32,patchWidth,patchHeight);
            if(g.DrawImage(sheet.get(),dst,id%2*patchWidth,firstRow+id/2*patchHeight,
                           patchWidth,patchHeight,UnitPixel)==Ok){
                last=id;
                currentFrame.source=nullptr;
            }
        }
        currentFrame.render(frame);
    }
} reading;

// 每行对应一张图集，按起始、循环、收尾顺序排帧，末行透明补位不参与播放。
struct Sequence {
    int fps=0,enter=0,loop=0,repeat=0,leave=0;
    bool directional=false,continuous=false;
    int duration() const {return enter+loop*repeat+leave;}
    int frameIndex(int index) const {
        if(index<enter)return index;
        if(index<enter+loop*repeat)return enter+(index-enter)%loop;
        return index-loop*(repeat-1);
    }
    // 持续播放只接续可循环的中段，单次表演在最后一帧截止。
    int sample(ULONGLONG tick) const {
        if(continuous && tick>=enter)return enter+int((tick-enter)%loop);
        return frameIndex(tick<duration()?int(tick):duration()-1);
    }
    bool load(const std::filesystem::path &folder,const std::string &row,Frames &frames){
        std::istringstream fields(row);
        std::string stem;
        int columns,mirror;
        if(!(fields>>stem>>columns>>fps>>enter>>loop>>repeat>>leave>>mirror))return false;
        constexpr auto allowed="abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-";
        if(stem.size()>64 || stem.find_first_not_of(allowed)!=std::string::npos
            || columns<1 || columns>32 || (fps!=12 && fps!=24) || (mirror!=0 && mirror!=1)
            || enter<0 || enter>256 || loop<1 || loop>256 || leave<0 || leave>256
            || repeat<1 || repeat>100)return false;
        const int count=enter+loop+leave;
        const int rows=(count+columns-1)/columns;
        if(count>256)return false;
        directional=mirror!=0;
        return loadFrames(folder/("RMT_"+stem+".webp"),columns,rows,frames);
    }
} sequence;

// 中键和自动播放共用候选表。只记录路径和时序，选中后才解码对应的图集。
struct ActionEntry {
    DeskAction kind;
    int pack;
    std::filesystem::path folder;
    std::string key,row;
};
using Actions=std::vector<ActionEntry>;
void readActions(Actions &pool,int pack,const std::filesystem::path &folder){
    std::ifstream manifest(folder/L"actions.tsv",std::ios::binary|std::ios::ate);
    if(!manifest || manifest.tellg()>64*1024)return;
    // 旧混合包和已安装的分包可能仍含下架项，只读当前风格保留的动作。
    const auto allowed=anime?animeActionIds:chibiActionIds;
    manifest.seekg(0);
    std::string row;
    while(std::getline(manifest,row)){
        const auto tab=row.find('\t');
        if(tab==0 || tab>64 || row[0]=='#')continue;
        const auto key=row.substr(0,tab);
        if(allowed.find("|"+key+"|")==std::string_view::npos)continue;
        pool.push_back({DeskAction::Sequence,pack,folder,key,row});
    }
}
Actions availableActions(){
    const auto root=petRoot/L"Extensions";
    Actions pool;
    std::error_code ec;
    if(!std::filesystem::is_directory(root,ec))return pool;
    auto extra=[&](DeskAction kind,int pack,const char *legacy,const char *file){
        auto folder=root/packName(anime,pack);
        if(*legacy && !std::filesystem::is_regular_file(folder/"actions.tsv",ec))folder=root/legacy;
        if(std::filesystem::is_regular_file(folder/file,ec))
            pool.push_back({kind,pack,folder,file,{}});
    };
    if(anime){
        extra(DeskAction::Iaido,2,"Iaido","RMT_Iaido_Loop.webp");
        extra(DeskAction::Soccer,1,"Soccer","RMT_Run_Loop.webp");
    }else{
        extra(DeskAction::Read,1,"","RMT_Read_Loop.webp");
        extra(DeskAction::Doze,2,"Sleep","RMT_Doze_Loop.webp");
    }
    for(int pack:{1,2}){
        const auto folder=root/packName(anime,pack);
        if(std::filesystem::is_regular_file(folder/"actions.tsv",ec)){
            readActions(pool,pack,folder);
            continue;
        }
        // 已安装的旧版主题包可继续使用。混合主题只取当前画风，避免升级后重复。
        for(int n=pack*10-9;n<=pack*10;n++){
            const auto name=std::string(n<10?"Actions0":"Actions")+std::to_string(n);
            readActions(pool,pack,root/name);
        }
    }
    return pool;
}

constexpr int soccerRunLoops=4;
bool directionalAction(){
    return deskAction==DeskAction::Iaido || deskAction==DeskAction::Soccer
        || (deskAction==DeskAction::Sequence && sequence.directional);
}
unsigned actionFps(){
    if(deskAction==DeskAction::Sequence)return sequence.fps;
    return directionalAction()?24:12;
}
int actionCycleFrames(){
    if(deskAction==DeskAction::Sequence)return sequence.duration();
    if(deskAction==DeskAction::Soccer)
        return soccerRunLoops*actionFrames.count+followupFrames.count;
    return actionFrames.count;
}
ULONGLONG actionFrameNumber(ULONGLONG elapsed,unsigned fps){
    return (elapsed*fps+fps/2)/1000;
}

std::mt19937 actionRng(GetTickCount()^GetCurrentProcessId());
void shuffleActions(Actions &pool,std::string_view previous){
    std::shuffle(pool.begin(),pool.end(),actionRng);
    // 最后才重试上次的图集，其他版本损坏时仍可播放。
    std::partition(pool.begin(),pool.end(),[previous](const auto &a){return a.key!=previous;});
}

// 每轮开始时按主桌宠画布中心选屏。拖动跨屏时保持本轮动作方向。
struct ActionFacing {
    ULONGLONG cycle=0;
    bool initialized=false,mirror=false;
    void update(HWND hwnd,ULONGLONG now){
        const auto elapsed=now>=actionStart?now-actionStart:0;
        const auto tick=actionFrameNumber(elapsed,actionFps());
        // 续播动作不再重复起势和收尾，朝向也只能在中段接缝处更新。
        const auto roundIndex=deskAction==DeskAction::Sequence && sequence.continuous
            ? (tick<sequence.enter?0:(tick-sequence.enter)/sequence.loop)
            : tick/actionCycleFrames();
        if(initialized && cycle==roundIndex)return;
        POINT center{width/2,offsetY+width/2};
        if(!ClientToScreen(hwnd,&center))return;
        MONITORINFO info{sizeof(MONITORINFO)};
        if(!GetMonitorInfoW(MonitorFromPoint(center,MONITOR_DEFAULTTONEAREST),&info))return;
        const auto &work=info.rcWork;
        mirror=center.x-work.left>work.right-center.x;
        cycle=roundIndex;
        initialized=true;
    }
} actionFacing;

void character(ULONGLONG now){
    // 扩展动作直接切换，阅读时由动画控制视线。
    if(deskAction==DeskAction::Idle){
        currentFrame.render(attention.dizzy.poses.empty()?idleFrame(now-idleStart):attention.dizzy.frame(now));
    }else if(deskAction==DeskAction::Read){
        reading.render(now>=actionStart?now-actionStart:0);
    }else{
        auto elapsed=now>=actionStart?now-actionStart:0;
        if(deskAction==DeskAction::Doze && elapsed>=dozeDurationMs && !followupFrames.empty()){
            currentFrame.source=nullptr;
            playback.clip=nullptr;
            actionFrames=std::move(followupFrames);
            followupFrames=Frames{};
            deskAction=DeskAction::Sleep;
            actionStart+=dozeDurationMs;
            elapsed-=dozeDurationMs;
        }
        const auto tick=actionFrameNumber(elapsed,actionFps());
        const int index=int(tick%actionCycleFrames());
        const int shotStart=soccerRunLoops*actionFrames.count;
        if(deskAction==DeskAction::Sequence)
            currentFrame.render(actionFrames.frame(sequence.sample(tick)));
        else if(deskAction==DeskAction::Soccer && index>=shotStart)
            currentFrame.render(followupFrames.frame(index-shotStart));
        else
            currentFrame.render(actionFrames.frame(index%actionFrames.count));
    }
    auto *dest=output+offsetY*width;
    // 只镜像主动画，不改变缓存、气泡和按钮。命中检测直接使用最终的透明度。
    if(directionalAction() && actionFacing.mirror){
        for(int y=0;y<width;y++){
            const auto *row=currentFrame.pixels.data()+y*width;
            std::reverse_copy(row,row+width,dest+y*width);
        }
    }else{
        memcpy(dest,currentFrame.pixels.data(),currentFrame.pixels.size()*sizeof(ARGB));
    }
    if(deskAction==DeskAction::Idle && attention.dizzy.poses.empty())
        attention.eyes(dest,idleIndex(now-idleStart));
}

enum KeySource { Both=1, Physical=2, Macro=3 };
int keySource=Both;
struct KeyState {
    bool held=false;
    DWORD pressed=0;
    void update(bool down,DWORD now){
        if(down && !held)pressed=now;
        held=down;
    }
    bool active(DWORD now) const {return held || (pressed && now-pressed<180);}
};
struct InputState {
    KeyState physical[256],macro[256];
    DWORD driverAt[256]{};
    XINPUT_GAMEPAD joy{};
} keys;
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
    return (keySource!=Macro && keys.physical[vk].active(now))
        || (keySource!=Physical && keys.macro[vk].active(now))
        || (keySource==Both && (GetAsyncKeyState(vk)&0x8000));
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
struct Sit {
    Frames enter,loop,blink;
    bool tried=false;
    bool load(){
        if(!peripheral)return false;
        if(tried)return !loop.empty();
        tried=true;
        const auto root=petRoot/L"Mini"/L"Sit";
        if(!loadFrames(root/L"RMT_IdleToSit_10_V4.webp",5,2,enter,miniCell)
            || !loadFrames(root/L"RMT_SitLoop_24_V4.webp",6,4,loop,miniCell))return false;
        loadFrames(root/L"RMT_SitBlink_12-14_V4.webp",3,1,blink,miniCell);
        return true;
    }
    Bitmap *frame(DWORD elapsed,bool beforeWalk,int &pose){
        // 坐下后播完八轮再起身，留约 1/3 秒站稳再散步。
        int i=Walk::frame12(elapsed);
        constexpr int riseAt=10+8*24;
        if(beforeWalk && i>=riseAt){
            pose=9-(i-riseAt);
            return pose>=0?enter.frame(pose):nullptr;
        }
        pose=std::min(i,9);
        if(i<10)return enter.frame(i);
        int j=(i-10)%24;
        if((i-10)/24%3==2 && j>=11 && j<=13 && !blink.empty())return blink.frame(j-11);
        return loop.frame(j);
    }
} sit;
struct MiniPet {
    bool held[256+16]{},rawHeld[256]{};
    int recent=0,target=-1,pending=-1;
    PointF pos,goal,next;
    float remaining=0,duration=0,height=0;
    DWORD lastInput=0,restAt=0;
    int spot=0,pose=-1,wakePose=-1;
    DWORD wakeAt=0;
    static constexpr DWORD sitAfter=12000,walkAfter=30000;
    bool resting=false;
    enum class Stroll { Waiting, Walking, Done };
    Stroll stroll=Stroll::Waiting;
    DWORD walkAt=0;
    bool keyboardEvent=false;

    // 从键盘上沿中央出发，中心→右端→左端→中心为一个来回。
    Bitmap *strollFrame(DWORD now,bool &right){
        if(stroll==Stroll::Waiting && now-lastInput>=walkAfter){
            pose=-1;
            walkAt=now;
            stroll=walk.load()?Stroll::Walking:Stroll::Done;
            restAt=now;
        }
        if(stroll!=Stroll::Walking)return nullptr;
        constexpr DWORD trip=40000; // 每轮 40 秒，两轮共 80 秒，独立于步行动画帧率。
        DWORD elapsed=now-walkAt;
        if(elapsed>=2*trip){
            stroll=Stroll::Done;
            restAt=now;
            pos=goal=rest();
            return nullptr;
        }
        float phase=float(elapsed%trip)/trip;
        right=phase<.25f || phase>=.75f;
        float amplitude=boardWidth(mode==3)*.5f-18.f;
        pos=rest();
        pos.X+=amplitude*(phase<.25f?4*phase:phase<.75f?2-4*phase:4*phase-4);
        goal=pos;
        return walk.stepFrame(elapsed);
    }

    void input(int vk,bool down){
        if(!showMini)return;
        keyboardEvent=true;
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
            const PointF places[]={{160,ps5?175.f:180.f},{82,126},{160,ps5?215.f:180.f},{238,126}};
            return places[spot];
        }
        bool game=mode==3;
        return {boardLeft(game)+boardWidth(game)*.5f,padY};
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
            restAt=lastInput=now;
        }
        recent=0;
        bool startingJump=pending>=0 && (resting || remaining<=0);
        if(startingJump){
            target=pending;
            pending=-1;
            resting=false;
            lastInput=now;
            jump(next,.16f,17);
        }
        auto pressed=[](bool b){return b;};
        if(startingJump || keyboardEvent || std::any_of(std::begin(held),std::end(held),pressed)
                || std::any_of(std::begin(rawHeld),std::end(rawHeld),pressed)){
            lastInput=now;
            if(pose>=0){
                // 起跳时快速收腿，按键反馈无需等待坐姿循环结束。
                wakeAt=now;
                wakePose=pose;
                pose=-1;
            }
            // 未显示在当前键盘布局上的键也能结束散步。
            if(stroll==Stroll::Walking && resting)jump(rest(),.25f,12);
            stroll=Stroll::Waiting;
        }
        keyboardEvent=false;
        if(!resting && now-lastInput>=3000){
            resting=true;
            target=-1;
            restAt=now;
            idleStart=tick;
            jump(rest(),.35f,28);
        }else if(mode==4 && resting && now-lastInput>=10000 && sit.load()){
            if(spot){
                spot=0;
                jump(rest(),.42f,30);
            }
        }else if(mode==4 && resting && now-restAt>=5800){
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
        bool right=false;
        Bitmap *frame=mode!=4 && resting && remaining<=0?strollFrame(now,right):nullptr;
        if(wakePose>=0){
            int i=wakePose-int((now-wakeAt)/10);
            if(i>=0)frame=sit.enter.frame(i);
            else wakePose=-1;
        }
        if(!frame && resting && remaining<=0 && stroll!=Stroll::Walking){
            bool done=stroll==Stroll::Done;
            DWORD elapsed=now-(done?restAt:lastInput);
            DWORD delay=done?750:sitAfter;
            if(elapsed>=delay && sit.load())
                frame=sit.frame(elapsed-delay,mode!=4 && !done,pose);
        }
        bool sitting=frame && stroll!=Stroll::Walking;
        if(!frame)frame=idleFrame(tick-idleStart);
        constexpr float zoom=.132f;
        if(!sitting && stroll!=Stroll::Walking)oval(g,0x45000000,pos.X,pos.Y,10-lift*.2f,1.6f);
        auto saved=g.Save();
        g.TranslateTransform(pos.X,pos.Y-lift);
        if(right)g.ScaleTransform(-1,1);
        g.DrawImage(frame,RectF(-anchorX*zoom,-(sitting?260:anchorY)*zoom,cell*zoom,cell*zoom));
        g.Restore(saved);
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
int slot=-1,virtualSlot=-1;
DWORD scanAt;
void setVirtualSlot(int index){
    if(index==virtualSlot)return;
    virtualSlot=index;
    slot=-1;
    scanAt=0;
    pad={};
}
XINPUT_GAMEPAD visiblePad(XINPUT_GAMEPAD p){
    if(keySource==Physical)return p;
    const auto &m=keys.joy;
    if(keySource==Macro)return m;
    p.wButtons|=m.wButtons;
    p.bLeftTrigger=std::max(p.bLeftTrigger,m.bLeftTrigger);
    p.bRightTrigger=std::max(p.bRightTrigger,m.bRightTrigger);
    if(m.sThumbLX || m.sThumbLY){p.sThumbLX=m.sThumbLX;p.sThumbLY=m.sThumbLY;}
    if(m.sThumbRX || m.sThumbRY){p.sThumbRX=m.sThumbRX;p.sThumbRY=m.sThumbRY;}
    return p;
}
void controller(Graphics &g,DWORD now){
    if(slot>=0 && XInputGetState(slot,&pad)!=ERROR_SUCCESS){slot=-1;pad={};}
    if(slot<0 && (!scanAt || (LONG)(now-scanAt)>=0)){
        scanAt=now+900;
        for(int i=0;i<4;i++)if(i!=virtualSlot && XInputGetState(i,&pad)==ERROR_SUCCESS){slot=i;break;}
    }
    drawController(g,visiblePad(pad.Gamepad));
}
}
static std::string activeKey,lastRandom,finishedManual;
static int activePack=0;
static ULONGLONG nextRandom=0,randomEnd=0;
static void resetAction(){
    activeKey.clear();
    finishedManual.clear();
    activePack=0;
    nextRandom=randomEnd=0;
    currentFrame.source=nullptr;
    reading=Reading{};
    playback.clip=nullptr;
    actionFrames=Frames{};
    followupFrames=Frames{};
    sequence=Sequence{};
    deskAction=DeskAction::Idle;
    actionFacing={};
    idleStart=actionStart=GetTickCount64();
    attention=Attention{};
}
static bool loadPair(const std::filesystem::path &folder,const wchar_t *first,int columns,int rows,
                     const wchar_t *second,int nextColumns,int nextRows){
    Frames initial;
    if(!loadFrames(folder/first,columns,rows,initial)
        || !loadFrames(folder/second,nextColumns,nextRows,followupFrames))return false;
    actionFrames=std::move(initial);
    return true;
}
static bool playAction(const ActionEntry &entry){
    const auto &folder=entry.folder;
    switch(entry.kind){
    case DeskAction::Read:
        if(!reading.load(folder/entry.key))return false;
        break;
    case DeskAction::Iaido:
        if(!loadFrames(folder/entry.key,8,12,actionFrames))return false;
        break;
    case DeskAction::Soccer:
        if(!loadPair(folder,L"RMT_Run_Loop.webp",4,4,L"RMT_Shoot.webp",8,6))return false;
        break;
    case DeskAction::Doze:
        if(!loadPair(folder,L"RMT_Doze_Loop.webp",6,10,L"RMT_Sleep_Loop.webp",6,6))return false;
        break;
    case DeskAction::Sequence:{
        Sequence next;
        if(!next.load(folder,entry.row,actionFrames))return false;
        sequence=next;
        break;
    }
    default:return false;
    }
    activePack=entry.pack;
    activeKey=entry.key;
    deskAction=entry.kind;
    actionStart=GetTickCount64();
    return true;
}
extern "C" void desk_cycle_action(int returnIdle){
    if(peripheral)return;
    const auto previous=activeKey.empty()?finishedManual:activeKey;
    resetAction();
    if(returnIdle)return;
    const auto pool=availableActions();
    auto it=std::find_if(pool.begin(),pool.end(),[&](const ActionEntry &a){return a.key==previous;});
    if(it==pool.end())it=pool.begin();
    else ++it;
    for(;it!=pool.end();++it)if(playAction(*it)){
        if(deskAction==DeskAction::Sequence)sequence.continuous=sequence.repeat>1;
        return;
    }
}
static ULONGLONG actionEnd(){
    // 与 actionFrameNumber 同样按最近毫秒取整，避免 50 帧等片段收尾时提前闪回首帧。
    const auto fps=actionFps();
    return actionStart+(actionCycleFrames()*1000+fps/2)/fps;
}
static void autoplay(ULONGLONG now,bool busy){
    static ULONGLONG last=0;
    bool resume=last && now-last>1000;
    last=now;
    // 非周期的中键点播自然结束，记住位置，下一次中键仍可选到后一个动作。
    if(!randomEnd && deskAction==DeskAction::Sequence && !sequence.continuous && now>=actionEnd()){
        auto previous=std::move(activeKey);
        resetAction();
        finishedManual=std::move(previous);
    }
    if(randomEnd && (now>=randomEnd || busy || resume))resetAction();
    if(busy || resume || deskAction!=DeskAction::Idle || !attention.dizzy.poses.empty()){
        nextRandom=0;
        return;
    }
    if(!nextRandom)nextRandom=now+std::uniform_int_distribution<int>(30000,60000)(actionRng);
    if(now<nextRandom)return;
    nextRandom=0;
    auto pool=availableActions();
    shuffleActions(pool,lastRandom);
    for(const auto &entry:pool){
        if(!playAction(entry))continue;
        attention=Attention{};
        lastRandom=entry.key;
        // 主题动作含进入、规定次数的循环、收尾。趴读三轮，瞌睡接两轮熟睡。
        if(deskAction==DeskAction::Read)randomEnd=actionStart+9000;
        else if(deskAction==DeskAction::Doze)randomEnd=actionStart+dozeDurationMs+6000;
        else randomEnd=actionEnd();
        break;
    }
}
extern "C" void desk_stop_animation(const char *id){
    if(peripheral)return;
    const std::string_view name(id);
    auto pack=anime?(name=="pet-anime1"?1:name=="pet-anime2"?2:0)
                   :(name=="pet-chibi1"?1:name=="pet-chibi2"?2:0);
    if(pack && (pack==activePack || (pack==1 && !attention.dizzy.poses.empty())))resetAction();
}
extern "C" void desk_close(){
    resetAction();
    sit=Sit{};
    walk=Walk{};
    idleFrames=Frames{};
    idleBlinkFrames=Frames{};
    playback=Playback{};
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
extern "C" void desk_anime(){
    anime=true;
}
extern "C" int desk_init(const wchar_t *dir,BYTE *pixels,int size,int padTop){
    GdiplusStartupInput init;
    if(GdiplusStartup(&token,&init,nullptr)!=Ok)return 0;
    output=(ARGB*)pixels;width=size;offsetY=padTop;
    scale=size/320.f;top=(float)padTop;
    canvas=new Bitmap(size,size+padTop,size*4,PixelFormat32bppPARGB,pixels);
    if(canvas->GetLastStatus()!=Ok)return 0;
    petRoot=std::filesystem::path(dir).parent_path().parent_path()/L"Images"/L"Soft"/L"Pet";
    const int frameSize=peripheral?miniCell:cell;
    const auto idleRoot=(peripheral?petRoot/L"Mini":petRoot)/L"Idle";
    if(loadFrames(idleRoot/L"RMT_idle_Pink.webp",6,3,idleFrames,frameSize))
        playback.bitmap=std::make_unique<Bitmap>(frameSize,frameSize,PixelFormat32bppPARGB);
    if(!playback.bitmap || playback.bitmap->GetLastStatus()!=Ok){
        idleFrames=Frames{};
        if(peripheral)return 1;
        desk_close();
        return 0;
    }
    loadFrames(idleRoot/L"RMT_Idle_V2_Blink_12-14.webp",3,1,idleBlinkFrames,frameSize);
    idleStart=GetTickCount64();
    return 1;
}
extern "C" int desk_configure(const char *name){
    int m;
    unsigned rgb;
    int layout=0,visible=1,source=Both,joySlot=-1; // 旧配置默认显示桌宠并合并两种输入
    unsigned extra[7]{};
    int fields=sscanf_s(name,"%d,%*d,%*d,%x,%d,%x,%x,%x,%x,%x,%x,%x,%d,%d,%d",&m,&rgb,&layout,
        &extra[0],&extra[1],&extra[2],&extra[3],&extra[4],&extra[5],&extra[6],&visible,&source,&joySlot);
    if(fields<2)return 0;
    if(!peripheral){
        const bool wantAnime=m==2;
        if(anime!=wantAnime){
            resetAction();
            anime=wantAnime;
        }
        return 1;
    }
    for(auto &c:extra)c|=0xff000000;
    if(source<Both || source>Macro)source=Both;
    setVirtualSlot(joySlot);
    if(mode!=m || ps5!=(layout==1) || showMini!=(visible!=0) || keySource!=source)mini=MiniPet{};
    keySource=source;
    showMini=visible!=0;
    ps5=layout==1;
    m=std::clamp(m,2,keyboardOnly);
    if(mode!=m){
        mouseMotion={};
        mouseX=mouseCenter;
        mouseY=240;
        mode=m;
        keys={};
    }
    applyColors(rgb,fields>=10?extra:nullptr);
    return 1;
}
extern "C" void desk_set_working(int active){
    working=active!=0;
}
// 0x82B3：键鼠传 VK，手柄传按钮掩码、方向或轴值。只改变外设可视化。
extern "C" void desk_macro_input(WPARAM code,LPARAM value){
    int id=LOWORD(code);
    if(mode==4){
        if(id<256 || id>264 || HIWORD(code)>4)return;
        setVirtualSlot(int(HIWORD(code))-1);
        auto &p=keys.joy;
        SHORT axis=SHORT(std::min(32767L,lroundf(std::clamp(int(value),0,100)*655.36f-32768)));
        switch(id){
            case 256:
                if(value>0 && value<=65535)p.wButtons|=WORD(value);
                else if(value<0 && value>=-65535)p.wButtons&=~WORD(-value);
                break;
            case 257:p.wButtons=WORD((p.wButtons&~15)|(value&15));break;
            case 258:p.sThumbLX=axis;break;
            case 259:p.sThumbLY=axis;break;
            case 260:p.sThumbRX=axis;break;
            case 261:p.sThumbRY=axis;break;
            case 262:p.bLeftTrigger=BYTE(value);break;
            case 263:p.bRightTrigger=BYTE(value);break;
            case 264:p={};break;
        }
        return;
    }
    if(id<=0 || id>=256)return;
    if(id==VK_SHIFT)id=VK_LSHIFT;
    if(id==VK_CONTROL)id=VK_LCONTROL;
    if(id==VK_MENU)id=VK_LMENU;
    DWORD now=GetTickCount();
    bool down=(value&1)!=0;
    // 驱动输出也会回送原始输入，合并先到的同键事件，保留此前已按住的物理键。
    if(value&2){
        keys.driverAt[id]=now;
        if(down && now-keys.physical[id].pressed<35)keys.physical[id]={};
    }
    keys.macro[id].update(down,now);
    if(keySource!=Physical && id>VK_XBUTTON2)mini.input(id,down);
}
void physicalKey(int vk,bool down,DWORD now){
    if(vk<=0 || vk>=256)return;
    if(keys.driverAt[vk] && now-keys.driverAt[vk]<35 && (down || !keys.physical[vk].held))return;
    keys.physical[vk].update(down,now);
    if(keySource!=Macro && vk>VK_XBUTTON2)mini.input(vk,down);
}
extern "C" void desk_input(HRAWINPUT h){
    if(mode!=2&&mode!=3&&mode!=keyboardOnly)return;
    RAWINPUT input{};
    UINT len=sizeof input;
    if(GetRawInputData(h,RID_INPUT,&input,&len,sizeof(RAWINPUTHEADER))==(UINT)-1)return;
    if(!input.header.hDevice)return;
    // VIIPER 的虚拟键鼠也有设备句柄，已由宏输出通知显示，不再作为物理键重复计入。
    static HANDLE lastDevice=nullptr;
    static bool virtualDevice=false;
    if(lastDevice!=input.header.hDevice){
        lastDevice=input.header.hDevice;
        wchar_t path[512]{};
        UINT length=512;
        virtualDevice=GetRawInputDeviceInfoW(lastDevice,RIDI_DEVICENAME,path,&length)!=UINT(-1)
            && (wcsstr(path,L"VID_2E8A&PID_0010") || wcsstr(path,L"VID_2E8A&PID_0011"));
    }
    if(virtualDevice)return;
    auto now=GetTickCount();
    if(input.header.dwType==RIM_TYPEKEYBOARD){
        auto k=input.data.keyboard;
        if(k.VKey>=255)return;
        int vk=k.VKey;
        if(vk==VK_SHIFT)vk=MapVirtualKeyW(k.MakeCode,MAPVK_VSC_TO_VK_EX);
        if(vk==VK_CONTROL)vk=k.Flags&RI_KEY_E0?VK_RCONTROL:VK_LCONTROL;
        if(vk==VK_MENU)vk=k.Flags&RI_KEY_E0?VK_RMENU:VK_LMENU;
        if((vk==VK_RETURN && (k.Flags&RI_KEY_E0)) || (vk>=VK_NUMPAD0 && vk<=VK_DIVIDE)){
            if(keySource!=Macro)mini.input(vk==VK_RETURN?VK_SEPARATOR:vk,!(k.Flags&RI_KEY_BREAK));
            return;
        }
        physicalKey(vk,!(k.Flags&RI_KEY_BREAK),now);
    }else if(mode!=keyboardOnly && input.header.dwType==RIM_TYPEMOUSE){
        auto f=input.data.mouse.usButtonFlags;
        if(f&RI_MOUSE_LEFT_BUTTON_DOWN)physicalKey(VK_LBUTTON,true,now);
        if(f&RI_MOUSE_LEFT_BUTTON_UP)physicalKey(VK_LBUTTON,false,now);
        if(f&RI_MOUSE_RIGHT_BUTTON_DOWN)physicalKey(VK_RBUTTON,true,now);
        if(f&RI_MOUSE_RIGHT_BUTTON_UP)physicalKey(VK_RBUTTON,false,now);
        if(f&RI_MOUSE_MIDDLE_BUTTON_DOWN)physicalKey(VK_MBUTTON,true,now);
        if(f&RI_MOUSE_MIDDLE_BUTTON_UP)physicalKey(VK_MBUTTON,false,now);
    }
}
// 主桌宠单独接收窗口内坐标，外设不参与视线跟随和气泡。
extern "C" void desk_attention(HWND hwnd,int busy,float dt){
    autoplay(GetTickCount64(),busy || working);
    const auto now=GetTickCount64();
    if(directionalAction()){
        attention.lastFrame=now; // 与 desk_draw 使用同一时刻，避免在循环边界错开一帧。
        actionFacing.update(hwnd,now);
    }else if(deskAction==DeskAction::Idle){
        POINT p{};
        bool valid=GetCursorPos(&p) && ScreenToClient(hwnd,&p);
        attention.update(now,dt,p,busy || !valid);
    }
}
extern "C" void desk_draw(float dt){
    DWORD now=GetTickCount();
    ZeroMemory(output,sizeof(ARGB)*width*(width+offsetY));
    if(!mode)return;
    if(mode==1){character(attention.lastFrame?attention.lastFrame:GetTickCount64());return;}
    Graphics g(canvas);
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    g.TranslateTransform(0,top);g.ScaleTransform(scale,scale);
    if(mode==4){g.TranslateTransform(0,5);controller(g,now);}
    else board(g,now,dt);
    if(showMini)mini.draw(g,now,dt);
}
