// SPDX-License-Identifier: MIT -- public bridge batch pixels and EGL state contract.
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GL/glcorearb.h>
#include <algorithm>
#include <array>
#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#include "../../src/platform/ui_gpu.hpp"

namespace mine { uintptr_t font_symbol(const std::string &); }
namespace {
void check(bool value,const char *message) { if(!value)throw std::runtime_error(message); }
template<class T>T gl(const char *name) {
    auto fn=reinterpret_cast<T>(eglGetProcAddress(name));check(fn,"missing GL function");return fn;
}
template<class T>T command(const char *name) {
    auto fn=reinterpret_cast<T>(mine::ui_gpu_bridge_symbol(name));check(fn,"missing bridge function");return fn;
}
void verifyBoundary();
template<class T>struct Checked {
    T fn;template<class... A>auto operator()(A... args) const {auto result=fn(args...);verifyBoundary();return result;}
};
using Batch=int(*)(uint64_t);
struct Commands {
    Checked<decltype(&mine_ui_gpu_image_upload)> image_upload{command<decltype(&mine_ui_gpu_image_upload)>("_mine_host_ui_gpu_image_upload")};
    Checked<decltype(&mine_ui_gpu_image_release)> image_release{command<decltype(&mine_ui_gpu_image_release)>("_mine_host_ui_gpu_image_release")};
    Checked<decltype(&mine_ui_gpu_image)> image{command<decltype(&mine_ui_gpu_image)>("_mine_host_ui_gpu_image")};
    Checked<decltype(&mine_ui_gpu_image_clamped)> image_clamped{command<decltype(&mine_ui_gpu_image_clamped)>("_mine_host_ui_gpu_image_clamped")};
    Checked<decltype(&mine_ui_gpu_image_sliced)> image_sliced{command<decltype(&mine_ui_gpu_image_sliced)>("_mine_host_ui_gpu_image_sliced")};
    Checked<decltype(&mine_ui_gpu_gradient)> gradient{command<decltype(&mine_ui_gpu_gradient)>("_mine_host_ui_gpu_gradient")};
    Checked<decltype(&mine_ui_gpu_glyph_mask)> glyph_mask{command<decltype(&mine_ui_gpu_glyph_mask)>("_mine_host_ui_gpu_glyph_mask")};
    Checked<decltype(&mine_ui_gpu_glyphs)> glyphs{command<decltype(&mine_ui_gpu_glyphs)>("_mine_host_ui_gpu_glyphs")};
    Checked<decltype(&mine_ui_gpu_group_begin)> group_begin{command<decltype(&mine_ui_gpu_group_begin)>("_mine_host_ui_gpu_group_begin")};
    Checked<decltype(&mine_ui_gpu_group_end)> group_end{command<decltype(&mine_ui_gpu_group_end)>("_mine_host_ui_gpu_group_end")};
    Checked<decltype(&mine_ui_gpu_resize)> resize{command<decltype(&mine_ui_gpu_resize)>("_mine_host_ui_gpu_resize")};
    Checked<Batch> batch_begin{command<Batch>("_mine_host_ui_gpu_batch_begin")};
    Checked<Batch> batch_end{command<Batch>("_mine_host_ui_gpu_batch_end")};
    Checked<Batch> batch_cancel{command<Batch>("_mine_host_ui_gpu_batch_cancel")};

