// SPDX-License-Identifier: MIT -- UI drawing must not disturb a guest GL context.
#include "../../src/platform/ui_gpu.hpp"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GL/glcorearb.h>
#include <mine_gfx.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <stdexcept>
#include <thread>
#include <unistd.h>
#include <vector>

namespace {
void check(bool value,const char *message) { if(!value)throw std::runtime_error(message); }
template<class T>T command(const char *name) {
    auto value=reinterpret_cast<T>(mine::ui_gpu_bridge_symbol(name));
    check(value!=nullptr,"missing UI bridge command");return value;
}
template<class T>T gl(const char *name) {
    auto value=reinterpret_cast<T>(eglGetProcAddress(name));
    check(value!=nullptr,"missing GL command");return value;
}
struct ExternalGL {
    EGLDisplay display=EGL_NO_DISPLAY;
    EGLContext context=EGL_NO_CONTEXT;
    EGLSurface surface=EGL_NO_SURFACE;
    std::array<unsigned char,8*8*4> baseline{};
    void snapshot(){gl<PFNGLREADPIXELSPROC>("glReadPixels")(0,0,8,8,GL_RGBA,GL_UNSIGNED_BYTE,baseline.data());check(gl<PFNGLGETERRORPROC>("glGetError")()==GL_NO_ERROR,"external snapshot error");}
    bool open() {
        display=eglGetPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA,nullptr,nullptr);
        if(display==EGL_NO_DISPLAY || !eglInitialize(display,nullptr,nullptr) ||
           !eglBindAPI(EGL_OPENGL_API))return false;
        const EGLint attributes[]={EGL_SURFACE_TYPE,EGL_PBUFFER_BIT,EGL_RENDERABLE_TYPE,EGL_OPENGL_BIT,
            EGL_RED_SIZE,8,EGL_GREEN_SIZE,8,EGL_BLUE_SIZE,8,EGL_ALPHA_SIZE,8,EGL_NONE};
        EGLConfig config{};EGLint count=0;
        if(!eglChooseConfig(display,attributes,&config,1,&count) || !count)return false;
        const EGLint size[]={EGL_WIDTH,8,EGL_HEIGHT,8,EGL_NONE};
        surface=eglCreatePbufferSurface(display,config,size);
        const EGLint core[]={EGL_CONTEXT_MAJOR_VERSION,3,EGL_CONTEXT_MINOR_VERSION,3,
            EGL_CONTEXT_OPENGL_PROFILE_MASK,EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,EGL_NONE};
        context=eglCreateContext(display,config,EGL_NO_CONTEXT,core);
        return surface!=EGL_NO_SURFACE && context!=EGL_NO_CONTEXT &&
            eglMakeCurrent(display,surface,surface,context);
    }
    void preserved() {
        check(eglGetCurrentDisplay()==display && eglGetCurrentContext()==context &&
              eglGetCurrentSurface(EGL_DRAW)==surface && eglGetCurrentSurface(EGL_READ)==surface &&
              eglQueryAPI()==EGL_OPENGL_API,"UI bridge changed external EGL bindings");
        GLint viewport[4]{};gl<PFNGLGETINTEGERVPROC>("glGetIntegerv")(GL_VIEWPORT,viewport);
        check(viewport[0]==1 && viewport[1]==2 && viewport[2]==5 && viewport[3]==4,
              "UI bridge changed external viewport");
        GLfloat color[4]{};gl<PFNGLGETFLOATVPROC>("glGetFloatv")(GL_COLOR_CLEAR_VALUE,color);
        check(color[0]==.25f && color[1]==.5f && color[2]==.75f && color[3]==1,
              "UI bridge changed external clear color");
        std::array<unsigned char,8*8*4> pixel{};
        gl<PFNGLREADPIXELSPROC>("glReadPixels")(0,0,8,8,GL_RGBA,GL_UNSIGNED_BYTE,pixel.data());
        check(pixel==baseline,
              "UI bridge drew into external framebuffer");
    }
    ~ExternalGL() {
        if(display==EGL_NO_DISPLAY)return;
        eglMakeCurrent(display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
        if(context!=EGL_NO_CONTEXT)eglDestroyContext(display,context);
        if(surface!=EGL_NO_SURFACE)eglDestroySurface(display,surface);
        eglTerminate(display);
    }
};
}
// An explicit hardware mode exercises the shared-image bridge with changing
// producer contents. The ordinary test remains available without DMA-BUF.
int dmabufOracle(unsigned vendor) {
    char diagnostic[4096]{};
    mine_gfx_device *device = nullptr;
    mine_gfx_device *secondDevice = nullptr;
    uint64_t renderer = 0;
    std::vector<mine_gfx_target *> targets;
    auto create=command<decltype(&mine_ui_gpu_create)>("_mine_host_ui_gpu_create");
    auto destroy=command<decltype(&mine_ui_gpu_destroy)>("_mine_host_ui_gpu_destroy");
    auto begin=command<decltype(&mine_ui_gpu_begin)>("_mine_host_ui_gpu_begin");
    auto read=command<decltype(&mine_ui_gpu_readback)>("_mine_host_ui_gpu_readback");
    auto stats=command<decltype(&mine_ui_gpu_get_stats)>("_mine_host_ui_gpu_get_stats");
    auto fds=[] {
        size_t count=0;
        for(const auto &entry:std::filesystem::directory_iterator("/proc/self/fd")) {
            (void)entry;
            ++count;
        }
        return count;
    };
    auto status=[&](int result,const char *where) {
        if(result)throw std::runtime_error(std::string(where)+": "+diagnostic);
    };
    try {
        status(mine_gfx_device_create(vendor,MINE_GFX_EXTERNAL|MINE_GFX_VALIDATION,
                                     &device,diagnostic,sizeof(diagnostic)),"external GPU");
        status(mine_gfx_device_create(vendor,MINE_GFX_EXTERNAL|MINE_GFX_VALIDATION,
                                     &secondDevice,diagnostic,sizeof(diagnostic)),"second logical device");
        // Both logical devices export the same formats on the same DRM node.
        // One UI renderer must sample the right allocation from either device.
        auto producerFor=[&](unsigned index) { return (index & 2) ? secondDevice : device; };
        auto info=mine_gfx_device_info(device);
        check(info.vendor==vendor,"required hardware GPU");
        renderer=create(16,12,1);
        check(renderer,"UI shared-image renderer");
        // Keep more than the import cache's capacity alive at once, so a hit
        // can never be caused by the kernel recycling a destroyed inode.
        for(unsigned i=0;i<20;++i) {
            mine_gfx_target *target=nullptr;
            status(mine_gfx_target_create_format(producerFor(i),16,12,i&1?80:70,&target,
                                                 diagnostic,sizeof(diagnostic)),"external target");
            targets.push_back(target);
        }
        auto retire=[] {
            uint64_t live[6]{};
            for(unsigned i=0;i<1000;++i) {
                mine_gfx_live_objects(live);
                if(!live[5])return;
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            }
            check(false,"submitted producer commands did not retire");
        };
        unsigned pixelChecks=0;
        std::vector<double> timings;
        auto frame=[&](unsigned index,unsigned color,bool oracle) {
            const unsigned channels[3]={color&1?255u:0u,color&2?255u:0u,color&4?255u:0u};
            mine_gfx_pass_options pass{sizeof(pass),0,
                {float(channels[0])/255,float(channels[1])/255,float(channels[2])/255,1},1,0};
            mine_gfx_command *producer=nullptr;
            auto target=targets[index];
            status(mine_gfx_command_create(producerFor(index),target,&pass,&producer,diagnostic,sizeof(diagnostic)),"clear producer");
            status(mine_gfx_command_commit(producer,diagnostic,sizeof(diagnostic)),"submit producer");
            mine_gfx_interop_info identity{sizeof(identity),0,0,0};
            status(mine_gfx_target_interop_info(target,&identity,diagnostic,sizeof(diagnostic)),"GPU identity");
            mine_gfx_dmabuf image{};image.struct_size=sizeof(image);
            status(mine_gfx_command_export_dmabuf(producer,&image,diagnostic,sizeof(diagnostic)),"export producer");
            check(!begin(renderer,0),"begin shared-image frame");
            mine_ui_gpu_state state{1,0,0,1,0,0,0,0,16,12,0xffffffffu,MINE_UI_COPY,0};
            struct mine_ui_gpu_rect area{0,0,16,12};
            int completion=-1;
            auto start=std::chrono::steady_clock::now();
            status(mine::ui_gpu_draw_dmabuf(renderer,&state,&image,&identity,&area,&area,
                                           1,0,0,MINE_UI_IMAGE_DISPLAY_ENCODED,&completion,
                                           diagnostic,sizeof(diagnostic)),"shared-image draw");
            timings.push_back(std::chrono::duration<double,std::micro>(std::chrono::steady_clock::now()-start).count());
            check(completion>=0,"real consumer fence");
            status(mine_gfx_command_release_dmabuf(producer,completion,diagnostic,sizeof(diagnostic)),"release consumer");
            mine_gfx_command_destroy(producer);
            if(oracle) {
                std::array<uint32_t,16*12> pixels{};
                check(!read(renderer,pixels.data(),pixels.size()),"oracle readback");
                const uint32_t expected=0xff000000u|(channels[0]<<16)|(channels[1]<<8)|channels[2];
                for(auto pixel:pixels) {
                    check(pixel==expected,"cached import returned stale/wrong allocation contents");
                    ++pixelChecks;
                }
            }
        };
        for(unsigned i=0;i<24;++i)frame(i%2,1+(i%6),true);
        for(unsigned i=0;i<20;++i)frame(i,1+(i%6),true);
        retire();
        // Each live producer allocation also owns its latest acquire/read
        // fences. Compare the same warmed allocation set on both sides.
        size_t beforeFD=fds();
        // The original two allocations were evicted; their contents must still
        // be refreshed when reimported, without a stale texture registration.
        frame(0,6,true);frame(1,5,true);
        for(unsigned i=0;i<240;++i)frame(i%2,1+(i%6),false);
        for(unsigned i=0;i<20;++i)frame(i,1+(i%6),true);
        retire();
        size_t afterFD=fds();
        check(afterFD<=beforeFD+2,"shared-image cache leaked descriptors");
        mine_ui_gpu_stats uiStats{};
        check(!stats(renderer,&uiStats),"UI stats");
        check(uiStats.upload_bytes==0,"shared-image draw uploaded pixels");
        check(uiStats.readbacks==66,"only explicit oracle reads occurred");
        for(auto producer:{device,secondDevice}) {
            auto gpuStats=mine_gfx_device_stats(producer);
            check(gpuStats.fence_waits==0&&gpuStats.validation_errors==0,"producer CPU waits/validation errors");
        }
        check(!destroy(renderer),"destroy imported-image renderer");renderer=0;
        for(auto target:targets)mine_gfx_target_destroy(target);
        targets.clear();mine_gfx_device_destroy(device);device=nullptr;
        mine_gfx_device_destroy(secondDevice);secondDevice=nullptr;
        uint64_t live[6]{};
        for(unsigned i=0;i<200;++i) {
            mine_gfx_live_objects(live);
            if(std::all_of(live,live+6,[](auto n){return n==0;}))break;
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }
        check(std::all_of(live,live+6,[](auto n){return n==0;}),"GPU resource retirement");
        std::sort(timings.begin()+46,timings.begin()+286);
        std::printf("{\"gpu\":\"%s\",\"pixel_checks\":%u,\"frames\":%zu,\"import_draw_median_us\":%.3f,\"fd_before\":%zu,\"fd_after\":%zu,\"producer_waits\":0,\"uploads\":0,\"validation_errors\":0,\"live_objects\":0}\n",
                    info.name,pixelChecks,timings.size(),timings[46+120],beforeFD,afterFD);
        return 0;
    } catch(...) {
        if(renderer)destroy(renderer);
        for(auto target:targets)mine_gfx_target_destroy(target);
        mine_gfx_device_destroy(device);
        mine_gfx_device_destroy(secondDevice);
        throw;
    }
}
int main(int argc,char **argv) {
    try {
        if(argc==3&&!std::strcmp(argv[1],"--dmabuf"))
            return dmabufOracle(std::strtoul(argv[2],nullptr,0));
        ExternalGL external;
        if(!external.open()) { puts("SKIP: no surfaceless OpenGL 3.3 context");return 77; }
        std::printf("ui-gpu-bridge renderer: %s\n",reinterpret_cast<const char *>(gl<PFNGLGETSTRINGPROC>("glGetString")(GL_RENDERER)));
        gl<PFNGLVIEWPORTPROC>("glViewport")(1,2,5,4);
        gl<PFNGLCLEARCOLORPROC>("glClearColor")(.25f,.5f,.75f,1);
        gl<PFNGLCLEARPROC>("glClear")(GL_COLOR_BUFFER_BIT);
        external.snapshot();
        auto create=command<decltype(&mine_ui_gpu_create)>("_mine_host_ui_gpu_create");
        auto destroy=command<decltype(&mine_ui_gpu_destroy)>("_mine_host_ui_gpu_destroy");
        auto begin=command<decltype(&mine_ui_gpu_begin)>("_mine_host_ui_gpu_begin");
        auto rect=command<decltype(&mine_ui_gpu_rect)>("_mine_host_ui_gpu_rect");
        auto read=command<decltype(&mine_ui_gpu_readback)>("_mine_host_ui_gpu_readback");
        std::array<uint64_t,2> handles{create(8,8,4),create(8,8,4)};
        check(handles[0] && handles[1] && handles[0]!=handles[1],"UI contexts were not independent");
        external.preserved();
        for(unsigned i=0;i<2;i++) {
            check(!begin(handles[i],0xffffffff),"UI bridge begin failed");external.preserved();
            mine_ui_gpu_state state{1,0,0,1,0,0,0,0,8,8,i?0xff00ff00u:0xffff0000u,MINE_UI_COPY,0};
            struct mine_ui_gpu_rect area{0,0,8,8};
            check(!rect(handles[i],&state,&area),"UI bridge draw failed");external.preserved();
        }
        for(unsigned i=0;i<2;i++) {
            std::array<uint32_t,64> pixels{};
            check(!read(handles[i],pixels.data(),pixels.size()),"UI bridge read failed");external.preserved();
            for(uint32_t pixel:pixels)check(pixel==(i?0xff00ff00u:0xffff0000u),"UI contexts shared framebuffer contents");
        }
        auto beginRegion=command<decltype(&mine_ui_gpu_begin_region)>("_mine_host_ui_gpu_begin_region");
        auto groupBegin=command<decltype(&mine_ui_gpu_group_begin)>("_mine_host_ui_gpu_group_begin");
        auto groupEnd=command<decltype(&mine_ui_gpu_group_end)>("_mine_host_ui_gpu_group_end");
        mine_ui_gpu_state imageState{1,0,0,1,0,0,4,0,8,8,0xffffffffu,MINE_UI_COPY,0};
        const struct mine_ui_gpu_rect source{0,0,4,8};
        struct mine_ui_gpu_rect destination{4,0,4,8};
        check(!beginRegion(handles[0],0,0,0,4,8),"UI bridge regional begin failed");
        check(mine::ui_gpu_dmabuf_draw_is_clipped(handles[0],&imageState,&source,&destination,1),
              "external image outside frame damage was not clipped");
        imageState.left=3;
        destination.x=3;
        check(!mine::ui_gpu_dmabuf_draw_is_clipped(handles[0],&imageState,&source,&destination,1),
              "external image inside the active scissor was clipped");
        imageState.left=4;
        destination.x=4;
        check(!groupBegin(handles[0]),"UI bridge group begin failed");
        check(!mine::ui_gpu_dmabuf_draw_is_clipped(handles[0],&imageState,&source,&destination,1),
              "root frame damage clipped an external image in an offscreen group");
        check(!groupEnd(handles[0],1),"UI bridge group end failed");
        external.preserved();
        int foreign=0;std::thread worker([&]{foreign=begin(handles[0],0);});worker.join();
        check(foreign==-1,"UI context accepted a different owner thread");external.preserved();
        for(uint64_t handle:handles) {check(!destroy(handle),"UI bridge destroy failed");external.preserved();}
        check(eglMakeCurrent(external.display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT),"external release failed");
        check(eglBindAPI(EGL_OPENGL_ES_API),"client API switch failed");
        uint64_t empty=create(8,8,4);check(empty,"unbound UI create failed");
        check(eglGetCurrentContext()==EGL_NO_CONTEXT && eglQueryAPI()==EGL_OPENGL_ES_API,
              "UI create did not restore an unbound client API");
        check(!begin(empty,0) && !destroy(empty),"unbound UI lifetime failed");
        check(eglGetCurrentContext()==EGL_NO_CONTEXT && eglQueryAPI()==EGL_OPENGL_ES_API,
              "UI commands did not restore an unbound client API");
        puts("ui-gpu-bridge: isolated UI contexts, external GL state/framebuffer/API preserved, owner thread enforced");
        return 0;
    } catch(const std::exception &error) { std::fprintf(stderr,"ui-gpu-bridge: %s\n",error.what());return 1; }
}
