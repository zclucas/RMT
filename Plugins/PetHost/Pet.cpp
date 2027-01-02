// 桌宠。按资源包定义的顺序播放透明帧，交互层使用 320 DIP 画布。
#define NOMINMAX
#include <windows.h>
#include <gdiplus.h>
#include <Xinput.h>
#include <pdh.h>
#include <pdhmsg.h>
#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <mutex>
#include <thread>
#include <cmath>
#include <cstdio>
#include <memory>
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
#pragma comment(lib,"pdh.lib")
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
enum class Collection { Chibi=1, Hunt=3, All=4 };
Collection collection=Collection::Chibi;
bool working;
ULONGLONG idleStart;
ARGB *output;
int width,offsetY;
constexpr int cell=300,miniCell=80,anchorX=150,anchorY=284;
// 大块解码暂存区单独归还系统，避免连续切换图集时进程堆保留空闲块。
struct FreePages {
    void operator()(void *p) const noexcept {VirtualFree(p,0,MEM_RELEASE);}
};
template<class T>
std::unique_ptr<T[],FreePages> allocatePages(size_t count,DWORD flags=MEM_RESERVE|MEM_COMMIT){
    auto *p=static_cast<T*>(VirtualAlloc(nullptr,count*sizeof(T),flags,PAGE_READWRITE));
    if(!p)throw std::bad_alloc();
    return std::unique_ptr<T[],FreePages>(p);
}
// 保留每个播放位置。只共享像素逐字节相同的图块，包括透明留白和静止部分。
struct Frames {
    static constexpr int side=10;
    static_assert(cell%side==0 && miniCell%side==0);
    using Tile=std::array<ARGB,side*side>;
    // 解码时按块扩展临时字典，槽里只存编号，避免散列表扩容时复制大量像素。
    struct Dictionary {
        static constexpr unsigned batch=512;
        size_t mask;
        std::unique_ptr<unsigned[],FreePages> slots;
        std::unique_ptr<Tile[],FreePages> data;
        unsigned count=0;
        explicit Dictionary(unsigned limit):mask(std::bit_ceil(limit+limit/3+1)-1),
            slots(allocatePages<unsigned>(mask+1)),
            data(allocatePages<Tile>((limit/batch+1)*batch,MEM_RESERVE)){add(Tile{});}
        const Tile &operator[](unsigned id) const {return data[id];}
        unsigned add(const Tile &tile){
            if(count%batch==0 && !VirtualAlloc(data.get()+count,batch*sizeof(Tile),MEM_COMMIT,PAGE_READWRITE))
                throw std::bad_alloc();
            data[count]=tile;
            return count++;
        }
        unsigned index(const Tile &t){
            if(t==(*this)[0])return 0;
            size_t h=2166136261u;
            static_assert(sizeof(t)%sizeof(size_t)==0);
            for(size_t i=0;i<sizeof(t);i+=sizeof(size_t)){
                size_t word;
                memcpy(&word,reinterpret_cast<const BYTE*>(t.data())+i,sizeof(word));
                h=(h^word)*16777619u;
            }
            auto slot=(h^(h>>(sizeof(h)*4)))&mask;
            while(auto id=slots[slot]){
                if(t==(*this)[id])return id;
                slot=(slot+1)&mask;
            }
            return slots[slot]=add(t);
        }
    };
    // 每行按位标记非零像素。整行不透明时只存 BGR，其余保留原始预乘 BGRA。
    static constexpr WORD fullRow=(1u<<side)-1,opaqueRow=0xffff,deltaRow=0xfffe;
    static_assert(side<16);
    // 不透明行的相邻色差均在 [-16,15] 时逐通道无损编码，超出范围则整行保留 BGR。
    static unsigned delta(ARGB p,ARGB prev){
        unsigned result=0;
        for(unsigned i=0;i<3;i++){
            unsigned d=((p>>(8*i))&255)+16-((prev>>(8*i))&255);
            if(d>31)return 0xffff;
            result|=d<<(5*i);
        }
        return result;
    }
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
                bool compact=opaque;
                for(int x=1;compact && x<side;x++)
                    compact=delta(tile[y*side+x],tile[y*side+x-1])!=0xffff;
                masks[y]=compact?deltaRow:opaque?opaqueRow:mask;
                bytes+=compact?3+(side-1)*2:opaque?side*3:std::popcount(mask)*sizeof(ARGB);
            }
            return bytes;
        }
        void store(const Tile &tile,BYTE *dst) const {
            for(int y=0;y<side;y++){
                if(masks[y]==deltaRow){
                    const auto *row=tile.data()+y*side;
                    memcpy(dst,row,3);
                    dst+=3;
                    for(int x=1;x<side;x++,dst+=2){
                        WORD d=static_cast<WORD>(delta(row[x],row[x-1]));
                        memcpy(dst,&d,2);
                    }
                    continue;
                }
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
                }else if(mask==deltaRow){
                    row[0]=0xff000000u|src[0]|(src[1]<<8)|(src[2]<<16);
                    src+=3;
                    for(int x=1;x<side;x++,src+=2){
                        unsigned d=src[0]|(src[1]<<8);
                        row[x]=row[x-1]+(d&31)+((d&992)<<3)+((d&31744)<<6)-0x101010u;
                    }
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
    // 时间轴保留所有帧位；像素完全相同的帧共用一份图块索引。
    std::vector<unsigned> offsets;
    std::vector<WORD> compact;
    std::vector<unsigned> indices;
    int count=0;
    bool empty() const {return !count;}
    Bitmap *frame(int index) const;
};
Frames idleFrames,idleBlinkFrames;
Frames guildIdle;
Frames actionFrames,followupFrames;
constexpr ULONGLONG dozeDurationMs=30000;
std::filesystem::path petRoot;
constexpr const char *chibiFolders[]={"ChibiTouch","ChibiLife","ChibiSport","ChibiQuest","ChibiHunt","ChibiHuntTouch"};
static_assert(std::size(chibiFolders)==std::size(chibiPackIds));
// 基础资源固定从根目录 Pet 读取。只有尚未迁完的扩展可以从旧目录只读补齐。
struct Extensions {
    using Path=std::filesystem::path;
    std::vector<Path> roots;
    Extensions(){
        std::error_code ec;
        for(const auto &root:{petRoot/L"Extensions",petRoot.parent_path()/L"Images"/L"Soft"/L"Pet"/L"Extensions"})
            if(std::filesystem::is_directory(root,ec))roots.push_back(root);
    }
    Path file(const Path &pack,const Path &name) const {
        std::error_code ec;
        for(const auto &root:roots){
            auto path=root/pack/name;
            if(std::filesystem::is_regular_file(path,ec))return path;
        }
        return {};
    }
    Path manifest(const Path &folder) const {
        auto local=folder/L"actions.tsv";
        std::error_code ec;
        // 两处都有表时各自配对。只有本目录缺表，才借用同名包的另一份表。
        if(roots.size()<2 || std::filesystem::exists(local,ec) || ec)return local;
        return file(folder.filename(),L"actions.tsv");
    }
    Path special(std::initializer_list<const char*> names,const char *first,const char *second=nullptr) const {
        std::error_code ec;
        for(const auto &root:roots)for(auto name:names){
            auto folder=root/name;
            if(!std::filesystem::is_regular_file(folder/first,ec))continue;
            if(!second || !file(name,second).empty())return folder;
        }
        return {};
    }
};
std::filesystem::path chibiExtras(){
    return Extensions{}.special({chibiFolders[0],"Chibi1"},"RMT_Dizzy.webp");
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
// 18 秒同时对齐三轮眨眼和猎装循环。只缓存当前待机，切换失败时保留上一套。
unsigned idleTurn=0;
int selectedIdle=-1;
bool selectIdle();
const Frames *hunterIdle(){
    if(peripheral || anime || collection==Collection::Chibi)return nullptr;
    selectIdle();
    return guildIdle.empty()?nullptr:&guildIdle;
}
Bitmap *idleFrame(ULONGLONG elapsed){
    if(auto hunter=hunterIdle())return hunter->frame(int(elapsed%3000*12/1000));
    int index=idleIndex(elapsed);
    return idleBlink(index)?idleBlinkFrames.frame(index%idleCount-11):idleFrames.frame(index%idleCount);
}
// 只读映射在解码结束时释放，不持有源文件或另一份压缩数据。
struct SheetInput {
    std::unique_ptr<const BYTE,decltype(&UnmapViewOfFile)> data{nullptr,UnmapViewOfFile};
    size_t size=0;
    bool open(const std::filesystem::path &path,int w,int h){
        HANDLE file=CreateFileW(path.c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_DELETE,nullptr,
            OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
        if(file==INVALID_HANDLE_VALUE)return false;
        LARGE_INTEGER length{};
        HANDLE mapping=nullptr;
        if(GetFileSizeEx(file,&length) && length.QuadPart>0 && length.QuadPart<=16*1024*1024)
            mapping=CreateFileMappingW(file,nullptr,PAGE_READONLY,0,0,nullptr);
        CloseHandle(file);
        if(!mapping)return false;
        size=size_t(length.QuadPart);
        data.reset(static_cast<const BYTE*>(MapViewOfFile(mapping,FILE_MAP_READ,0,0,size)));
        CloseHandle(mapping);
        int sw,sh;
        return data && WebPGetInfo(data.get(),size,&sw,&sh) && sw==w && sh==h;
    }
};
std::unique_ptr<Bitmap> loadSheet(const std::filesystem::path &path,int w,int h){
    SheetInput encoded;
    if(!encoded.open(path,w,h))return nullptr;
    auto sheet=std::make_unique<Bitmap>(w,h,PixelFormat32bppARGB);
    Rect rect(0,0,w,h);
    BitmapData data{};
    if(sheet->LockBits(&rect,ImageLockModeWrite,PixelFormat32bppARGB,&data)!=Ok)return nullptr;
    bool ok=data.Stride>=4*w && WebPDecodeBGRAInto(encoded.data.get(),encoded.size,
        static_cast<BYTE*>(data.Scan0),size_t(data.Stride)*h,data.Stride);
    if(sheet->UnlockBits(&data)!=Ok || !ok)return nullptr;
    return sheet;
}
bool loadFrames(const std::filesystem::path &path,int columns,int rows,Frames &frames,int size=cell) try{
    const int w=size*columns,h=size*rows;
    SheetInput encoded;
    if(!encoded.open(path,w,h))return false;
    const size_t stride=w*sizeof(ARGB),bytesTotal=stride*h;
    auto sheet=allocatePages<BYTE>(bytesTotal);
    std::unique_ptr<WebPIDecoder,decltype(&WebPIDelete)> decoder(
        WebPINewRGB(MODE_BGRA,sheet.get(),bytesTotal,int(stride)),WebPIDelete);
    if(!decoder)return false;
    constexpr int side=Frames::side;
    Frames loaded;
    loaded.count=columns*rows;
    const unsigned blocks=(size/side)*(size/side);
    loaded.offsets.reserve(loaded.count);
    auto ids=allocatePages<unsigned>(loaded.count*blocks);
    unsigned used=0;
    Frames::Dictionary dictionary(loaded.count*blocks);
    auto collect=[&](int i){
        const size_t line=size*sizeof(ARGB);
        auto *src=sheet.get()+(i/columns*size)*stride+i%columns*line;
        // 停顿经常连用相同的帧。同一排相邻原图完全一致时，连预乘和分块也可以省下。
        if(i%columns){
            int y=0;
            while(y<size && !memcmp(src+y*stride,src+y*stride-line,line))++y;
            if(y==size){
                loaded.offsets.push_back(loaded.offsets.back());
                return true;
            }
        }
        Bitmap frame(size,size,int(stride),PixelFormat32bppARGB,src);
        Rect bounds(0,0,size,size);
        BitmapData data{};
        if(frame.LockBits(&bounds,ImageLockModeRead,PixelFormat32bppPARGB,&data)!=Ok)return false;
        unsigned offset=used;
        for(int y=0;y<size;y+=side){
            for(int x=0;x<size;x+=side){
                Frames::Tile tile;
                for(int j=0;j<side;j++){
                    auto *row=(const ARGB*)((const BYTE*)data.Scan0+(y+j)*data.Stride);
                    memcpy(tile.data()+j*side,row+x,side*sizeof(ARGB));
                }
                ids[used++]=dictionary.index(tile);
            }
        }
        if(frame.UnlockBits(&data)!=Ok)return false;
        unsigned first=0;
        while(first<offset && memcmp(ids.get()+first,ids.get()+offset,blocks*sizeof(unsigned)))first+=blocks;
        if(first<offset)used=offset;
        loaded.offsets.push_back(first);
        return true;
    };
    // WebP 按扫描行输出。处理完一整行图集后释放对应的完整内存页，保留尚未写完的尾页。
    SYSTEM_INFO sys{};
    GetSystemInfo(&sys);
    size_t consumed=0,released=0;
    int y=0;
    do{
        consumed=std::min(encoded.size,std::max<size_t>(consumed+256*1024,encoded.size/8+256));
        auto status=WebPIUpdate(decoder.get(),encoded.data.get(),consumed);
        if(status!=VP8_STATUS_OK && status!=VP8_STATUS_SUSPENDED)return false;
        int ready=0;
        WebPIDecGetRGB(decoder.get(),&ready,nullptr,nullptr,nullptr);
        if(ready>h)return false;
        if(status==VP8_STATUS_OK){
            decoder.reset();
            encoded.data.reset();
        }
        while(y+size<=ready){
            for(int x=0;x<columns;++x)if(!collect(y/size*columns+x))return false;
            y+=size;
            const auto complete=(y-1)*stride/sys.dwPageSize*sys.dwPageSize;
            if(complete>released){
                VirtualFree(sheet.get()+released,complete-released,MEM_DECOMMIT);
                released=complete;
            }
        }
        if(status==VP8_STATUS_OK)break;
        if(consumed==encoded.size)return false;
    }while(true);
    if(y!=h)return false;
    sheet.reset();
    if(dictionary.count<=65536){
        loaded.compact.reserve(used);
        for(unsigned i=0;i<used;++i)loaded.compact.push_back(WORD(ids[i]));
    }else loaded.indices.assign(ids.get(),ids.get()+used);
    loaded.tiles.resize(dictionary.count);
    // 先算出每个图块的位置，一次分配，避免扩容时同时持有两份像素。
    unsigned bytes=0;
    for(unsigned id=0;id<dictionary.count;id++){
        auto &packed=loaded.tiles[id];
        packed.offset=bytes;
        bytes+=packed.measure(dictionary[id]);
    }
    loaded.pixels.resize(std::max(1u,bytes));
    for(unsigned id=0;id<dictionary.count;id++)
        loaded.tiles[id].store(dictionary[id],loaded.pixels.data()+loaded.tiles[id].offset);
    frames=std::move(loaded);
    return true;
}catch(const std::bad_alloc&){
    return false;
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
    bool closeUp=false;
    void render(Bitmap *frame,bool hunt=false){
        if(source==frame && hunt==closeUp)return;
        if(horizontal.size()!=size_t(width) || hunt!=closeUp){
            closeUp=hunt;
            float zoom=scale*(hunt?1.12f:1.05f);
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
    bool legacy=false;
    static constexpr int fps=24,blink=4,columns=4,rows=8,period=columns*rows;
    static constexpr int spinFrames=4*period;
    static constexpr int duration=(spinFrames+2*blink)*1000/fps;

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
        const auto folder=chibiExtras();
        if(folder.empty() || !loadFrames(folder/L"RMT_Dizzy.webp",columns,rows,poses)){
            readyAt=now+5000;
            return false;
        }
        legacy=folder.filename()==L"Chibi1";
        start=now;
        return true;
    }

    Bitmap *frame(ULONGLONG now) const {
        // 起止各眨眼一次。逆时针倒放中间的循环，发饰一直在原来的一侧。
        int t=int((now-start)*fps/1000)-blink;
        if(t<0 || t>=spinFrames){
            if(idleBlinkFrames.empty())return idleFrames.frame(12);
            return idleBlinkFrames.frame(t<-2?0:t>=spinFrames+2?2:1);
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
        if(!anime && !hunterIdle() && dizzy.update(now,dx,dy,busy)){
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
    if(same && offsets[playback.index]==offsets[index]){
        playback.index=index;
        return image;
    }
    Rect bounds(0,0,size,size);
    BitmapData data{};
    if(image->LockBits(&bounds,ImageLockModeRead|ImageLockModeWrite,PixelFormat32bppPARGB,&data)!=Ok)
        return image;
    auto paint=[&](const auto &ids){
        const auto *src=ids.data()+offsets[index];
        const auto *last=same?ids.data()+offsets[playback.index]:nullptr;
        for(int i=0;i<blocks*blocks;i++){
            if(last && last[i]==src[i])continue;
            const auto &tile=tiles[src[i]];
            auto *dest=(BYTE*)data.Scan0+(i/blocks)*side*data.Stride+(i%blocks)*side*sizeof(ARGB);
            tile.draw(pixels.data()+tile.offset,dest,data.Stride);
        }
    };
    if(compact.empty())paint(indices);else paint(compact);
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
    bool directional=false,continuous=false,hunt=false;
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
    bool timing(const std::string &row,std::string &stem,int &columns){
        std::istringstream fields(row);
        int mirror;
        if(!(fields>>stem>>columns>>fps>>enter>>loop>>repeat>>leave>>mirror))return false;
        constexpr auto allowed="abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-";
        if(stem.size()>64 || stem.find_first_not_of(allowed)!=std::string::npos
            || columns<1 || columns>32 || (fps!=12 && fps!=24) || (mirror!=0 && mirror!=1)
            || enter<0 || enter>256 || loop<1 || loop>256 || leave<0 || leave>256
            || repeat<1 || repeat>100)return false;
        directional=mirror!=0;
        return enter+loop+leave<=256;
    }
    bool load(const std::filesystem::path &folder,const std::string &row,Frames &frames){
        std::string stem;
        int columns;
        if(!timing(row,stem,columns))return false;
        const int rows=(enter+loop+leave+columns-1)/columns;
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
template<typename Accept>
void readActions(const std::filesystem::path &path,Accept accept){
    if(path.empty())return;
    std::ifstream manifest(path,std::ios::binary|std::ios::ate);
    if(!manifest || manifest.tellg()>64*1024)return;
    manifest.seekg(0);
    std::string row;
    while(std::getline(manifest,row)){
        const auto tab=row.find('\t');
        if(tab==0 || tab>64 || row[0]=='#')continue;
        accept(row.substr(0,tab),row);
    }
}
static std::string_view takeStep(std::string_view &list){
    const auto split=list.find(',');
    auto key=list.substr(0,split);
    list=split==list.npos?std::string_view{}:list.substr(split+1);
    return key;
}
Actions availableActions(std::string_view steps={}){
    const Extensions installed;
    Actions pool;
    std::error_code ec;
    if(installed.roots.empty())return pool;
    auto oldFolder=[](int n){
        return std::string(n<10?"Actions0":"Actions")+std::to_string(n);
    };
    auto extra=[&](DeskAction kind,int pack,std::initializer_list<const char*> names,
                   const char *file,const char *followup=nullptr){
        auto folder=installed.special(names,file,followup);
        if(!folder.empty())pool.push_back({kind,pack,folder,file,{}});
    };
    if(anime){
        extra(DeskAction::Iaido,2,{"Anime2","Iaido"},"RMT_Iaido_Loop.webp");
        extra(DeskAction::Soccer,1,{"Anime1","Soccer"},"RMT_Run_Loop.webp","RMT_Shoot.webp");
        for(int pack:{1,2}){
            auto add=[&](const std::filesystem::path &folder){
                readActions(installed.manifest(folder),[&](const auto &key,const auto &row){
                    if(animeActionIds.find("|"+key+"|")!=std::string_view::npos &&
                        std::none_of(pool.begin(),pool.end(),[&](const auto &a){return a.key==key;}) &&
                        std::filesystem::is_regular_file(folder/("RMT_"+key+".webp"),ec))
                        pool.push_back({DeskAction::Sequence,pack,folder,key,row});
                });
            };
            for(const auto &root:installed.roots){
                add(root/(pack==1?"Anime1":"Anime2"));
                for(int n=pack*10-9;n<=pack*10;n++)add(root/oldFolder(n));
            }
        }
        return pool;
    }
    // 按新包的清单顺序留位。新包优先，旧包只补本机缺少的图集，不重复列出同一动作。
    std::unordered_map<std::string,size_t> positions;
    auto fill=[&](const std::filesystem::path &folder,int onlyPack){
        readActions(installed.manifest(folder),[&](const auto &key,const auto &row){
            auto pos=positions.find(key);
            if(pos==positions.end())return;
            auto &entry=pool[pos->second];
            if((onlyPack && entry.pack!=onlyPack) || !entry.folder.empty())return;
            if(!std::filesystem::is_regular_file(folder/("RMT_"+key+".webp"),ec))return;
            entry.folder=folder;
            entry.row=row;
        });
    };
    bool wanted[std::size(chibiFolders)]{};
    auto includes=[&](std::string_view key){
        if(steps.empty())return true;
        auto list=steps;
        while(!list.empty())if(takeStep(list)==key)return true;
        return false;
    };
    for(int pack=1;pack<=int(std::size(chibiFolders));pack++){
        const bool hunt=std::string_view(chibiFolders[pack-1]).starts_with("ChibiHunt");
        if(collection!=Collection::All && hunt!=(collection==Collection::Hunt))continue;
        if(steps.empty() && pack==1)
            extra(DeskAction::Read,1,{chibiFolders[0],"Chibi1"},"RMT_Read_Loop.webp");
        if(steps.empty() && pack==2)
            extra(DeskAction::Doze,2,{chibiFolders[1],"Chibi2","Sleep"},"RMT_Doze_Loop.webp","RMT_Sleep_Loop.webp");
        auto ids=chibiPackIds[pack-1];
        while(!ids.empty()){
            ids.remove_prefix(1);
            auto key=ids.substr(0,ids.find('|'));
            ids.remove_prefix(key.size());
            if(key.empty() || !includes(key))continue;
            wanted[pack-1]=true;
            positions.emplace(key,pool.size());
            pool.push_back({DeskAction::Sequence,pack,{},std::string(key),{}});
        }
    }
    for(const auto &root:installed.roots){
        for(int i=0;i<int(std::size(chibiFolders));++i)if(wanted[i])fill(root/chibiFolders[i],i+1);
        fill(root/"Chibi1",0);
        fill(root/"Chibi2",0);
        if(std::any_of(pool.begin(),pool.end(),[](const auto &a){return a.folder.empty();}))
            for(int n=1;n<=20;n++)fill(root/oldFolder(n),0);
    }
    std::erase_if(pool,[](const auto &a){return a.folder.empty();});
    return pool;
}

constexpr int soccerRunLoops=5;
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
    if(deskAction==DeskAction::Iaido)return 2*actionFrames.count;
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
        if(!peripheral && collection!=Collection::Chibi && attention.dizzy.poses.empty() && now>=idleStart+18000){
            ++idleTurn;
            idleStart=now;
            attention.x=attention.y=0;
        }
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
            currentFrame.render(actionFrames.frame(sequence.sample(tick)),sequence.hunt);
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
    if(deskAction==DeskAction::Idle && !hunterIdle() && attention.dizzy.poses.empty())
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
    DWORD driverAt[256]{},driverMouse[2]{};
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
// 外设每次输入只决定一个触发标签。生成表关联动作，单包帧表控制播放和镜像。
enum MiniAction {
    NoAction,KeyHop,KeyRush,KeyTired,KeyHold,KeyChord,KeySpace,KeyEnter,KeyErase,
    MouseChase,MouseTap,MouseMenu,MouseWheel,MouseDrag,MouseDouble,
    PadLeft,PadRight,PadDpad,PadFace,PadShoulder,PadTrigger,MiniCount
};
struct MiniAtlas {
    struct Clip {
        Sequence timing;
        int columns=0;
        Frames frames;
        ULONGLONG used=0;
    };
    static std::filesystem::path folder(){return petRoot/L"Extensions"/L"Mini";}
    static constexpr std::string_view tags[MiniCount]={"",
        "|KeyHop|","|KeyRush|","|KeyTired|","|KeyHold|","|KeyChord|","|KeySpace|","|KeyEnter|","|KeyErase|",
        "|MouseChase|","|MouseTap|","|MouseMenu|","|MouseWheel|","|MouseDrag|","|MouseDouble|",
        "|PadLeft|","|PadRight|","|PadDpad|","|PadFace|","|PadShoulder|","|PadTrigger|"};
    Clip clips[std::size(miniPrograms)];
    std::vector<size_t> choices[MiniCount];
    ULONGLONG order=0;
    int resident=0;

    bool checked=false;
    void scan(){
        checked=true;
        readActions(folder()/L"actions.tsv",[&](const auto &key,const auto &row){
            for(size_t i=0;i<std::size(miniPrograms);++i){
                const auto &p=miniPrograms[i];
                if(p.id!=key || clips[i].columns)continue;
                Sequence info;
                int columns;
                std::string stem;
                if(!info.timing(row,stem,columns) || stem!=key || info.fps!=24)break;
                clips[i].timing=info;
                clips[i].columns=columns;
                for(int t=KeyHop;t<MiniCount;++t)
                    if(p.tags.find(tags[t])!=p.tags.npos)choices[t].push_back(i);
                break;
            }
        });
        for(auto &pool:choices)std::shuffle(pool.begin(),pool.end(),actionRng);
    }
    // 每种情景只查一个完整标签。多候选时避开上一次，坏图等安装刷新后重试。
    Clip *load(MiniAction tag,bool roll=false){
        if(tag==NoAction || !peripheral || !showMini)return nullptr;
        if(!checked)scan();
        auto &pool=choices[tag];
        if(roll && pool.size()>1 && clips[pool.back()].used)
            std::swap(pool.back(),pool[std::uniform_int_distribution<size_t>(0,pool.size()-2)(actionRng)]);
        while(!pool.empty()){
            auto i=pool.back();
            auto &clip=clips[i];
            clip.used=++order;
            if(!clip.frames.empty())return &clip;
            if(clip.columns){
                auto path=folder()/("RMT_"+std::string(miniPrograms[i].id)+".webp");
                const auto &s=clip.timing;
                int rows=(s.enter+s.loop+s.leave+clip.columns-1)/clip.columns;
                if(loadFrames(path,clip.columns,rows,clip.frames,miniCell)){
                    ++resident;
                    return &clip;
                }
                clip.columns=0;
            }
            pool.pop_back();
        }
        return nullptr;
    }
    void release(Clip &clip){
        if(clip.frames.empty())return;
        if(playback.clip==&clip.frames)playback.clip=nullptr;
        clip.frames=Frames{};
        --resident;
    }
    // 只缓存最近用过的四张小图集。当前帧选定后再淘汰，避免同帧多键把仍在绘制的图集释放。
    void trim(const Clip *active,int limit=4){
        while(resident>limit){
            Clip *oldest=nullptr;
            for(auto &c:clips)if(&c!=active && !c.frames.empty() && (!oldest || c.used<oldest->used))oldest=&c;
            if(!oldest)break;
            release(*oldest);
        }
    }
    void clear(){
        if(!checked)return;
        for(auto &clip:clips){
            release(clip);
            clip=Clip{};
        }
        for(auto &pool:choices)pool.clear();
        order=0;
        checked=false;
    }
} miniAtlas;

bool miniHidden=false;
bool miniVisible(){return showMini && !miniHidden;}
bool mouseAction(MiniAction a){return a>=MouseChase && a<=MouseDouble;}

// 一帧只取最新的实际操作。按下沿可以直接接管画面，持续输入和重复通知不能重播起势。
struct MiniReaction {
    MiniAction action=NoAction,pulse=NoAction;
    MiniAtlas::Clip *clip=nullptr;
    DWORD start=0,pulsed=0;
    unsigned release=0;
    int index=0;
    static constexpr unsigned leadMs=64,joinMs=36,tailMs=72;

    void signal(MiniAction id,DWORD now){
        if(id==NoAction)return;
        pulse=id;
        pulsed=now;
    }
    static unsigned flightMs(MiniAction id){return id==KeySpace?240:160;}
    static unsigned tapMs(MiniAction id){
        switch(id){
        case KeyChord:case MouseDouble:return 144;
        case KeyEnter:case KeyErase:return 108;
        case MouseTap:case MouseMenu:case PadFace:return 80;
        default:return 0;
        }
    }
    static int span(int first,int end,unsigned ms,unsigned duration){
        return first+int((end-first)*ms/duration);
    }
    // 80 像素原画只显示约 40 个逻辑像素。按阶段取样，首帧就给出可辨识的姿势。
    int sample(unsigned ms,bool held){
        const auto &s=clip->timing;
        if(action==KeyTired){
            auto tick=actionFrameNumber(ms,s.fps);
            return tick<unsigned(s.duration())?s.frameIndex(int(tick)):-1;
        }
        int tail=s.enter+s.loop,end=tail+s.leave;
        if(action==KeyHop || action==KeySpace){
            unsigned flight=flightMs(action),up=action==KeySpace?96:80;
            int peak=s.enter+s.loop/2,land=tail+s.leave/3;
            if(ms<up)return span(s.enter/4,peak,ms,up);
            if(ms<flight)return span(peak,land,ms-up,flight-up);
            return ms<flight+tailMs && land<end?span(land,end,ms-flight,tailMs):-1;
        }
        if(ms<leadMs)return span(s.enter/2,s.enter,ms,leadMs);
        if(unsigned tap=tapMs(action)){
            if(ms<leadMs+tap)return span(s.enter,tail,ms-leadMs,tap);
            ms-=leadMs+tap;
        }else{
            // 长状态以原帧率循环。松开时把本轮剩余姿势压缩到 36 ms，再接一次收尾。
            if(held)release=0;
            else if(!release)release=ms;
            auto pos=int(actionFrameNumber((release?release:ms)-leadMs,s.fps)%s.loop);
            if(!release)return s.enter+pos;
            ms-=release;
            if(ms<joinMs)return span(s.enter+pos,tail,ms,joinMs);
            ms-=joinMs;
        }
        return ms<tailMs && s.leave?span(tail,end,ms,tailMs):-1;
    }
    void update(DWORD now,MiniAction sustain){
        MiniAction fresh=LONG(now-pulsed)<=80?pulse:NoAction;
        pulse=NoAction;
        if(action!=NoAction){
            // 重复敲击沿用原相位。已落地时允许起新的一跳，短动作收尾时直接回到手势。
            if(fresh==action){
                if((action==KeyHop || action==KeySpace) && now-start>=flightMs(action))start=now;
                if(unsigned tap=tapMs(action);tap && now-start>=leadMs+tap)start=now-leadMs;
            }
            index=sample(now-start,sustain==action);
            if(index<0){action=NoAction;clip=nullptr;}
            else if(fresh==NoAction || fresh==action)return;
        }
        auto next=fresh!=NoAction?fresh:sustain;
        auto *nextClip=miniAtlas.load(next,true);
        if(!nextClip)return;
        clip=nextClip;
        action=next;
        start=now;
        release=0;
        index=sample(0,true);
    }
};

struct MiniPet {
    bool held[256+16]{},rawHeld[256]{};
    int recent=0,target=-1,pending=-1;
    PointF pos,goal,next;
    float remaining=0,duration=0,height=0,travel=0;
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

    MiniReaction reaction;
    DWORD changed=0,stroke=0,moved=0,wheeled=0,clicked=0;
    unsigned slowMoves=0;
    DWORD slowStart=0;
    unsigned streak=0;
    bool left=false,rightButton=false,dragging=false,mouseOnRight=false;
    POINT press{};
    bool facingLeft=false,stickLeft[2]{},stickLive[2]{};
    int padTap=-1;
    DWORD padAt=0;
    PointF padFeet[16]{};
    ULONGLONG padOrder[16]{},padSerial=0;
    static constexpr int mouseTarget=272;

    void input(int vk,bool down,DWORD now=GetTickCount()){
        if(!miniVisible() || rawHeld[vk]==down)return;
        keyboardEvent=true;
        changed=now;
        rawHeld[vk]=down;
        if(!down)return;
        if(mouseAction(reaction.action) || mouseAction(reaction.pulse))reaction={};
        moved=wheeled=0;
        recent=vk;
        streak=stroke && now-stroke<=220?streak+1:1;
        stroke=now;
        // 按下沿计数，系统自动重复及键帽的延时高亮都不算新的敲击。
        bool chord=std::count(std::begin(rawHeld),std::end(rawHeld),true)>1;
        bool modifier=rawHeld[VK_LSHIFT] || rawHeld[VK_RSHIFT] || rawHeld[VK_LCONTROL] ||
            rawHeld[VK_RCONTROL] || rawHeld[VK_LMENU] || rawHeld[VK_RMENU] ||
            rawHeld[VK_LWIN] || rawHeld[VK_RWIN];
        MiniAction id=chord && (modifier || streak<4)?KeyChord:
            vk==VK_SPACE?KeySpace:vk==VK_RETURN || vk==VK_SEPARATOR?KeyEnter:vk==VK_BACK?KeyErase:
            streak>=4?KeyRush:KeyHop;
        if(id!=KeyHop && id!=KeyRush && (id!=KeyChord || modifier))streak=0;
        reaction.signal(id,now);
    }
    void mouseButton(int vk,bool down,DWORD now){
        if(!miniVisible() || mode==keyboardOnly || (vk!=VK_LBUTTON && vk!=VK_RBUTTON))return;
        auto &heldButton=vk==VK_LBUTTON?left:rightButton;
        if(heldButton==down)return;
        heldButton=down;
        if(down){streak=0;wheeled=moved=0;}
        if(vk==VK_RBUTTON){
            if(down){clicked=0;reaction.signal(MouseMenu,now);}
            return;
        }
        if(!down){
            if(dragging)clicked=0;
            dragging=false;
            return;
        }
        POINT pt{};
        GetCursorPos(&pt);
        bool twice=clicked && now-clicked<=GetDoubleClickTime() &&
            std::abs(pt.x-press.x)<=GetSystemMetrics(SM_CXDOUBLECLK)/2 &&
            std::abs(pt.y-press.y)<=GetSystemMetrics(SM_CYDOUBLECLK)/2;
        press=pt;
        clicked=twice?0:now;
        reaction.signal(twice?MouseDouble:MouseTap,now);
    }
    void mouseInput(bool wheel,DWORD now,bool macro=false){
        if(!miniVisible() || mode==keyboardOnly)return;
        if(wheel){
            wheeled=now;
            streak=0;
            reaction.signal(MouseWheel,now);
            return;
        }
        if(!left && !rightButton && (!moved || now-moved>=110) && reaction.pulse==NoAction &&
           !mouseAction(reaction.action) && std::none_of(std::begin(rawHeld),std::end(rawHeld),[](bool v){return v;}))
            reaction.signal(MouseChase,now);
        moved=now;
        if(left && !dragging){
            POINT p{};
            // 后台宏会移动目标窗口内的指针，但不一定改变系统光标位置。
            if(macro || (GetCursorPos(&p) && (std::abs(p.x-press.x)>=4 || std::abs(p.y-press.y)>=4))){
                dragging=true;
                reaction.signal(MouseDrag,now);
            }
        }
    }
    // 原生慢移只有首尾两条通知。多个 Worker 可并行移动，重复开始不重播。
    void slowMove(bool begin,DWORD now){
        if(keySource==Physical || !miniVisible() || (mode!=2 && mode!=3))return;
        if(!begin){if(slowMoves)--slowMoves;return;}
        if(slowMoves++)return;
        slowStart=now;
        if(left || reaction.action==NoAction || reaction.action==MouseChase)mouseInput(false,now,true);
    }
    bool stick(int side,SHORT x,SHORT y){
        if(!miniVisible())return false;
        // 径向死区加回差，摇杆回中时不会连续进出动画。
        const int dead=side?XINPUT_GAMEPAD_RIGHT_THUMB_DEADZONE:XINPUT_GAMEPAD_LEFT_THUMB_DEADZONE;
        int limit=stickLive[side]?dead*4/5:dead;
        stickLive[side]=int64_t(x)*x+int64_t(y)*y>int64_t(limit)*limit;
        if(std::abs(int(x))>dead/2)stickLeft[side]=x<0;
        return stickLive[side] && miniAtlas.load(side?PadRight:PadLeft);
    }
    // 宏可以在同一帧完成多次按下和松开。只取最后一次新按下，不依赖控制器绘制顺序。
    void padEvent(int code,const XINPUT_GAMEPAD &before,const XINPUT_GAMEPAD &p){
        if(!miniVisible() || keySource==Physical)return;
        int id=-1;
        if(code==256 || code==257){
            constexpr WORD bits[]={1,8,2,4,XINPUT_GAMEPAD_Y,XINPUT_GAMEPAD_B,XINPUT_GAMEPAD_A,XINPUT_GAMEPAD_X,
                XINPUT_GAMEPAD_LEFT_SHOULDER,XINPUT_GAMEPAD_RIGHT_SHOULDER,0,0,0,0,
                XINPUT_GAMEPAD_LEFT_THUMB,XINPUT_GAMEPAD_RIGHT_THUMB};
            for(int i=0;i<16;++i)
                if(p.wButtons&~before.wButtons&bits[i])id=256+i;
        }else if(code>=258 && code<=261){
            bool right=code>=260;
            auto live=[right](const XINPUT_GAMEPAD &state){
                SHORT x=right?state.sThumbRX:state.sThumbLX,y=right?state.sThumbRY:state.sThumbLY;
                int dead=right?XINPUT_GAMEPAD_RIGHT_THUMB_DEADZONE:XINPUT_GAMEPAD_LEFT_THUMB_DEADZONE;
                return int64_t(x)*x+int64_t(y)*y>int64_t(dead)*dead;
            };
            if(!live(before) && live(p))id=270+right;
        }else if(code==262 || code==263){
            auto pressed=[code](const XINPUT_GAMEPAD &state){
                return (code==262?state.bLeftTrigger:state.bRightTrigger)>XINPUT_GAMEPAD_TRIGGER_THRESHOLD;
            };
            if(!pressed(before) && pressed(p))id=266+code-262;
        }else if(code==264)padTap=-1;
        if(id>=0){padTap=id;padAt=GetTickCount();}
    }
    static MiniAction padAction(int id){
        if(id<256)return NoAction;
        if(id<260)return PadDpad;
        if(id<264)return PadFace;
        if(id<266)return PadShoulder;
        if(id<268)return PadTrigger;
        return id==270?PadLeft:id==271?PadRight:NoAction;
    }
    void button(int id,bool down,float x,float y){
        if(!miniVisible())return;
        PointF feet(std::clamp(x,16.f,304.f),y);
        if(id>=256){
            padFeet[id-256]=feet;
            if(id==padTap && !down && GetTickCount()-padAt<=80 && miniAtlas.load(padAction(id)))down=true;
            if(down && !held[id]){
                padOrder[id-256]=++padSerial;
                reaction.signal(padAction(id),GetTickCount());
            }
        }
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
    void selectReaction(DWORD now){
        MiniAction sustain=NoAction;
        int padTarget=-1;
        if(mode==4){
            if(padTap>=0 && held[padTap] && now-padAt<=80 && miniAtlas.load(padAction(padTap))){
                pending=padTap;
                next=padFeet[padTap-256];
                padOrder[padTap-256]=++padSerial;
                reaction.signal(padAction(padTap),now);
            }
            padTap=-1;
            for(int i:{270,271,256,257,258,259,264,265,266,267}){
                if(!held[i])continue;
                if(padTarget>=0 && padOrder[i-256]<padOrder[padTarget-256])continue;
                sustain=padAction(i);
                padTarget=i;
            }
        }else{
            // 坐标变化只给已有追逐续时。抢占、停滞或丢失结束通知后，不再跟随裸坐标。
            if(slowMoves){
                if((reaction.pulse==NoAction?reaction.action:reaction.pulse)!=MouseChase ||
                   now-moved>=180 || now-slowStart>=30000)slowMoves=0;
                else if(mouseMotion.moved==now)moved=now;
            }
            auto count=std::count(std::begin(rawHeld),std::end(rawHeld),true);
            if(dragging)sustain=MouseDrag;
            else if(wheeled && now-wheeled<100)sustain=MouseWheel;
            else if(streak>=4 && now-stroke<180)sustain=KeyRush;
            else if(count==1 && now-changed>=600)sustain=KeyHold;
            else if(moved && now-moved<110 && !left && !rightButton && !count)sustain=MouseChase;
            if(streak>=8 && now-stroke>=420){
                if(!count && sustain==NoAction && now-stroke<800)reaction.signal(KeyTired,now);
                streak=0;
            }
        }
        const auto before=reaction.action;
        reaction.update(now,sustain);
        miniAtlas.trim(reaction.clip);
        if(padTarget>=0 && reaction.action==sustain && before!=sustain && target!=padTarget){
            pending=padTarget;
            next=padFeet[padTarget-256];
        }
        if(mouseAction(reaction.action)){
            // 在鼠标斜上方跟随，留出两键与滚轮。跨过中心一小段后才换边。
            bool wasRight=mouseOnRight;
            if(mouseX<mouseCenter-6)mouseOnRight=true;
            else if(mouseX>mouseCenter+6)mouseOnRight=false;
            PointF to(padLeft(mode==3)+mouseX+(mouseOnRight?21.f:-21.f),mouseY-20);
            if(target!=mouseTarget){pending=mouseTarget;next=to;}
            else{
                pending=-1; // 同帧键鼠交替时，取消较早键帽高亮留下的落点。
                if(wasRight!=mouseOnRight && remaining<=0)jump(to,.16f,12);
                else goal=to;
            }
            keyboardEvent=true;
        }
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
        travel=remaining=duration=seconds;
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
        selectReaction(now);
        recent=0;
        bool redirect=!resting && remaining>0 && reaction.action!=NoAction;
        bool startingJump=pending>=0 && (resting || remaining<=0 || redirect);
        if(startingJump){
            target=pending;
            pending=-1;
            resting=false;
            lastInput=now;
            if(std::abs(next.X-pos.X)>1)facingLeft=next.X<pos.X;
            if(redirect)goal=next;
            else if(target==VK_SPACE && reaction.action==KeySpace)jump(next,.24f,30);
            else jump(next,.16f,17);
            // 快速改落点时，80 ms 内对准新目标，保持当前抛物线的高度与相位。
            if(reaction.action!=NoAction)travel=std::min(.08f,remaining);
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
        // 休息时仅保留标签索引，重新互动再按需解码。
        if(miniAtlas.resident && !reaction.clip && now-lastInput>=sitAfter)miniAtlas.trim(nullptr,0);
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
        // 新反馈只修改当前跳跃的目标，完整的下一跳仍从落地后开始。
        float lift=0;
        if(remaining>0){
            float step=travel>0?std::min(dt/travel,1.f):1.f;
            travel=std::max(0.f,travel-dt);
            pos.X+=(goal.X-pos.X)*step;
            pos.Y+=(goal.Y-pos.Y)*step;
            remaining=std::max(0.f,remaining-dt);
            float t=remaining/duration;
            lift=4*height*t*(1-t);
        }else pos=goal;
        bool right=false;
        Bitmap *frame=mode!=4 && resting && remaining<=0?strollFrame(now,right):nullptr;
        if(reaction.action!=NoAction)wakePose=-1;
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
        bool custom=!frame && reaction.action!=NoAction;
        if(custom){
            frame=reaction.clip->frames.frame(reaction.index);
            if(reaction.clip->timing.directional){
                if(mouseAction(reaction.action))right=mouseOnRight;
                else if(reaction.action==PadLeft || reaction.action==PadRight)right=stickLeft[reaction.action==PadRight];
                else if(reaction.action==PadShoulder || reaction.action==PadTrigger)right=(target==264 || target==266);
                else if(reaction.action==PadDpad)right=target==259;
                else right=facingLeft;
            }
        }
        if(!frame)frame=idleFrame(tick-idleStart);
        constexpr float zoom=.132f;
        if(!sitting && stroll!=Stroll::Walking)oval(g,0x45000000,pos.X,pos.Y,10-lift*.2f,1.6f);
        auto saved=g.Save();
        g.TranslateTransform(pos.X,pos.Y-lift);
        if(right)g.ScaleTransform(-1,1);
        constexpr float miniZoom=cell*zoom/miniCell;
        if(custom)g.DrawImage(frame,RectF(-40*miniZoom,-76*miniZoom,miniCell*miniZoom,miniCell*miniZoom));
        else g.DrawImage(frame,RectF(-anchorX*zoom,-(sitting?260:anchorY)*zoom,cell*zoom,cell*zoom));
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
    mini.button(270+right,mini.stick(right,rawX,rawY) || down,x,y-14);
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
    bool pressed=value>XINPUT_GAMEPAD_TRIGGER_THRESHOLD;
    if(!pressed && value>=20 && miniVisible() && mini.held[266+right] && miniAtlas.load(PadTrigger))pressed=true;
    mini.button(266+right,pressed,x,126);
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
static std::string activeKey,lastRandom,finishedManual,activeSource;
static int activePack=0;
static unsigned chainDepth=0;
static bool adventure(int pack){return !anime && (pack==4 || pack==5);}
static std::string packId(std::string name){
    for(char &c:name)if(c>='A' && c<='Z')c+='a'-'A';
    return "pet-"+name;
}
static ULONGLONG nextRandom=0,randomEnd=0;
static int frequency=1;

// 情景决定唯一标签，播放表只负责该标签下的可选动作及其内部衔接。
enum class Source { Drag, Voice, Chat, Task, Macro, Count, Touch, Alert };
struct Phase {
    std::string_view name;
    Source source;
    int priority;
};
static constexpr Phase phases[]={
    {"Drag",Source::Drag,100},
    {"Wake",Source::Voice,90},{"Hear",Source::Voice,90},{"Think",Source::Voice,90},
    {"Speak",Source::Voice,90},{"Follow",Source::Voice,90},{"Chat",Source::Chat,85},
    {"Task",Source::Task,70},{"Cmd",Source::Macro,60}
};
struct Request {
    std::string_view tag;
    Source source{};
    int priority=0;
    ULONGLONG serial=0,ready=0,expires=0;
    const PetProgram *program=nullptr;
    bool resume=false,ending=false,failed=false;
};
static std::array<Request,size_t(Source::Count)> states;
static Request effect;
static ULONGLONG serial=0,responding=0,alertAfter=0;
static bool hidden=false;
static Request &state(Source source){return states[size_t(source)];}
static constexpr ULONGLONG reactionLimit=60000,storyLimit=75000;
static constexpr unsigned readingMs=18000;
static std::vector<std::string_view> history;
struct Part : ActionEntry {
    Sequence timing;
    std::string_view entryId{}; // 仅自动播放入口的首段携带，成功解码后才计入历史。
    bool optional=false;
};
static std::vector<Part> parts;
static size_t part=0;
static ULONGLONG deadline=0;
static struct {
    int pack=0;
    ULONGLONG elapsed=0;
    std::string source,row;
} paused;
static bool manualPending=false;
static std::string manualRow;

// 同类提示只保留最近的一条，各标签独立冷却。用户对话可打断狩猎和冒险，后台提示仍等到空闲。
struct Context {
    std::string_view tag;
    int group;
    ULONGLONG expires=0,ready=0;
    bool fromWeather=false;
};
static Context contexts[]={
    {"Rain",0},{"Snow",0},{"Cold",0},{"Hot",0},{"Sunny",0},
    {"Sick",1},{"Hungry",1},{"CpuBusy",2},{"GpuBusy",3},
    {"SaluteHi",4},{"HomeAgain",4},{"Farewell",4},{"Grateful",4},{"Compliment",4},
    {"RootFor",4},{"BlueMood",4},{"BirthdayWish",4},{"Thirsty",4},{"SleepWell",4}
};
static Context *contextFor(std::string_view tag){
    for(auto &c:contexts)if(tag==c.tag)return &c;
    return nullptr;
}
static void clearContexts(){
    for(auto &c:contexts)c.expires=0;
}
extern "C" void desk_context(const char *tag,int weather){
    if(peripheral || anime || hidden || !frequency)return;
    if(std::string_view(tag)=="ClearWeather"){
        for(auto &c:contexts)if(c.fromWeather)c.expires=0;
        return;
    }
    auto *cue=contextFor(tag);
    if(!cue || (weather && cue->group!=0))return;
    const auto now=GetTickCount64();
    for(auto &c:contexts)if(c.group==cue->group){
        // 自动刷新不覆盖用户刚刚说出的天气。
        if(weather && c.expires>now && !c.fromWeather)return;
        c.expires=0;
    }
    cue->fromWeather=weather!=0;
    if(now>=cue->ready)cue->expires=now+180000;
}

// 连续三个有效的 5 秒区间才提示。负载回落到 80% 以下才允许下一次越线。
struct LoadThreshold {
    int count=0;
    bool busy=false;
    bool crossed(double percent){
        if(percent>=0 && percent<80)busy=false;
        if(!(percent>=95 && percent<=100) || busy){count=0;return false;}
        if(++count<3)return false;
        busy=true;
        return true;
    }
};
struct LoadSample {
    enum {Cpu=1,Gpu=2};
    LoadThreshold cpu,gpu;
    ULONGLONG last=0,idle=0,total=0;
    PDH_HQUERY query=nullptr;
    PDH_HCOUNTER engine=nullptr;
    ~LoadSample(){if(query)PdhCloseQuery(query);}
    double processor(){
        FILETIME i,k,u;
        if(!GetSystemTimes(&i,&k,&u)){total=0;return -1;}
        auto time=[](FILETIME f){return (ULONGLONG(f.dwHighDateTime)<<32)|f.dwLowDateTime;};
        const auto sum=time(k)+time(u),rest=time(i);
        const auto elapsed=sum-total,unused=rest-idle;
        const bool valid=total && sum>total && unused<=elapsed;
        total=sum;
        idle=rest;
        return valid?100.*(elapsed-unused)/elapsed:-1;
    }
    // 与状态栏相同，只合并同一显卡同一引擎的占用，取最忙引擎，不能将多卡或多引擎相加。
    static double peak(const PDH_FMT_COUNTERVALUE_ITEM_W *items,DWORD count){
        std::unordered_map<std::wstring_view,double> engines;
        double result=-1;
        for(DWORD n=0;n<count;n++){
            const auto &v=items[n].FmtValue;
            if(!items[n].szName || (v.CStatus!=PDH_CSTATUS_VALID_DATA && v.CStatus!=PDH_CSTATUS_NEW_DATA)
                || !(v.doubleValue>=0 && v.doubleValue<=100))continue;
            std::wstring_view name(items[n].szName);
            const auto pos=name.find(L"_luid_");
            if(!name.starts_with(L"pid_") || pos==name.npos || name.find(L"_eng_")==name.npos)continue;
            result=std::max(result,engines[name.substr(pos)]+=v.doubleValue);
        }
        return std::min(100.,result);
    }
    double graphics(){
        if(!query){
            if(PdhOpenQueryW(nullptr,0,&query)!=ERROR_SUCCESS)return -1;
            if(PdhAddEnglishCounterW(query,L"\\GPU Engine(*)\\Utilization Percentage",0,&engine)!=ERROR_SUCCESS)
                return -1;
        }
        if(!engine || PdhCollectQueryData(query)!=ERROR_SUCCESS)return -1;
        DWORD bytes=0,count=0;
        if(PdhGetFormattedCounterArrayW(engine,PDH_FMT_DOUBLE,&bytes,&count,nullptr)!=PDH_MORE_DATA
            || !bytes || bytes>4*1024*1024)return -1;
        std::vector<BYTE> buffer(bytes);
        auto items=reinterpret_cast<PDH_FMT_COUNTERVALUE_ITEM_W*>(buffer.data());
        if(PdhGetFormattedCounterArrayW(engine,PDH_FMT_DOUBLE,&bytes,&count,items)!=ERROR_SUCCESS)return -1;
        return peak(items,count);
    }
    unsigned collect(unsigned enabled){
        const auto now=GetTickCount64();
        const bool valid=last && now>last && now-last<=10000;
        last=now;
        double c=(enabled&Cpu)?processor():-1,g=-1;
        if(enabled&Gpu)try{g=graphics();}catch(const std::bad_alloc &){}
        return (cpu.crossed(valid?c:-1)?Cpu:0)|(gpu.crossed(valid?g:-1)?Gpu:0);
    }
};
// 只在装有对应动作时启动一个采样线程。PDH 的查询和释放都在后台，绘制线程只取越线信号。
static struct LoadWatch {
    std::thread worker;
    std::mutex mutex;
    std::condition_variable changed;
    std::atomic<unsigned> alerts=0;
    unsigned wanted=0,generation=0;
    ULONGLONG probe=0;
    static constexpr unsigned quit=4;
    void run(){
        for(;;){
            std::unique_lock lock(mutex);
            changed.wait(lock,[&]{return wanted!=0;});
            if(wanted==quit)return;
            const auto mask=wanted,version=generation;
            lock.unlock();
            LoadSample sample;
            for(;;){
                const auto high=sample.collect(mask);
                std::unique_lock guard(mutex);
                if(generation!=version)break;
                if(high)alerts.fetch_or(high);
                if(changed.wait_for(guard,std::chrono::seconds(5),[&]{return generation!=version;}))break;
            }
        }
    }
    void enable(unsigned mask){
        if(mask==wanted)return;
        std::lock_guard lock(mutex);
        if(!worker.joinable()){
            try{worker=std::thread(&LoadWatch::run,this);}
            catch(const std::exception &){return;}
        }
        ++generation;
        wanted=mask;
        alerts=0;
        changed.notify_one();
    }
    void pause(){probe=0;enable(0);}
    void close(){
        if(worker.joinable()){
            enable(quit);
            worker.join();
            wanted=0;
        }
        probe=0;
    }
    ~LoadWatch(){close();}
    void poll(ULONGLONG now){
        if(now>=probe){
            probe=now+60000;
            unsigned mask=0;
            std::string candidates;
            for(const auto &p:petPrograms)
                if(p.tags.find("|CpuBusy|")!=p.tags.npos || p.tags.find("|GpuBusy|")!=p.tags.npos){
                    candidates+=p.steps;
                    candidates+=',';
                }
            for(const auto &entry:availableActions(candidates)){
                Sequence timing;
                int columns;
                std::string stem;
                if(!timing.timing(entry.row,stem,columns))continue;
                for(const auto &p:petPrograms)if(p.steps==entry.key){
                    if(p.tags.find("|CpuBusy|")!=p.tags.npos)mask|=LoadSample::Cpu;
                    if(p.tags.find("|GpuBusy|")!=p.tags.npos)mask|=LoadSample::Gpu;
                }
            }
            enable(mask);
        }
        if(!alerts.load())return;
        const auto high=alerts.exchange(0);
        if(high&LoadSample::Cpu)desk_context("CpuBusy",0);
        if(high&LoadSample::Gpu)desk_context("GpuBusy",0);
    }
} loadWatch;

static const ActionEntry *findAction(const Actions &pool,std::string_view key){
    if(key=="Read")key="RMT_Read_Loop.webp";
    else if(key=="Doze")key="RMT_Doze_Loop.webp";
    auto it=std::find_if(pool.begin(),pool.end(),[&](const auto &a){return a.key==key;});
    return it==pool.end()?nullptr:&*it;
}
static ULONGLONG actionEnd(){
    const auto fps=actionFps();
    return actionStart+(actionCycleFrames()*1000+fps/2)/fps;
}
static bool manualActive(){return !responding && !randomEnd && !activeKey.empty();}
static void pauseManual(ULONGLONG now){
    if(!manualActive())return;
    finishedManual=activeKey;
    if(deskAction!=DeskAction::Sequence || sequence.continuous)
        paused={activePack,(now>actionStart?now-actionStart:0)+(deskAction==DeskAction::Sleep?dozeDurationMs:0),
                activeSource,manualRow};
}
// 切换画面时释放上一份图集。各来源的业务状态、当前编排与点播书签分开管理。
static void clearFrame(){
    activeKey.clear();
    activeSource.clear();
    activePack=0;
    manualRow.clear();
    currentFrame.source=nullptr;
    reading=Reading{};
    playback.clip=nullptr;
    actionFrames=Frames{};
    followupFrames=Frames{};
    sequence=Sequence{};
    deskAction=DeskAction::Idle;
    actionFacing={};
    ++idleTurn;
    idleStart=actionStart=GetTickCount64();
    attention=Attention{};
}
static void finishTemporary(){
    chainDepth=0;
    responding=0;
    parts.clear();
    part=0;
    deadline=nextRandom=randomEnd=0;
    if(!activeKey.empty() || !attention.dizzy.poses.empty())clearFrame();
}
static void resetAction(){
    finishTemporary();
    clearContexts();
    states={};
    effect={};
    paused={};
    manualPending=false;
    finishedManual.clear();
    history.clear();
    alertAfter=0;
    lastRandom.clear();
}
static Request *foreground(ULONGLONG now){
    Request *best=nullptr;
    for(auto &r:states){
        if(r.expires && now>=r.expires){
            if(r.source==Source::Macro)working=false;
            r={};
        }
        if(r.serial && now>=r.ready && (!best || r.priority>best->priority))best=&r;
    }
    // 短反馈一旦被遮住就过期，不排队等待下一次空闲。
    if(effect.serial && ((best && best->priority>effect.priority) ||
        (effect.priority<55 && (manualPending || paused.pack || (manualActive() && !adventure(activePack))))))effect={};
    if(effect.serial && (!best || effect.priority>best->priority))best=&effect;
    // 即使前台仍在循环，新到达的后台阶段也只能恢复到中段。
    if(best)for(auto &other:states)if(other.serial && &other!=best)other.resume=true;
    return best;
}
static bool anyState(){
    return std::any_of(states.begin(),states.end(),[](const auto &r){return r.serial!=0;});
}
extern "C" int desk_in_conversation(){
    return state(Source::Voice).serial || state(Source::Chat).serial ||
        (effect.serial && (effect.source==Source::Voice || effect.source==Source::Chat));
}
extern "C" void desk_frequency(int value){
    if(peripheral || value<0 || value>10 || frequency==value)return;
    frequency=value;
    nextRandom=0;
    if(frequency)return;
    // 只停演出，当前业务状态仍然接收取消和结束消息。重新开启时只恢复仍在进行的中段。
    loadWatch.pause();
    clearContexts();
    effect={};
    paused={};
    manualPending=false;
    finishedManual.clear();
    for(auto &r:states)if(r.serial)r.resume=true;
    finishTemporary();
    attention=Attention{};
}
// 恢复可见性或切换输入源时重建按住状态，不补发隐藏期间的点击。
static void restoreMiniHolds(){
    if(!miniVisible())return;
    auto down=[](int id){
        return (keySource!=Macro && keys.physical[id].held) || (keySource!=Physical && keys.macro[id].held);
    };
    for(int id=VK_XBUTTON2+1;id<256;id++)if(down(id)){
        mini.rawHeld[id]=true;
        mini.recent=id;
        mini.changed=GetTickCount();
    }
    if(mode!=keyboardOnly){
        mini.left=down(VK_LBUTTON);
        mini.rightButton=down(VK_RBUTTON);
        if(mini.left)GetCursorPos(&mini.press);
    }
}
extern "C" void desk_visibility(int value){
    if(peripheral){
        // 重新显示时只响应仍按住的键，避免隐藏期间的短按高亮触发补跳。
        bool reveal=miniHidden && !value;
        if(reveal){
            for(auto &k:keys.physical)if(!k.held)k.pressed=0;
            for(auto &k:keys.macro)if(!k.held)k.pressed=0;
        }
        miniHidden=value!=0;
        if(miniHidden){
            mini=MiniPet{};
            miniAtlas.trim(nullptr,0);
        }
        else if(reveal)restoreMiniHolds();
        return;
    }
    hidden=value!=0;
    if(!hidden)return;
    loadWatch.pause();
    clearContexts();
    state(Source::Drag)={};
    effect={};
    for(auto &r:states)if(r.serial)r.resume=true;
    pauseManual(GetTickCount64());
    finishTemporary();
    attention=Attention{};
}
static void signalPhase(std::string_view event,bool snapshot){
    if(peripheral || anime)return;
    const auto now=GetTickCount64();
    for(auto &p:phases){
        if(p.name!=event)continue;
        if(p.source==Source::Drag && hidden)return;
        auto &r=state(p.source);
        if(p.source==Source::Macro)working=true;
        const auto until=p.source==Source::Drag?0:now+reactionLimit;
        if(r.tag==event){
            r.expires=until;
            if(snapshot && r.failed){r.failed=false;r.resume=true;}
            return;
        }
        if(effect.source==p.source)effect={};
        r={p.name,p.source,p.priority,++serial,now+(p.source==Source::Macro && !snapshot?300:0),until};
        r.resume=snapshot || hidden || !frequency;
        for(const auto &other:states)
            if(other.priority>p.priority && other.ready<=now && (!other.expires || now<other.expires))r.resume=true;
        if(effect.priority>p.priority)r.resume=true;
        return;
    }
    if(snapshot)return;
    // 只有仍然可见且前序匹配的阶段可以播放同一套动作的正常收尾。
    static constexpr struct {std::string_view name; Source source; std::string_view prior;} ends[]={
        {"Drop",Source::Drag,"Drag"},{"Heard",Source::Voice,"Hear"},{"Spoken",Source::Voice,"Speak"},
        {"Answer",Source::Chat,"Chat"},{"TaskEnd",Source::Task,"Task"},{"CmdEnd",Source::Macro,"Cmd"},
        {"VoiceCancel",Source::Voice,{}},{"ChatCancel",Source::Chat,{}},
        {"TaskCancel",Source::Task,{}},{"CmdCancel",Source::Macro,{}}
    };
    for(auto &e:ends){
        if(e.name!=event)continue;
        auto &r=state(e.source);
        if(!e.prior.empty() && e.prior!=r.tag)return;
        if(e.source==Source::Macro)working=false;
        if(effect.source==e.source)effect={};
        if(!hidden && !e.prior.empty() && r.serial==responding && r.program && !r.program->end.empty()
           && (!r.expires || now<r.expires)){
            effect=r;
            effect.ending=true;
            effect.resume=false;
            effect.serial=++serial;
            if(e.source==Source::Drag)effect.priority=82;
        }
        r={};
        return;
    }
    if(hidden || !frequency)return;
    static constexpr std::string_view touches[]={"Touch1","Touch2","Touch3","Touch4"};
    static constexpr std::string_view doubles[]={"Double1","Double2","Double3","Double4"};
    for(size_t i=0;i<std::size(touches);i++){
        if(event!=touches[i])continue;
        const bool live=effect.serial && (effect.serial!=responding || now<actionEnd());
        if(live && effect.tag==doubles[i])return;
        const bool again=live && effect.tag==touches[i];
        if(!effect.serial || effect.priority<=80)
            effect={again?doubles[i]:touches[i],Source::Touch,80,++serial};
        return;
    }
    for(std::string_view tag:{"Alert1","Alert2","Alert3"}){
        if(event==tag && now>=alertAfter && !effect.serial)
            effect={tag,Source::Alert,50,++serial};
    }
}
extern "C" void desk_react(const char *event){signalPhase(event,false);}
extern "C" void desk_snapshot(const char *event){signalPhase(event,true);}
static bool loadPair(const std::filesystem::path &folder,const wchar_t *first,int columns,int rows,
                     const wchar_t *second,int nextColumns,int nextRows){
    Frames initial;
    const auto followup=Extensions{}.file(folder.filename(),second);
    if(followup.empty() || !loadFrames(folder/first,columns,rows,initial)
        || !loadFrames(followup,nextColumns,nextRows,followupFrames))return false;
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
        next.hunt=!anime && entry.pack==5;
        sequence=next;
        break;
    }
    default:return false;
    }
    activePack=entry.pack;
    activeSource=packId(folder.filename().string());
    activeKey=entry.key;
    deskAction=entry.kind;
    actionStart=GetTickCount64();
    return true;
}
static bool loopAllowed(const std::string &key){
    return petManualLoops.find("|"+key+"|")!=petManualLoops.npos;
}
static bool startManual(const ActionEntry &entry){
    if(!playAction(entry))return false;
    manualRow=entry.row;
    if(deskAction==DeskAction::Sequence)
        sequence.continuous=anime ? sequence.repeat>1 : !adventure(activePack) && loopAllowed(activeKey);
    return true;
}
static void resumeManual(){
    auto saved=std::move(paused);
    paused={};
    manualPending=false;
    const auto pool=availableActions();
    const auto *entry=findAction(pool,finishedManual);
    if(!entry || (saved.pack && (entry->pack!=saved.pack || saved.row!=entry->row ||
       packId(entry->folder.filename().string())!=saved.source)) || !startManual(*entry))return;
    actionStart-=std::min(actionStart,saved.elapsed);
}
extern "C" void desk_cycle_action(int returnIdle){
    if(peripheral || hidden || !frequency)return;
    auto previous=manualActive()?activeKey:finishedManual;
    manualPending=false;
    paused={};
    finishedManual.clear();
    if(effect.priority<55)effect={};
    if(!responding)finishTemporary();
    if(returnIdle)return;
    const auto pool=availableActions();
    auto it=std::find_if(pool.begin(),pool.end(),[&](const auto &a){return a.key==previous;});
    if(it==pool.end())it=pool.begin();
    else ++it;
    // 正在拖动或应答时只替换预定的点播项，不打断业务状态。
    const bool defer=responding || foreground(GetTickCount64());
    for(;it!=pool.end();++it){
        if(defer || startManual(*it)){
            finishedManual=it->key;
            manualPending=defer;
            return;
        }
    }
}
// 只延长已经确认首尾相接的中段，按完整轮数补足时长。入场和收尾都只播一次。
static unsigned extendLoop(Sequence &timing,unsigned extraMs){
    const unsigned loop=timing.loop*1000;
    const int count=std::min(100-timing.repeat,int((extraMs*timing.fps+loop/2)/loop));
    timing.repeat+=count;
    return (count*loop+timing.fps/2)/timing.fps;
}
static unsigned targetMs(bool story){
    return story?std::uniform_int_distribution<unsigned>(35000,55000)(actionRng)
                :std::uniform_int_distribution<unsigned>(10000,16000)(actionRng);
}
// 开播前核对整组的帧表和时长。旧版独立前作可省略或单独播放，残缺的续篇不能跳到结尾。
static bool prepare(const PetProgram &p,const Actions &pool,bool automatic,bool ending,unsigned prefixMs=0){
    parts.clear();
    part=0;
    if(!p.end.empty()){
        auto end=findAction(pool,p.end);
        Sequence timing;
        std::string stem;
        int columns;
        if(!end || !timing.timing(end->row,stem,columns))return false;
        if(ending){
            parts.push_back({*end,timing});
            return true;
        }
    }
    auto list=p.steps;
    bool prelude=false,missing=false;
    unsigned duration=0,loops=0;
    while(!list.empty()){
        auto key=takeStep(list);
        const bool optional=key.starts_with('?');
        if(optional)key.remove_prefix(1);
        auto entry=findAction(pool,key);
        if(!entry){missing|=!optional;continue;}
        Sequence timing;
        if(entry->kind==DeskAction::Sequence){
            std::string stem;
            int columns;
            if(!timing.timing(entry->row,stem,columns)){
                if(optional)continue;
                return false;
            }
            if(automatic && loopAllowed(entry->key))++loops;
            else if(!automatic)timing.repeat=1;
            duration+=(timing.duration()*1000+timing.fps/2)/timing.fps;
        }else if(entry->kind==DeskAction::Read)duration+=readingMs;
        else if(entry->kind==DeskAction::Doze)duration+=dozeDurationMs+6000;
        prelude|=optional;
        parts.push_back({*entry,timing,{},optional});
    }
    if(parts.empty() || (missing && !(prelude && parts.size()==1)))return false;
    if(automatic)parts.front().entryId=p.id;
    if(loops){
        const auto target=targetMs(parts.size()>1);
        for(auto &clip:parts){
            if(duration>=target)break;
            if(clip.kind==DeskAction::Sequence && loopAllowed(clip.key)){
                duration+=extendLoop(clip.timing,(target-duration)/loops);
                --loops;
            }
        }
    }
    return !automatic || prefixMs+duration<=storyLimit;
}
static bool startPart(Request *r){
    if(part>=parts.size())return false;
    const size_t first=part;
    if(!playAction(parts[part])){
        // 开场或饭点提示后的可选前作损坏时，仍可从完整的剧情第一段开始。
        if(!parts[part].optional || part+1>=parts.size())return false;
        clearFrame();
        if(!playAction(parts[++part]))return false;
    }
    if(r){
        const bool hold=r!=&effect && part+1==parts.size();
        // 点击、通知和正常收尾遵循审定轮数。持续业务只在等待段循环。
        if(r!=&effect)sequence.repeat=1;
        sequence.continuous=hold;
        if(hold && r->resume)actionStart-=(sequence.enter*1000+sequence.fps/2)/sequence.fps;
        responding=r->serial;
        if(r->source==Source::Alert)alertAfter=actionStart+10000;
    }else{
        if(!first)deadline=actionStart+storyLimit;
        if(auto id=parts[first].entryId;!id.empty()){
            std::erase(history,id);
            history.push_back(id);
            if(history.size()>8)history.erase(history.begin());
        }
        if(deskAction==DeskAction::Sequence)sequence.repeat=parts[part].timing.repeat;
        if(deskAction==DeskAction::Read)randomEnd=actionStart+readingMs;
        else if(deskAction==DeskAction::Doze)randomEnd=actionStart+dozeDurationMs+6000;
        else randomEnd=actionEnd();
    }
    return true;
}
static bool nextPart(Request *r){
    if(++part>=parts.size())return false;
    clearFrame();
    return startPart(r);
}
// 每个标签只匹配完整名称。每个入口至多一票。优先未播过的，候选不足才从最早的记录开始放宽。
static bool chooseProgram(std::string_view tag,Request *r=nullptr,unsigned prefixMs=0){
    const std::string token="|"+std::string(tag)+"|";
    std::vector<const PetProgram*> choices;
    const bool contextual=!r && contextFor(tag);
    std::string wanted;
    for(const auto &p:petPrograms){
        if(r && r->program && r->program!=&p)continue;
        if(p.tags.find(token)==p.tags.npos)continue;
        choices.push_back(&p);
        if(r || contextual){wanted+=p.steps;wanted+=',';wanted+=p.end;wanted+=',';}
    }
    if(choices.empty())return false;
    std::shuffle(choices.begin(),choices.end(),actionRng);
    if(!r && !history.empty()){
        auto rank=[](auto *p){
            auto it=std::find(history.begin(),history.end(),p->id);
            return it==history.end()?0:int(it-history.begin())+1;
        };
        std::stable_sort(choices.begin(),choices.end(),[&](auto a,auto b){return rank(a)<rank(b);});
    }
    const auto pool=availableActions(wanted);
    for(auto p:choices){
        if(!prepare(*p,pool,!r,r && r->ending,prefixMs))continue;
        if(r && r->resume)part=parts.size()-1;
        if(!prefixMs && !startPart(r))continue;
        if(r)r->program=p;
        return true;
    }
    parts.clear();
    return false;
}
static bool playContext(Context &cue,ULONGLONG now){
    if(now<cue.ready)return false;
    const bool played=chooseProgram(cue.tag);
    // 对话短句可再次主动触发，环境提示仍按十五分钟冷却。
    cue.ready=now+(played?(cue.group==4?10000:900000):5000);
    if(played)attention=Attention{};
    return played;
}
static bool playAmbient(std::string_view tag,ULONGLONG now){
    if(tag=="Meal" && playContext(*contextFor("Hungry"),now)){
        // 饭点的饥饿提示作为已开播的前奏。只预排完整剧情，下一段仍到接缝处才解码。
        auto intro=std::move(parts.front());
        parts.clear();
        chooseProgram(tag,nullptr,unsigned(randomEnd-actionStart));
        parts.insert(parts.begin(),std::move(intro));
        return true;
    }
    return chooseProgram(tag);
}
// 本地时间只在待机到点时读取。每个窗口只占一次机会，跨午夜仍属于同一晚。
static std::string_view idleTag(const SYSTEMTIME &local){
    const int h=local.wHour;
    const int slot=h>=11 && h<13?0:h==13?1:h>=18 && h<20?2:h>=22 || h<6?3:-1;
    if(slot<0)return "General";
    FILETIME ft{};
    if(!SystemTimeToFileTime(&local,&ft))return "General";
    const ULONGLONG hours=((ULONGLONG(ft.dwHighDateTime)<<32)|ft.dwLowDateTime)/36000000000ULL;
    const auto day=(hours-6)/24;
    static ULONGLONG seen[4]{};
    if(seen[slot]==day)return "General";
    seen[slot]=day;
    return slot==3?"Night":slot==1?"Lunch":"Meal";
}
// 只接续完整、已安装的同类片段。先走同一武器或主题的下一步，再从同包换组。
static constexpr unsigned followChance(unsigned depth){
    return depth==0?80:depth==1?50:depth==2?30:10;
}
static bool continueAdventure(bool manual){
    if(!adventure(activePack) || activeKey.empty())return false;
    if(std::uniform_int_distribution<unsigned>(0,99)(actionRng)>=followChance(chainDepth))return false;
    const auto pack=activePack;
    const auto previous=activeKey;
    const auto pool=availableActions();
    std::string_view family,earlier;
    const auto token="|"+previous+"|";
    for(auto group:petFamilies){
        auto pos=group.find(token);
        if(pos!=group.npos){earlier=group.substr(0,pos+1);family=group.substr(pos+token.size()-1);break;}
    }
    std::vector<const ActionEntry*> options;
    for(const auto &entry:pool){
        if(entry.pack!=pack || entry.key==previous)continue;
        if(!manual && std::any_of(parts.begin(),parts.end(),[&](const auto &p){return p.key==entry.key;}))continue;
        options.push_back(&entry);
    }
    std::shuffle(options.begin(),options.end(),actionRng);
    auto rank=[&](const auto *entry){
        const auto needle="|"+entry->key+"|";
        const auto pos=family.find(needle);
        return pos==family.npos && earlier.find(needle)!=earlier.npos?family.size():pos;
    };
    std::stable_sort(options.begin(),options.end(),[&](auto a,auto b){return rank(a)<rank(b);});
    clearFrame();
    for(const auto *entry:options){
        if(manual){
            if(!startManual(*entry))continue;
            finishedManual=entry->key;
        }else{
            // 场景从入口开始，跳过中间段，避免从剧情中途切入。
            const auto program=std::find_if(std::begin(petPrograms),std::end(petPrograms),[&](const auto &p){
                auto list=p.steps;
                return p.tags.find("|General|")!=p.tags.npos && takeStep(list)==entry->key;
            });
            if(program==std::end(petPrograms) || !prepare(*program,pool,true,false) || !startPart(nullptr))continue;
        }
        chainDepth=std::min(3u,chainDepth+1);
        return true;
    }
    return false;
}
static bool updateReaction(ULONGLONG now){
    auto *r=foreground(now);
    if(r && responding==r->serial){
        if(sequence.continuous || now<actionEnd())return true;
        if(nextPart(r))return true;
        if(r==&effect)effect={};
        else r->failed=true;
        r=foreground(now);
    }
    if(responding)finishTemporary();
    if(!r)return false;
    if(r->failed)return true;
    pauseManual(now);
    finishTemporary();
    if(chooseProgram(r->tag,r))return true;
    if(r==&effect)effect={};
    else r->failed=true;
    return true;
}
static unsigned idleDelay(){
    // 1 档沿用原有的 30～60 秒。10 档在同一帧衔接下一项，缺包时仍退避。
    constexpr unsigned seconds[]={0,30,24,18,13,9,6,4,2,1,0};
    const unsigned min=seconds[frequency]*1000;
    return min?std::uniform_int_distribution<unsigned>(min,min*2)(actionRng):0;
}
static void autoplay(ULONGLONG now,bool busy){
    if(hidden)return;
    static ULONGLONG last=0;
    const bool resume=last && now>last+1000;
    last=now;
    if(!frequency){foreground(now);return;}
    if(resume && effect.serial==responding)effect={};
    if(updateReaction(now))return;
    busy|=working && !state(Source::Macro).serial;
    if(!busy && !working && adventure(activePack)){
        for(auto &cue:contexts){
            if(cue.expires<=now || cue.fromWeather || cue.group==2 || cue.group==3)continue;
            cue.expires=0;
            // 缺少交互包时不要中断原动作。先核对候选，再由正常播放路径解码。
            const std::string token="|"+std::string(cue.tag)+"|";
            std::string wanted;
            for(const auto &p:petPrograms)if(p.tags.find(token)!=p.tags.npos){
                wanted+=p.steps;wanted+=',';
            }
            if(wanted.empty() || availableActions(wanted).empty())continue;
            if(manualActive())finishedManual=activeKey;
            finishTemporary();
            if(playContext(cue,now))return;
            break;
        }
    }
    if(paused.pack || manualPending)resumeManual();
    if(manualActive() && deskAction==DeskAction::Sequence && !sequence.continuous && now>=actionEnd()){
        finishedManual=activeKey;
        if(!busy && !resume && continueAdventure(true))return;
        finishTemporary();
    }
    if(randomEnd && (now>=randomEnd || (deadline && now>=deadline) || busy || resume)){
        if(!busy && !resume && now<deadline){
            if(part+1<parts.size()){
                if(nextPart(nullptr))return;
            }else if(continueAdventure(false))return;
        }
        finishTemporary();
    }
    if(busy || resume || working || anyState() || deskAction!=DeskAction::Idle || !attention.dizzy.poses.empty()){
        nextRandom=0;
        return;
    }
    if(!anime)for(auto &cue:contexts)if(cue.expires){
        const bool fresh=now<cue.expires;
        cue.expires=0;
        if(fresh && playContext(cue,now))return;
    }
    if(!nextRandom)nextRandom=now+idleDelay();
    if(now<nextRandom)return;
    nextRandom=0;
    if(!anime){
        SYSTEMTIME local{};
        GetLocalTime(&local);
        const auto tag=idleTag(local);
        if(playAmbient(tag,now) || (frequency==10 && tag!="General" && chooseProgram("General"))){
            attention=Attention{};
            return;
        }
    }else{
        auto pool=availableActions();
        shuffleActions(pool,lastRandom);
        for(const auto &entry:pool)if(playAction(entry)){
            if(deskAction==DeskAction::Sequence && sequence.repeat>1){
                const auto target=targetMs(false),ms=unsigned(actionEnd()-actionStart);
                if(ms<target)extendLoop(sequence,target-ms);
            }
            attention=Attention{};
            lastRandom=activeKey;
            randomEnd=actionEnd();
            return;
        }
    }
    nextRandom=now+std::max(5000u,idleDelay());
}
extern "C" void desk_stop_animation(const char *id){
    const std::string_view name(id);
    if(peripheral){
        if(name=="pet-mini"){
            mini.reaction={};
            mini.slowMoves=0;
            miniAtlas.clear();
        }
        return;
    }
    if(name.empty())return;
    // 新包卸载连同旧目录中属于它的动作一起停止。旧版卸载通知只针对实际来源。
    int pack=0;
    if(anime)pack=name=="pet-anime1"?1:name=="pet-anime2"?2:0;
    else for(int i=0;i<int(std::size(chibiFolders));++i)
        if(name==packId(chibiFolders[i]))pack=i+1;
    const bool oldTouch=name=="pet-chibi1";
    if(pack==1 || name=="pet-chibihunttouch" || (oldTouch && (activeSource==name ||
        Extensions{}.file(chibiFolders[0],"actions.tsv").empty()))){
        loadWatch.pause();
        loadWatch.probe=GetTickCount64()+2000; // 卸载通知早于实际移除图集。
        clearContexts();
        if(effect.ending || !effect.program || activePack==pack)effect={};
        for(auto &r:states)if(r.serial){r.failed=true;r.resume=true;}
    }
    if((pack && pack==paused.pack) || name==paused.source)paused={};
    const auto &dizzy=attention.dizzy;
    if((pack && pack==activePack) || name==activeSource ||
        (!dizzy.poses.empty() && (pack==1 || (oldTouch && dizzy.legacy)))){
        if(effect.serial==responding)effect={};
        finishTemporary();
    }
}
extern "C" void desk_close(){
    loadWatch.close();
    resetAction();
    miniAtlas.clear();
    sit=Sit{};
    walk=Walk{};
    idleFrames=Frames{};
    idleBlinkFrames=Frames{};
    guildIdle=Frames{};
    selectedIdle=-1;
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
namespace {
bool selectIdle(){
    const int target=peripheral || anime || collection==Collection::Chibi ? 0 :
        collection==Collection::All ? int(idleTurn%2) : 1;
    if(target==selectedIdle)return !idleFrames.empty() || !guildIdle.empty();
    const int size=peripheral?miniCell:cell;
    const auto folder=(peripheral?petRoot/L"Mini":petRoot)/L"Idle";
    auto load=[&](int n){
        if(n){
            if(guildIdle.empty() && !loadFrames(folder/L"RMT_GuildIdle.webp",8,5,guildIdle))return false;
            idleFrames=Frames{};
            idleBlinkFrames=Frames{};
        }else{
            if(idleFrames.empty() && !loadFrames(folder/L"RMT_idle_Pink.webp",6,3,idleFrames,size))return false;
            if(idleBlinkFrames.empty())loadFrames(folder/L"RMT_Idle_V2_Blink_12-14.webp",3,1,idleBlinkFrames,size);
            guildIdle=Frames{};
        }
        playback.clip=nullptr;
        currentFrame.source=nullptr;
        return true;
    };
    if(!load(target) && !(target && load(0)))return false;
    selectedIdle=target;
    return true;
}
}
extern "C" void desk_hunt(int all){
    collection=all?Collection::All:Collection::Hunt;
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
    petRoot=std::filesystem::path(dir).parent_path().parent_path()/L"Pet";
    const int frameSize=peripheral?miniCell:cell;
    if(selectIdle())
        playback.bitmap=std::make_unique<Bitmap>(frameSize,frameSize,PixelFormat32bppPARGB);
    if(!playback.bitmap || playback.bitmap->GetLastStatus()!=Ok){
        idleFrames=Frames{};
        if(peripheral)return 1;
        desk_close();
        return 0;
    }
    idleStart=GetTickCount64();
    // 等主端下发首次配置。频率为 0 或隐藏的窗口不必初始化性能计数器。
    if(!peripheral)loadWatch.probe=idleStart+2000;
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
        const auto wanted=m==3?Collection::Hunt:m==4?Collection::All:Collection::Chibi;
        if(anime!=wantAnime || collection!=wanted){
            loadWatch.pause();
            resetAction();
            clearFrame();
            idleTurn=0;
            const auto previous=collection;
            const bool wasAnime=anime;
            anime=wantAnime;
            collection=wanted;
            loadWatch.probe=GetTickCount64()+2000;
            if(!selectIdle()){
                collection=previous;
                anime=wasAnime;
                return 0;
            }
        }
        return 1;
    }
    for(auto &c:extra)c|=0xff000000;
    if(source<Both || source>Macro)source=Both;
    setVirtualSlot(joySlot);
    bool resetMini=mode!=m || ps5!=(layout==1) || showMini!=(visible!=0) || keySource!=source;
    if(resetMini)mini=MiniPet{};
    if(!visible || mode!=m)miniAtlas.clear();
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
    if(resetMini)restoreMiniHolds();
    applyColors(rgb,fields>=10?extra:nullptr);
    return 1;
}
extern "C" void desk_set_working(int active){
    working=active!=0;
}
// 同一键可能同时由实体与宏按住，实际松开后才停止相应长动作。
static void miniKey(int id,DWORD now){
    bool down=(keySource!=Macro && keys.physical[id].held) || (keySource!=Physical && keys.macro[id].held);
    if(id>VK_XBUTTON2)mini.input(id,down,now);
    else mini.mouseButton(id,down,now);
}
// 0x82B3：键鼠传 VK，手柄传按钮掩码、方向或轴值，265/266 分别为移动和滚轮脉冲。
extern "C" void desk_macro_input(WPARAM code,LPARAM value){
    int id=LOWORD(code);
    if(mode==4){
        if(id<256 || id>264 || HIWORD(code)>4)return;
        setVirtualSlot(int(HIWORD(code))-1);
        auto &p=keys.joy;
        auto before=p;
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
        mini.padEvent(id,before,p);
        return;
    }
    if(id==265 || id==266){
        auto now=GetTickCount();
        if(id==265 && (value==4 || value==8)){
            mini.slowMove(value==4,now);
            return;
        }
        if(value&2){
            keys.driverMouse[id-265]=now;
            auto &previous=id==266?mini.wheeled:mini.moved;
            if(keySource==Physical && now-previous<35){
                auto cue=mini.reaction.pulse;
                if(id==266?cue==MouseWheel:cue==MouseChase || cue==MouseDrag)mini.reaction.pulse=NoAction;
                if(id==265 && mini.dragging)mini.dragging=false;
                previous=0;
            }
        }
        if(keySource!=Physical)mini.mouseInput(id==266,now,true);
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
        if(down && keys.physical[id].pressed && now-keys.physical[id].pressed<35){
            if(keySource==Physical && miniVisible()){
                // 原始输入先到时，撤下尚未播放的同键反馈，不能把驱动回送识别为第二次按键。
                if(mini.reaction.pulsed==keys.physical[id].pressed && (mini.recent==id || id<=VK_RBUTTON))
                    mini.reaction.pulse=NoAction;
                if(mini.recent==id){mini.recent=0;mini.streak=0;}
                if(id==VK_LBUTTON)mini.clicked=0;
            }
            keys.physical[id]={};
        }
    }
    keys.macro[id].update(down,now);
    if(keySource!=Physical || (value&2))miniKey(id,now);
}
void physicalKey(int vk,bool down,DWORD now){
    if(vk<=0 || vk>=256)return;
    if(keys.driverAt[vk] && now-keys.driverAt[vk]<35 && (down || !keys.physical[vk].held))return;
    keys.physical[vk].update(down,now);
    if(keySource!=Macro)miniKey(vk,now);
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
            if(keySource!=Macro)mini.input(vk==VK_RETURN?VK_SEPARATOR:vk,!(k.Flags&RI_KEY_BREAK),now);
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
        if(keySource!=Macro && miniVisible()){
            if((input.data.mouse.lLastX || input.data.mouse.lLastY) &&
               (!keys.driverMouse[0] || now-keys.driverMouse[0]>=35))mini.mouseInput(false,now);
            if((f&(RI_MOUSE_WHEEL|RI_MOUSE_HWHEEL)) &&
               (!keys.driverMouse[1] || now-keys.driverMouse[1]>=35))mini.mouseInput(true,now);
        }
    }
}
// 主桌宠单独接收窗口内坐标，外设不参与视线跟随和气泡。
extern "C" void desk_attention(HWND hwnd,int busy,float dt){
    const auto tick=GetTickCount64();
    if(frequency && !anime && !hidden && !peripheral)loadWatch.poll(tick);
    autoplay(tick,busy);
    if(!frequency)return;
    const auto now=GetTickCount64();
    if(directionalAction()){
        attention.lastFrame=now; // 与 desk_draw 使用同一时刻，避免在循环边界错开一帧。
        actionFacing.update(hwnd,now);
    }else if(deskAction==DeskAction::Idle){
        POINT p{};
        bool valid=GetCursorPos(&p) && ScreenToClient(hwnd,&p);
        attention.update(now,dt,p,busy || anyState() || !valid);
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
    if(miniVisible())mini.draw(g,now,dt);
}