    Checked<decltype(&mine_ui_gpu_create)> create{command<decltype(&mine_ui_gpu_create)>("_mine_host_ui_gpu_create")};
    Checked<decltype(&mine_ui_gpu_destroy)> destroy{command<decltype(&mine_ui_gpu_destroy)>("_mine_host_ui_gpu_destroy")};
    Checked<decltype(&mine_ui_gpu_begin)> begin{command<decltype(&mine_ui_gpu_begin)>("_mine_host_ui_gpu_begin")};
    Checked<decltype(&mine_ui_gpu_rect)> rect{command<decltype(&mine_ui_gpu_rect)>("_mine_host_ui_gpu_rect")};
    Checked<decltype(&mine_ui_gpu_path)> path{command<decltype(&mine_ui_gpu_path)>("_mine_host_ui_gpu_path")};
    Checked<decltype(&mine_ui_gpu_clip_path)> clip{command<decltype(&mine_ui_gpu_clip_path)>("_mine_host_ui_gpu_clip_path")};
    Checked<decltype(&mine_ui_gpu_clip_release)> unclip{command<decltype(&mine_ui_gpu_clip_release)>("_mine_host_ui_gpu_clip_release")};
    Checked<decltype(&mine_ui_gpu_font_draw)> font{command<decltype(&mine_ui_gpu_font_draw)>("_mine_host_ui_gpu_font_draw")};
    Checked<decltype(&mine_ui_gpu_get_stats)> stats{command<decltype(&mine_ui_gpu_get_stats)>("_mine_host_ui_gpu_get_stats")};
    Checked<decltype(&mine_ui_gpu_readback)> read{command<decltype(&mine_ui_gpu_readback)>("_mine_host_ui_gpu_readback")};
};
struct External {
    EGLDisplay display=EGL_NO_DISPLAY;
    EGLSurface surface=EGL_NO_SURFACE;
    EGLContext context=EGL_NO_CONTEXT;
    EGLenum api=EGL_OPENGL_ES_API;
    std::array<unsigned char,8*8*4> baseline{};
    bool open(bool es) {
        display=eglGetPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA,nullptr,nullptr);
        api=es?EGL_OPENGL_ES_API:EGL_OPENGL_API;
        if(display==EGL_NO_DISPLAY || !eglInitialize(display,nullptr,nullptr) || !eglBindAPI(api))return false;
        const EGLint attrs[]={EGL_SURFACE_TYPE,EGL_PBUFFER_BIT,EGL_RENDERABLE_TYPE,
            es?EGL_OPENGL_ES2_BIT:EGL_OPENGL_BIT,EGL_RED_SIZE,8,EGL_GREEN_SIZE,8,EGL_BLUE_SIZE,8,EGL_ALPHA_SIZE,8,EGL_NONE};
        EGLConfig config{};EGLint n=0;
        if(!eglChooseConfig(display,attrs,&config,1,&n)||!n)return false;
        const EGLint dims[]={EGL_WIDTH,8,EGL_HEIGHT,8,EGL_NONE};
        surface=eglCreatePbufferSurface(display,config,dims);
        const EGLint desktop[]={EGL_CONTEXT_MAJOR_VERSION,3,EGL_CONTEXT_MINOR_VERSION,3,
            EGL_CONTEXT_OPENGL_PROFILE_MASK,EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,EGL_NONE};
        const EGLint mobile[]={EGL_CONTEXT_CLIENT_VERSION,2,EGL_NONE};
        context=eglCreateContext(display,config,EGL_NO_CONTEXT,es?mobile:desktop);
        if(surface==EGL_NO_SURFACE || context==EGL_NO_CONTEXT || !eglMakeCurrent(display,surface,surface,context))return false;
        gl<PFNGLVIEWPORTPROC>("glViewport")(1,2,5,4);
        gl<PFNGLCLEARCOLORPROC>("glClearColor")(.25f,.5f,.75f,1.f);
        gl<PFNGLCLEARPROC>("glClear")(GL_COLOR_BUFFER_BIT);
        gl<PFNGLREADPIXELSPROC>("glReadPixels")(0,0,8,8,GL_RGBA,GL_UNSIGNED_BYTE,baseline.data());
        check(gl<PFNGLGETERRORPROC>("glGetError")()==GL_NO_ERROR,"external snapshot error");
        return true;
    }
    void bind(bool bound) {
        check(eglBindAPI(bound?api:EGL_OPENGL_ES_API),"external bind API failed");
        check(eglMakeCurrent(display,bound?surface:EGL_NO_SURFACE,bound?surface:EGL_NO_SURFACE,
            bound?context:EGL_NO_CONTEXT),"external bind failed");
    }
    void preserved(bool bound) {
        check(eglGetCurrentContext()==(bound?context:EGL_NO_CONTEXT),"external context changed");
        check(eglQueryAPI()==(bound?api:EGL_OPENGL_ES_API),"external API changed");
        if(!bound)return;
        check(eglGetCurrentDisplay()==display && eglGetCurrentSurface(EGL_DRAW)==surface &&
            eglGetCurrentSurface(EGL_READ)==surface,"external surfaces changed");
        GLint viewport[4]{};gl<PFNGLGETINTEGERVPROC>("glGetIntegerv")(GL_VIEWPORT,viewport);
        check(viewport[0]==1&&viewport[1]==2&&viewport[2]==5&&viewport[3]==4,"external viewport changed");
        GLfloat color[4]{};gl<PFNGLGETFLOATVPROC>("glGetFloatv")(GL_COLOR_CLEAR_VALUE,color);
        check(color[0]==.25f&&color[1]==.5f&&color[2]==.75f&&color[3]==1.f,"external clear color changed");
        std::array<unsigned char,8*8*4> pixel{};gl<PFNGLREADPIXELSPROC>("glReadPixels")(0,0,8,8,GL_RGBA,GL_UNSIGNED_BYTE,pixel.data());
        check(pixel==baseline,"external framebuffer changed");
    }
    ~External() {
        if(display==EGL_NO_DISPLAY)return;
        eglMakeCurrent(display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
        if(context!=EGL_NO_CONTEXT)eglDestroyContext(display,context);
        if(surface!=EGL_NO_SURFACE)eglDestroySurface(display,surface);
        // UI's static Backend also uses this display, so do not terminate it.
    }
};
External *expectedExternal=nullptr;
bool expectedBound=true,verifyBoundaries=true;
uint64_t verifiedBoundaries=0;
std::vector<uint64_t> boundaryRenderers;
void verifyBoundary() {
    if(verifyBoundaries && expectedExternal) {
        expectedExternal->preserved(expectedBound);
        // A stale trusted scope must never make a native renderer API accept
        // the guest's restored GL/GLES (or unbound) context after a bridge call.
        mine_ui_gpu_stats stats{};
        for(uint64_t h:boundaryRenderers)
            check(mine_ui_gpu_get_stats(h,&stats)==-1,"trusted scope escaped a bridge boundary");
        ++verifiedBoundaries;
    }
}
struct Font {
    uint64_t handle=0;
    std::vector<mine_glyph> glyphs;
    mine_font_info info{};
    Font() {
        auto open=reinterpret_cast<decltype(&mine_font_open)>(mine::font_symbol("_mine_host_font_open"));
        auto shape=reinterpret_cast<decltype(&mine_font_shape)>(mine::font_symbol("_mine_host_font_shape"));
        check(open&&shape,"font API missing");
        handle=open("sans-serif",11,0,1,&info);check(handle,"no installed generic sans-serif font");
        std::u16string text=u"GPU settings";
        int n=shape(handle,reinterpret_cast<const uint16_t*>(text.data()),text.size(),nullptr,0,nullptr);
        check(n>0,"font shape count failed");glyphs.resize(n);
        check(shape(handle,reinterpret_cast<const uint16_t*>(text.data()),text.size(),glyphs.data(),glyphs.size(),nullptr)==n,"font shape failed");
        for(auto &g:glyphs)check(g.glyph&&g.font_slot==0,"unexpected shaped glyph owner");
    }
    ~Font() {
        auto close=reinterpret_cast<decltype(&mine_font_close)>(mine::font_symbol("_mine_host_font_close"));
        if(handle)close(handle);
    }
};
struct Observation {
    uint64_t draws=0,paths=0,glyphs=0;
    std::vector<uint32_t> pixels;
};
struct Scene {
    Commands &cmd;Font &font;
    uint64_t h=0;
    int scale=1,w=560,height=561;
    explicit Scene(Commands &c,Font &f,int s):cmd(c),font(f),scale(s),w(560*s),height(561*s) {
        h=cmd.create(w,height,4);check(h,"UI renderer create failed");
        boundaryRenderers.push_back(h);verifyBoundary();
    }
    ~Scene() { if(h)cmd.destroy(h); }
    void draw(int kind) {
        check(!cmd.begin(h,0xfff2f2f2),"frame begin failed");
        mine_ui_gpu_state state{double(scale),0,0,double(scale),0,0,0,0,w,height,0xff5678a0,MINE_UI_SOURCE_OVER,0};
        if(kind==0) {
            for(int i=0;i<1000;++i) {
                struct mine_ui_gpu_rect rect{double((i*17)%540),double((i*29)%540),20,18};
                state.color=0xb0000000u|uint32_t((i*37199)&0xffffff);
                check(!cmd.rect(h,&state,&rect),"rect command failed");
            }
            return;
        }
        for(int section=0;section<32;++section) {
            const int x=10+(section%4)*135,y=10+(section/4)*67,cw=130,ch=62;
            state.left=x*scale;state.top=y*scale;state.right=(x+cw)*scale;state.bottom=(y+ch)*scale;
            state.mask=0;
            if(kind==2) {
                mine_ui_gpu_point clip[]={{double(x),double(y)},{double(x+cw),double(y)},
                    {double(x+cw),double(y+ch)},{double(x),double(y+ch)}};
                const uint32_t end=4;
                state.mask=cmd.clip(h,&state,clip,4,&end,1,MINE_UI_NONZERO);check(state.mask,"path clip failed");
            }
            for(int i=0;i<31;++i) {
                struct mine_ui_gpu_rect rect{double(x-3+(i*17)%120),double(y-3+(i*7)%54),20,16};
                state.color=0xa0000000u|uint32_t(((i+section)*37199)&0xffffff);
                check(!cmd.rect(h,&state,&rect),"mixed rect failed");
            }
            mine_ui_gpu_point triangle[]={{double(x+100),double(y+6)},
                {double(x+126),double(y+6)},{double(x+113),double(y+28)}};
            const uint32_t end=3;state.color=0xff405060;
            check(!cmd.path(h,&state,triangle,3,&end,1,MINE_UI_NONZERO),"mixed path failed");
            mine_text_target target{nullptr,uint32_t(w),uint32_t(height),state.left,state.top,state.right,state.bottom,
                double((x+4)*scale),double((y+48)*scale),double(scale),0,0,double(scale),0xff102030,nullptr};
            check(!cmd.font(h,font.handle,font.glyphs.data(),font.glyphs.size(),&target,state.mask),"mixed glyphs failed");
            if(state.mask)check(!cmd.unclip(h,state.mask),"clip release failed");
        }
    }
    Observation run(int kind,bool batched) {
        Observation out;out.pixels.resize(size_t(w)*height);
        mine_ui_gpu_stats before{},after{};check(!cmd.stats(h,&before),"pre stats failed");
        if(batched)check(!cmd.batch_begin(h),"batch begin failed");
        draw(kind);
        if(batched)check(!cmd.batch_end(h),"batch end failed");
        check(!cmd.read(h,out.pixels.data(),out.pixels.size()),"explicit readback failed");
        check(!cmd.stats(h,&after),"post stats failed");
        out.draws=after.draw_calls-before.draw_calls;out.paths=after.paths-before.paths;
        out.glyphs=after.glyphs-before.glyphs;
        return out;
    }
};
} // namespace

static std::vector<uint32_t> payloadScene(Scene &scene,bool batched) {
    auto &c=scene.cmd;uint64_t h=scene.h;int scale=scene.scale;
    check(!c.begin(h,0xffffffff),"payload clear failed");
    const uint32_t oldPixels[]={0xffff0000,0xff0000ff,0xff0000ff,0xffff0000};
    uint64_t image=c.image_upload(h,0,1,2,2,8,oldPixels);check(image,"image upload failed");
    const uint8_t coverage[]={255,32,128,255,32,128,255,32,128,255,32,128,255,128,32,255};
    mine_ui_gpu_glyph_key key{42,1,4,4,65536,0,0,65536,0,0};
    uint64_t glyph=c.glyph_mask(h,&key,4,4,4,coverage);check(glyph,"glyph upload failed");
    if(batched)check(!c.batch_begin(h),"payload batch begin failed");
    mine_ui_gpu_state state{double(scale),0,0,double(scale),0,0,0,0,scene.w,scene.height,0xff103050,MINE_UI_COPY,0};
    struct mine_ui_gpu_rect rectangle{4,4,20,20};
    check(!c.rect(h,&state,&rectangle),"owned rect failed");state.color=0;rectangle.x=400;
    state.color=0xff506070;
    mine_ui_gpu_point points[]={{30,5},{53,8},{48,27},{27,24}};uint32_t end=4;
    check(!c.path(h,&state,points,4,&end,1,MINE_UI_NONZERO),"owned path failed");
    for(auto &p:points)p={400,400};end=0;
    struct mine_ui_gpu_rect bounds{60,4,36,24};
    struct mine_ui_gpu_gradient parameters{78,16,1,0,36,0,0};
    mine_ui_gpu_gradient_stop stops[]={{0,1,0,0,1},{.3,0,1,0,.5},{1,0,0,1,1}};
    state.color=0xff000000;state.blend=MINE_UI_SOURCE_OVER;
    check(!c.gradient(h,&state,&bounds,&parameters,stops,3),"owned gradient failed");
    bounds.x=400;parameters.denominator=0;for(auto &s:stops)s.alpha=0;
    struct mine_ui_gpu_rect source{0,0,2,2},destination{100,4,24,24},cap{0,0,1,2};
    check(!c.image(h,&state,image,&source,&destination,1,0,1),"owned image failed");destination.x=130;
    check(!c.image_clamped(h,&state,image,&source,&destination,1,0,1,&cap),"owned clamped image failed");destination.x=160;
    check(!c.image_clamped(h,&state,image,&source,&destination,1,1,1,nullptr),"nullable clamp failed");
    mine_ui_gpu_slices slices{2,2,.5,.5,.5,.5,{0,0,2,2},1,1};destination={190,4,23,24};
    check(!c.image_sliced(h,&state,image,&destination,1,1,1,&slices),"owned sliced image failed");
    source.width=0;destination.x=400;cap.width=0;slices.source.width=0;
    mine_ui_gpu_glyph_quad quad{glyph,{220,4,16,16}};
    check(!c.glyphs(h,&state,&quad,1),"owned glyph quad failed");quad.destination.x=400;
    // Upload/release must replay earlier image users before changing resources.
    const uint32_t newPixels[]={0xff00ff00,0xff00ff00,0xff00ff00,0xff00ff00};
    check(c.image_upload(h,image,2,2,2,8,newPixels)==image,"ordered image update failed");
    source={0,0,2,2};destination={250,4,24,24};
    check(!c.image(h,&state,image,&source,&destination,1,0,0),"updated image draw failed");
    mine_ui_gpu_point clip[]={{5,36},{115,36},{115,97},{5,97}};end=4;
    uint64_t mask=c.clip(h,&state,clip,4,&end,1,MINE_UI_NONZERO);check(mask,"ordered clip create failed");
    state.mask=mask;state.color=0x80604020;rectangle={0,30,130,80};
    check(!c.rect(h,&state,&rectangle),"masked rect failed");
    {
        Font temporary;mine_text_target target{nullptr,uint32_t(scene.w),uint32_t(scene.height),0,0,scene.w,scene.height,
            8.0*scale,70.0*scale,double(scale),0,0,double(scale),0xff102030,nullptr};
        check(!c.font(h,temporary.handle,temporary.glyphs.data(),temporary.glyphs.size(),&target,mask),"synchronous font draw failed");
    } // No delayed access to the just-closed font or glyph array is permitted.
    verifyBoundary();
    check(!c.group_begin(h),"ordered group begin failed");
    state.color=0xff2080f0;rectangle={10,40,80,35};
    check(!c.rect(h,&state,&rectangle),"group rect failed");
    check(!c.group_end(h,.6f),"ordered group end failed");
    check(!c.unclip(h,mask),"ordered clip release failed");state.mask=0;
    destination={280,4,24,24};check(!c.image(h,&state,image,&source,&destination,1,0,0),"image before release failed");
    check(!c.image_release(h,image),"ordered image release failed");
    if(batched)check(!c.batch_end(h),"payload batch end failed");
    std::vector<uint32_t> pixels(size_t(scene.w)*scene.height);
    check(!c.read(h,pixels.data(),pixels.size()),"payload readback failed");return pixels;
}

static void checkDriverErrors() {
    External context;
    check(context.open(false),"driver error test context unavailable");
    uint64_t renderer=mine_ui_gpu_create(16,16,1);
    check(renderer && !mine_ui_gpu_begin(renderer,0),"driver error test renderer unavailable");
    const mine_ui_gpu_state state{1,0,0,1,0,0,0,0,16,16,0xffff0000,MINE_UI_COPY,0};
    const struct mine_ui_gpu_rect rectangle{0,0,16,16};
    const auto enable=gl<PFNGLENABLEPROC>("glEnable");
    constexpr GLenum invalidState=~GLenum{0};
    enable(invalidState);
    check(mine_ui_gpu_rect(renderer,&state,&rectangle)==-1,"immediate driver error escaped a draw");
    {
        mine::UIReplayScope scope(renderer,mine::UIReplayScope::ErrorChecks::AtReplayEnd);
        check(scope.active(),"driver error replay scope unavailable");
        enable(invalidState);
        check(!mine_ui_gpu_rect(renderer,&state,&rectangle),"driver error checked inside closed replay");
        check(scope.checkDrawErrors(),"driver error escaped replay boundary");
        check(!scope.checkDrawErrors(),"driver error reported twice");
    }
    {
        mine::UIReplayScope scope(renderer,mine::UIReplayScope::ErrorChecks::AtReplayEnd);
        enable(invalidState);
        check(!mine_ui_gpu_rect(renderer,&state,&rectangle),"abandoned replay did not defer the error");
    }
    check(!mine_ui_gpu_rect(renderer,&state,&rectangle),"abandoned replay leaked a driver error");
    check(!mine_ui_gpu_destroy(renderer),"driver error test renderer cleanup failed");
}

int main(int argc,char **argv) {
    try {
        External external;if(!external.open(false)){puts("SKIP: no surfaceless OpenGL 3.3 context");return 77;}
        checkDriverErrors();
        external.bind(true);
        expectedExternal=&external;expectedBound=true;
        Commands c;Font font;
        for(bool bound:{false,true})for(int scale:{1,2}) {
            external.bind(bound);expectedBound=bound;Scene scene(c,font,scale);
            std::vector<uint32_t> scissor;
            for(int kind=0;kind<3;++kind) {
                auto normal=scene.run(kind,false),recorded=scene.run(kind,true);
                check(normal.pixels==recorded.pixels,"draw-only queued matrix differs");
                check(normal.draws==recorded.draws&&normal.paths==recorded.paths&&normal.glyphs==recorded.glyphs,
                    "draw-only queued command counts differ");
                if(kind==1)scissor=normal.pixels;
                if(kind==2)check(scissor==normal.pixels,"scissor/mask output differs");
            }
            check(payloadScene(scene,false)==payloadScene(scene,true),"owned draw/resource payload pixels differ");
        }
        external.bind(true);expectedBound=true;
        Scene a(c,font,1),b(c,font,1);
        mine_ui_gpu_state state{1,0,0,1,0,0,0,0,a.w,a.height,0xffff0000,MINE_UI_COPY,0};
        struct mine_ui_gpu_rect full{0,0,560,561};
        check(!c.begin(a.h,0xffffffff)&&!c.begin(b.h,0xffffffff),"nested clear failed");
        check(!c.batch_begin(a.h)&&!c.rect(a.h,&state,&full),"outer window queue failed");
        check(c.batch_begin(a.h)==-1,"same window nested batch accepted");
        state.color=0xff0000ff;check(!c.batch_begin(b.h)&&!c.rect(b.h,&state,&full),"inner window queue failed");
        check(!c.batch_end(b.h)&&!c.batch_end(a.h),"independent nested windows failed");
        std::vector<uint32_t> pixels(size_t(a.w)*a.height);
        check(!c.read(a.h,pixels.data(),pixels.size())&&pixels[0]==0xffff0000,"outer window wrong");
        check(!c.read(b.h,pixels.data(),pixels.size())&&pixels[0]==0xff0000ff,"inner window wrong");
        check(!c.begin(a.h,0xffffffff)&&!c.batch_begin(a.h),"cancel begin failed");
        check(!c.rect(a.h,&state,&full)&&!c.batch_cancel(a.h),"explicit cancel failed");
        check(!c.read(a.h,pixels.data(),pixels.size()),"cancel read failed");
        for(auto p:pixels)check(p==0xffffffff,"cancel replayed pending draw");
        check(c.batch_end(a.h)==-1,"end without batch succeeded");
        try {check(!c.batch_begin(a.h)&&!c.rect(a.h,&state,&full),"exception queue failed");throw 73;}
        catch(int) {check(!c.batch_cancel(a.h),"exception cleanup failed");}
        check(!c.read(a.h,pixels.data(),pixels.size())&&pixels[0]==0xffffffff,"exception drew pending data");
        check(!c.batch_begin(a.h),"error begin failed");
        struct mine_ui_gpu_rect source{0,0,1,1};
        check(!c.image(a.h,&state,UINT64_MAX,&source,&full,1,0,0),"invalid resource should defer validation");
        check(c.batch_end(a.h)==-1,"replay error not reported");
        check(!c.batch_begin(a.h),"post-error batch unavailable");
        check(c.rect(a.h,nullptr,&full)==-1&&c.batch_end(a.h)==-1,"capture error not propagated");
        check(!c.batch_begin(a.h)&&!c.rect(a.h,&state,&full),"thread queue failed");
        int foreignBegin=0,foreignEnd=0,foreignDraw=0;
        std::thread worker([&]{
            foreignBegin=command<Batch>("_mine_host_ui_gpu_batch_begin")(a.h);
            foreignEnd=command<Batch>("_mine_host_ui_gpu_batch_end")(a.h);
            foreignDraw=command<decltype(&mine_ui_gpu_rect)>("_mine_host_ui_gpu_rect")(a.h,&state,&full);
        });worker.join();check(foreignBegin==-1&&foreignEnd==-1&&foreignDraw==-1,"foreign owner accepted");
        verifyBoundary();check(!c.batch_end(a.h),"owner batch damaged by foreign thread");
        // The real guest context may change after recording, before replay.
        check(!c.batch_begin(a.h)&&!c.rect(a.h,&state,&full),"context-switch queue failed");
        {
            External es;check(es.open(true),"real GLES context missing");expectedExternal=&es;expectedBound=true;
            check(!c.batch_end(a.h),"GLES-bound end failed");
            check(payloadScene(b,true)==payloadScene(b,false),"GLES boundary payload differs");
        }
        external.bind(true);expectedExternal=&external;expectedBound=true;
        check(!c.batch_begin(b.h),"destroy-error begin failed");
        check(!c.image(b.h,&state,UINT64_MAX,&source,&full,1,0,0),"destroy-error queue failed");
        uint64_t doomed=b.h;check(!c.destroy(b.h),"failed pending frame leaked renderer");b.h=0;
        check(c.destroy(doomed)==-1,"destroyed UI context accepted a second destroy");
        if(argc>1&&!std::strcmp(argv[1],"--diagnostics"))
            std::printf("{\"verified_guest_boundaries\":%llu}\n",(unsigned long long)verifiedBoundaries);
        puts("ui-gpu-batch:copied payload pixels ordered barriers cancel errors windows owner and external GL/GLES state");
        return 0;
    } catch(const std::exception &e) {std::fprintf(stderr,"draw-batch-native:%s\n",e.what());return 1;}
}
