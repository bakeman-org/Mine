// SPDX-License-Identifier: MIT
// Hardware video and software ProRes use the locked LGPL FFmpeg build;
// system GPL FFmpeg and proprietary user-space driver binaries are not bundled.
#include "../../sdk/include/mine/decode_abi.h"
#include "../../sdk/include/mine/asset_export_abi.h"
#include "../../sdk/include/mine/prores_abi.h"
#include "../../sdk/include/mine/video_pixel_formats.h"
#include "prores_pixel_buffer.hpp"
#include <dlfcn.h>
extern "C" {
#include <ffnvcodec/dynlink_cuda.h>
#include <libavutil/hwcontext_cuda.h>
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_vaapi.h>
#include <libavutil/hwcontext_vulkan.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <va/va_drmcommon.h>
#include <va/va_vpp.h>
}
#include "decode_metal.hpp"
#include <algorithm>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <span>
#include <string>
#include <vector>
#include <mutex>
#include <type_traits>
#include <unordered_map>
#include <atomic>
#include <unistd.h>
#include "decode_surface.hpp"
#ifdef MINE_HAVE_CGL_VIDEO
#include "cgl_video.hpp"
#endif
#include "decode_metal.hpp"
#include <mine_gfx_video.h>
#pragma weak mine_gfx_video_readback_nv12_mapped
#include <drm_fourcc.h>
#include "decode_devices.hpp"
#include "drm_adapter.hpp"
#include "metal_surface_interop.hpp"
#include "decode_encode.hpp"
#include "encode_cuda.hpp"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#ifdef MINE_HAVE_VIDEO_GBM
#include <gbm.h>
#include <fcntl.h>
#endif
namespace mine { namespace {
struct DeviceHints {
    std::mutex mutex;
    std::string window,offscreen;
};
DeviceHints &device_hints(){static DeviceHints value;return value;}
// One shared Native owner spans Guest CV lifetime and every GPU consumer.
// AVFrame retains its hardware frames/device context after session teardown.
std::atomic<uint64_t> liveFrames{0};
#ifdef MINE_HAVE_VIDEO_GBM
#include "decode_prime.inc"
#endif
struct SharedVADevice {
    AVBufferRef *reference=nullptr;
#ifdef MINE_HAVE_VIDEO_GBM
    PrimeDecodePool prime;
#endif
    ~SharedVADevice(){
#ifdef MINE_HAVE_VIDEO_GBM
        prime.clear();
#endif
        av_buffer_unref(&reference);
    }
};
std::shared_ptr<SharedVADevice> sharedVADevice(const std::string &name) {
    static std::mutex mutex;
    static std::unordered_map<std::string,std::weak_ptr<SharedVADevice>> devices;
    std::lock_guard lock(mutex);
    auto device=devices[name].lock();if(device)return device;
    device=std::make_shared<SharedVADevice>();
    if(av_hwdevice_ctx_create(&device->reference,AV_HWDEVICE_TYPE_VAAPI,name.c_str(),nullptr,0)<0) {
        devices.erase(name);return {};
    }
#ifdef MINE_HAVE_VIDEO_GBM
    device->prime.node=name;
#endif
    devices[name]=device;return device;
}
struct Frame : std::enable_shared_from_this<Frame> {
    std::shared_ptr<SharedVADevice> vaDevice;
    AVFrame *gpu=nullptr,*cpu=nullptr;
    std::shared_ptr<ExternalVideoFrame> external;
    mine_decode_image externalImage{};
    std::mutex mutex;
    VADRMPRIMESurfaceDescriptor dma{};
    std::shared_ptr<mine_gfx_device> vulkanDevice;
    int acquireSyncFd=-1;
    bool exported=false,exportDenied=false,writableCPU=false,failed=false,vaReady=false;
    uint64_t token=0;
    AVPixelFormat cpuFormat=AV_PIX_FMT_NV12;
    uint32_t pixelFormat=MINE_VIDEO_NV12_VIDEO_RANGE;
    unsigned softwareDepth=0;
    int layoutWidth=0,layoutHeight=0,cpuStride[2]={0,0};
    uint32_t renderMajor=0,renderMinor=0;
    struct ReleaseMetalPlane {
        void operator()(mine_gfx_target *plane) const { mine_gfx_target_destroy(plane); }
    };
    std::array<std::unique_ptr<mine_gfx_target,ReleaseMetalPlane>,2> visibleMetalPlanes;
#ifdef MINE_HAVE_VIDEO_GBM
    std::unique_ptr<PrimeDecodeSurface> prime;
#endif
    Frame(){liveFrames++;for(auto &object:dma.objects)object.fd=-1;}
    ~Frame(){
#ifdef MINE_HAVE_VIDEO_GBM
        if(prime)vaDevice->prime.recycle(std::move(prime));
#endif
        if(acquireSyncFd>=0)close(acquireSyncFd);if(exported)for(unsigned n=0;n<dma.num_objects;n++)if(dma.objects[n].fd>=0)close(dma.objects[n].fd);av_frame_free(&cpu);av_frame_free(&gpu);liveFrames--;
    }
};
std::mutex framesMutex;
std::unordered_map<uintptr_t,std::shared_ptr<Frame>> frames;
std::atomic<uintptr_t> nextFrame{1};
std::atomic<uint64_t> receivedFrames{0},cpuMaps{0},cpuDownloads{0},exportedFrames{0},surfaceSynchronizations{0};
std::shared_ptr<Frame> frame_for(uintptr_t handle){std::lock_guard guard(framesMutex);auto i=frames.find(handle);return i==frames.end()?nullptr:i->second;}
void fill_image(Frame &f,uintptr_t handle,mine_decode_image *out){
    if(f.external){*out=f.externalImage;out->frame=handle;return;}
    const AVFrame *picture=f.softwareDepth?f.cpu:f.gpu;
    *out={};out->frame=handle;out->width=picture->width;out->height=picture->height;
    out->pixel_format=f.pixelFormat;out->pts=picture->pts;out->token=f.token;
    if(f.softwareDepth)return;
    for(unsigned n=0;n<2;n++){out->strides[n]=f.cpuStride[n];if(f.cpu)out->planes[n]=f.cpu->data[n];}
}
int readVulkanPicture(Frame &frame,AVFrame &destination);
int materialize(Frame &f){
    if(f.failed)return MINE_DECODE_FAILED;
    if(f.softwareDepth)return MINE_DECODE_UNAVAILABLE;
    if(f.external){try{return f.external->mapCPU?f.external->mapCPU(&f.externalImage,true):MINE_DECODE_UNAVAILABLE;}catch(const std::bad_alloc&){return MINE_DECODE_FAILED;}}
    if(f.cpu)return MINE_DECODE_OK;
    AVFrame *cpu=av_frame_alloc();if(!cpu)return MINE_DECODE_FAILED;
    // Stable CPU-view metadata is established without allocating or downloading
    // pixels. Allocate exactly that layout only when CPU bytes are requested.
    cpu->format=f.cpuFormat;cpu->width=f.layoutWidth;cpu->height=f.layoutHeight;
    cpu->linesize[0]=f.cpuStride[0];cpu->linesize[1]=f.cpuStride[1];
    int e;
    if(f.gpu->format==AV_PIX_FMT_VULKAN)e=readVulkanPicture(f,*cpu);
    else if((e=av_frame_get_buffer(cpu,64))>=0)e=av_hwframe_transfer_data(cpu,f.gpu,0);
    if(e<0 || cpu->format!=f.cpuFormat || cpu->linesize[0]!=f.cpuStride[0] ||
       cpu->linesize[1]!=f.cpuStride[1]){av_frame_free(&cpu);return MINE_DECODE_FAILED;}
    cpu->width=f.gpu->width;cpu->height=f.gpu->height;f.cpu=cpu;cpuDownloads++;return MINE_DECODE_OK;
}
int image_map(uintptr_t handle,mine_decode_image *out,uint32_t flags){
    if(!out || flags&~uint32_t(1))return MINE_DECODE_INVALID;auto f=frame_for(handle);if(!f)return MINE_DECODE_INVALID;
    std::lock_guard guard(f->mutex);cpuMaps++;int status=materialize(*f);if(status)return status;
    if(!(flags&1))f->writableCPU=true;fill_image(*f,handle,out);return MINE_DECODE_OK;
}
int image_info(uintptr_t handle,mine_decode_image *out){
    if(!out)return MINE_DECODE_INVALID;auto f=frame_for(handle);if(!f)return MINE_DECODE_INVALID;
    std::lock_guard guard(f->mutex);if(f->failed)return MINE_DECODE_FAILED;fill_image(*f,handle,out);return MINE_DECODE_OK;
}
int image_hardware(uintptr_t handle){auto f=frame_for(handle);if(!f)return 0;std::lock_guard guard(f->mutex);return !f->softwareDepth&&!f->failed&&!f->writableCPU;}
int copy_packed(uintptr_t handle,uint32_t pixelFormat,void *data,uint32_t stride,uint64_t capacity) {
    auto frame=frame_for(handle);
    if(!frame || !frame->softwareDepth)return MINE_DECODE_INVALID;
    const auto status=copyProResPacked(*frame->cpu,frame->softwareDepth,pixelFormat,data,stride,capacity);
    if(status==ProResPackStatus::ok)return MINE_DECODE_OK;
    return status==ProResPackStatus::invalid?MINE_DECODE_INVALID:MINE_DECODE_UNAVAILABLE;
}
void transfer_stats(uint64_t *received,uint64_t *downloads,uint64_t *exports,uint64_t *synchronizations,uint64_t *live){
    if(received)*received=receivedFrames.load();if(downloads)*downloads=cpuDownloads.load();if(exports)*exports=exportedFrames.load();if(synchronizations)*synchronizations=surfaceSynchronizations.load();if(live)*live=liveFrames.load();
}
#include "decode_vulkan.inc"
bool describeVulkanPicture(std::shared_ptr<Frame> &frame,mine_gfx_video_frame &view,bool allowP010=false) {
    const AVFrame *image=frame->gpu;
    if(frame->failed||frame->writableCPU||!image||image->format!=AV_PIX_FMT_VULKAN||
       image->crop_left||image->crop_top||image->crop_right||image->crop_bottom)return false;
    auto *frames=reinterpret_cast<AVHWFramesContext *>(image->hw_frames_ctx->data);
    auto *format=static_cast<AVVulkanFramesContext *>(frames->hwctx);
    auto *owner=static_cast<AVVulkanDeviceContext *>(frames->device_ctx->hwctx);
    auto *vk=reinterpret_cast<AVVkFrame *>(image->data[0]);
    uint32_t w=image->width,h=image->height;
    const bool p010=allowP010&&frame->cpuFormat==AV_PIX_FMT_P010LE;
    const auto imageFormat=p010?VK_FORMAT_G10X6_B10X6R10X6_2PLANE_420_UNORM_3PACK16
                               :VK_FORMAT_G8_B8R8_2PLANE_420_UNORM;
    if(!vk||vk->img[1]||format->format[0]!=imageFormat)return false;
    if(format->layered_output) {
        if(vk->tiling!=VK_IMAGE_TILING_OPTIMAL)return false;
    } else if(vk->tiling!=VK_IMAGE_TILING_LINEAR)return false;
    using FrameRef=std::shared_ptr<Frame>;
    view.device=owner->act_dev;view.image=vk->img[0];view.memory=vk->mem[0];
    view.tiling=vk->tiling;view.memory_size=vk->size[0];view.layer=vk->base_array_layer;
    view.width=w;view.height=h;view.identity=vk;view.opaque=&frame;
    view.retain=[](void *ref)->void *{return new(std::nothrow) FrameRef(*static_cast<FrameRef *>(ref));};
    view.release=[](void *ref){delete static_cast<FrameRef *>(ref);};
    view.lock=[](void *ref,VkImageLayout *layout,VkSemaphore *sem,uint64_t *value){
        AVFrame *image=(*static_cast<FrameRef *>(ref))->gpu;
        auto *frames=reinterpret_cast<AVHWFramesContext *>(image->hw_frames_ctx->data);
        auto *vk=reinterpret_cast<AVVkFrame *>(image->data[0]);
        static_cast<AVVulkanFramesContext *>(frames->hwctx)->lock_frame(frames,vk);
        *layout=vk->layout[0];*sem=vk->sem[0];*value=vk->sem_value[0];
    };
    view.unlock=[](void *ref,uint64_t value){
        AVFrame *image=(*static_cast<FrameRef *>(ref))->gpu;
        auto *frames=reinterpret_cast<AVHWFramesContext *>(image->hw_frames_ctx->data);
        auto *vk=reinterpret_cast<AVVkFrame *>(image->data[0]);
        vk->sem_value[0]=value;
        static_cast<AVVulkanFramesContext *>(frames->hwctx)->unlock_frame(frames,vk);
    };
    return true;
}
int exportVulkanPlanes(std::shared_ptr<Frame> &frame,mine_gfx_device *device) {
    if(frame->exported)return MINE_DECODE_OK;
    if(frame->exportDenied)return MINE_DECODE_UNAVAILABLE;
    mine_gfx_video_frame view{};
    mine_gfx_device *exporter=frame->vulkanDevice?frame->vulkanDevice.get():device;
    if(!describeVulkanPicture(frame,view)||view.tiling!=VK_IMAGE_TILING_LINEAR||!exporter)
        return MINE_DECODE_UNAVAILABLE;
    mine_gfx_video_image_export published{};
    if(mine_gfx_video_export_image(exporter,&view,&published,nullptr,0) ||
       published.handle_type!=MINE_GFX_VIDEO_EXPORT_DMA_BUF ||
       !(published.flags&MINE_GFX_VIDEO_EXPORT_LAYOUT) ||
       published.fd<0 || published.memory_size>UINT32_MAX ||
       published.modifier==DRM_FORMAT_MOD_INVALID) {
        if(published.fd>=0)close(published.fd);
        if(published.acquire_sync_fd>=0)close(published.acquire_sync_fd);
        frame->exportDenied=true;
        return MINE_DECODE_UNAVAILABLE;
    }
    mine_gfx_video_dma_buf planes[2]{};
    planes[0].fd=published.fd;
    planes[0].object_size=published.memory_size;
    planes[0].modifier=published.modifier;
    planes[0].render_major=published.render_major;
    planes[0].render_minor=published.render_minor;
    planes[0].offsets[0]=published.offsets[0];
    planes[0].strides[0]=published.strides[0];
    planes[1].offsets[0]=published.offsets[1];
    planes[1].strides[0]=published.strides[1];
    if(published.acquire_sync_fd>=0){frame->acquireSyncFd=published.acquire_sync_fd;published.acquire_sync_fd=-1;}
    VADRMPRIMESurfaceDescriptor descriptor{};
    descriptor.fourcc=DRM_FORMAT_NV12;descriptor.width=view.width;descriptor.height=view.height;
    descriptor.num_objects=1;descriptor.num_layers=2;
    descriptor.objects[0].fd=planes[0].fd;
    descriptor.objects[0].size=uint32_t(planes[0].object_size);
    descriptor.objects[0].drm_format_modifier=planes[0].modifier;
    for(unsigned plane=0;plane<2;plane++) {
        auto &layer=descriptor.layers[plane];
        layer.drm_format=plane?DRM_FORMAT_GR88:DRM_FORMAT_R8;
        layer.num_planes=1;layer.object_index[0]=0;
        layer.offset[0]=planes[plane].offsets[0];layer.pitch[0]=planes[plane].strides[0];
    }
    frame->dma=descriptor;frame->exported=true;
    frame->renderMajor=planes[0].render_major;frame->renderMinor=planes[0].render_minor;
    exportedFrames++;
    return MINE_DECODE_OK;
}
int readVulkanPicture(Frame &frame,AVFrame &destination) {
    auto *ctx=reinterpret_cast<AVHWFramesContext *>(frame.gpu->hw_frames_ctx->data);
    const bool p010=frame.cpuFormat==AV_PIX_FMT_P010LE;
    if(p010&&!static_cast<AVVulkanFramesContext *>(ctx->hwctx)->layered_output) {
        const int allocated=av_frame_get_buffer(&destination,64);
        if(allocated<0)return allocated;
        VideoFramesLock guard(*static_cast<std::shared_ptr<DecodeVideo> *>(ctx->device_ctx->user_opaque));
        return av_hwframe_transfer_data(&destination,frame.gpu,0);
    }
    auto owner=frame.shared_from_this();mine_gfx_video_frame view{};
    if(!describeVulkanPicture(owner,view,true))return AVERROR(EINVAL);
    auto *lease=video_lease(ctx->device_ctx);
    const auto map=p010?mine_gfx_video_readback_p010_mapped:mine_gfx_video_readback_nv12_mapped;
    if(map) {
        // A single AVBufferRef owns both planes. Retaining the CPU picture keeps
        // the Vulkan allocation out of the reuse pool, even after decoder teardown.
        const uint64_t rows=destination.height;
        const uint64_t uvOffset=uint64_t(destination.linesize[0])*rows;
        const uint64_t size=uvOffset+uint64_t(destination.linesize[1])*((rows+1)/2)+AV_INPUT_BUFFER_PADDING_SIZE;
        if(size>SIZE_MAX)return AVERROR(EINVAL);
        mine_gfx_buffer *storage=nullptr;
        int status=map(lease,&view,destination.linesize[0],destination.linesize[1],uvOffset,size,&storage,nullptr,0);
        if(status==MINE_GFX_OK) {
            auto *bytes=static_cast<uint8_t *>(mine_gfx_buffer_contents(storage));
            auto release=[](void *handle,uint8_t *) { mine_gfx_buffer_destroy(static_cast<mine_gfx_buffer *>(handle)); };
            destination.buf[0]=av_buffer_create(bytes,size,release,storage,0);
            if(!destination.buf[0]){mine_gfx_buffer_destroy(storage);return AVERROR(ENOMEM);}
            destination.data[0]=bytes;
            destination.data[1]=bytes+uvOffset;
            return 0;
        }
        if(status!=MINE_GFX_UNSUPPORTED)return AVERROR(EIO);
    }
    const int allocated=av_frame_get_buffer(&destination,64);
    if(allocated<0)return allocated;
    const auto copy=p010?mine_gfx_video_readback_p010:mine_gfx_video_readback_nv12;
    return copy(lease,&view,destination.data[0],destination.linesize[0],
                destination.data[1],destination.linesize[1],nullptr,0)?AVERROR(EIO):0;
}
struct Decoder {
    std::shared_ptr<SharedVADevice> vaDevice;
    AVCodecContext *codec=nullptr;
    AVBufferRef *device=nullptr;
    std::shared_ptr<DecodeVideo> video;
    AVPixelFormat format=AV_PIX_FMT_VAAPI;
    AVPixelFormat cpuFormat=AV_PIX_FMT_NV12;
    uint32_t renderMajor=0,renderMinor=0;
    int proresWidth=0,proresHeight=0;
    ~Decoder(){VideoFramesLock guard(video);avcodec_free_context(&codec);av_buffer_unref(&device);}
};
bool permitted_build() {
    return std::strstr(avcodec_license(),"LGPL") &&
        !std::strstr(avcodec_configuration(),"--enable-gpl") &&
        !std::strstr(avcodec_configuration(),"--enable-nonfree");
}
std::vector<std::string> device_names() {
    const char *name=std::getenv("MINE_VAAPI_DEVICE");
    if(name&&*name)return {name};
    std::string hint;
    {auto &state=device_hints();std::lock_guard guard(state.mutex);hint=state.window.empty()?state.offscreen:state.window;}
    std::optional<std::string> physical;
    if(!hint.empty()){
        physical=decode_devices::physical_node(hint);
        if(!physical)return {};
    }
    uint32_t vendor=0;
    if(const char *value=std::getenv("MINE_METAL_DEVICE_VENDOR");value&&*value)
        if(!decode_devices::vendor_number(value,vendor))return {};
    std::vector<std::string> names;
    auto candidates=decode_devices::ordered(decode_devices::enumerate(),physical,vendor);
    if(!physical && candidates.size()>1) {
        if(const auto preferred=metal_preferred_registry_id()) {
            auto selected=std::find_if(candidates.begin(),candidates.end(),[&](const auto &d){
                return registryForPhysical(d.physical)==preferred;
            });
            if(selected!=candidates.end())std::rotate(candidates.begin(),selected,std::next(selected));
        }
    }
    for(const auto &candidate:candidates)names.push_back(candidate.path);
    return names;
}
AVPixelFormat choose_hardware(AVCodecContext *ctx,const AVPixelFormat *formats) {
    const auto desired=static_cast<Decoder *>(ctx->opaque)->format;
    for(;*formats!=AV_PIX_FMT_NONE;formats++)if(*formats==desired)return *formats;
    return AV_PIX_FMT_NONE;
}
bool profile_supported(AVBufferRef *device,VAProfile profile,uint8_t bitDepth=0) {
    auto *context=reinterpret_cast<AVHWDeviceContext *>(device->data);
    auto *va=static_cast<AVVAAPIDeviceContext *>(context->hwctx);
    int count=0,capacity=vaMaxNumEntrypoints(va->display);
    if(capacity<=0)return false;
    std::vector<VAEntrypoint> entries(size_t(capacity),VAEntrypointVLD);
    if(vaQueryConfigEntrypoints(va->display,profile,entries.data(),&count)!=VA_STATUS_SUCCESS)return false;
    if(count<=0 || count>capacity)return false;
    if(std::find(entries.begin(),entries.begin()+count,VAEntrypointVLD)==entries.begin()+count)return false;
    if(!bitDepth)return true;
    VAConfigAttrib target{VAConfigAttribRTFormat,0};
    return vaGetConfigAttributes(va->display,profile,VAEntrypointVLD,&target,1)==VA_STATUS_SUCCESS &&
        (target.value&(bitDepth==10?VA_RT_FORMAT_YUV420_10:VA_RT_FORMAT_YUV420));
}
AVCodecID codec_id(uint32_t codec) {
    switch(codec) {
    case MINE_DECODE_AVC: case 0x61766333: return AV_CODEC_ID_H264; // avc3
    case MINE_DECODE_HEVC: case 0x68657631: return AV_CODEC_ID_HEVC; // hev1
    case MINE_DECODE_AV1: return AV_CODEC_ID_AV1;
    default: return AV_CODEC_ID_NONE;
    }
}
VkVideoCodecOperationFlagBitsKHR vulkan_operation(AVCodecID codec) {
    if(codec==AV_CODEC_ID_AV1)return VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR;
    return codec==AV_CODEC_ID_HEVC?VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR:
                                  VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR;
}
VAProfile va_profile(AVCodecID codec,uint8_t profile) {
    if(codec==AV_CODEC_ID_AV1)return profile==0?VAProfileAV1Profile0:VAProfileNone;
    if(codec==AV_CODEC_ID_HEVC) {
        if(profile==1)return VAProfileHEVCMain;
        if(profile==2)return VAProfileHEVCMain10;
        return VAProfileNone;
    }
    switch(profile) {
    case 66:return VAProfileH264ConstrainedBaseline;
    case 77:return VAProfileH264Main;
    case 100:return VAProfileH264High;
    default:return VAProfileNone;
    }
}
int create_session(uint32_t type,const uint8_t *extra,uint32_t bytes,uint32_t width,uint32_t height,
                   uintptr_t *out,bool vulkan,std::shared_ptr<mine_gfx_device> graphics) {
    if(!out || !extra || !bytes || bytes>INT32_MAX-AV_INPUT_BUFFER_PADDING_SIZE || !width || !height || width>16384 || height>16384)return MINE_DECODE_INVALID;
    *out=0;
    const AVCodecID id=codec_id(type);
    const bool hevc=id==AV_CODEC_ID_HEVC;
    const bool av1=id==AV_CODEC_ID_AV1;
    if(!permitted_build() || id==AV_CODEC_ID_NONE)return MINE_DECODE_UNAVAILABLE;
    if(av1 && (bytes<4 || extra[0]!=0x81))return MINE_DECODE_INVALID;
    if(!av1 && (bytes<(hevc?23u:7u) || extra[0]!=1))return MINE_DECODE_UNAVAILABLE;
    uint8_t bitDepth=8;
    if(av1 && !mine_av1_420_config(extra,bytes,&bitDepth))return MINE_DECODE_UNAVAILABLE;
    const uint8_t profile=av1?0:hevc?mine_hevc_420_profile(extra,bytes,&bitDepth):extra[1];
    if(hevc&&!profile)return MINE_DECODE_UNAVAILABLE;
    const VAProfile vaProfile=va_profile(id,profile);
    const AVCodec *codec=avcodec_find_decoder(id);if(!codec)return MINE_DECODE_UNAVAILABLE;
    // NVDEC reaches this layer through FFmpeg's Vulkan Video backend, which
    // is preferred above and stays zero-copy into presentation. A CUDA device
    // alone is deliberately not opened here: the generic H.264/HEVC decoders
    // accept no CUDA output and cuvid's driver-side reorder breaks the packet
    // token contract these sessions rely on, so a CUDA session would only
    // fail every send.
    auto d=std::make_unique<Decoder>();
    if(bitDepth==10)d->cpuFormat=AV_PIX_FMT_P010LE;
    auto openVulkan=[&] {
        d->device=make_video_device(d->video,std::move(graphics),vulkan_operation(id),
                                    profile,bitDepth,width,height);
        if(d->device){
            d->format=AV_PIX_FMT_VULKAN;
            d->renderMajor=d->video->renderMajor;d->renderMinor=d->video->renderMinor;
        }
    };
    if(vulkan)openVulkan();
    if(!d->device&&vaProfile!=VAProfileNone) {
        for(const auto &name:device_names()){
            auto device=sharedVADevice(name);
            if(device && profile_supported(device->reference,vaProfile,av1?bitDepth:0) &&
               (d->device=av_buffer_ref(device->reference))){
                d->vaDevice=std::move(device);
                decode_devices::character_device(name,d->renderMajor,d->renderMinor);
                if(std::getenv("MINE_TRACE_CGL"))
                    std::fprintf(stderr,"mine: VideoToolbox session decodes %s with VAAPI on %s\n",
                                 av1?"AV1":hevc?"HEVC":"H.264",name.c_str());
                break;
            }
            av_buffer_unref(&d->device);
        }
    }
    if(!d->device&&!vulkan&&(av1||(hevc&&profile==2)))openVulkan();
    if(!d->device)return MINE_DECODE_UNAVAILABLE;
    d->codec=avcodec_alloc_context3(codec);if(!d->codec)return MINE_DECODE_FAILED;
    d->codec->hw_device_ctx=av_buffer_ref(d->device);if(!d->codec->hw_device_ctx)return MINE_DECODE_FAILED;
    d->codec->get_format=choose_hardware;d->codec->opaque=d.get();d->codec->thread_count=1;d->codec->thread_type=0;
    d->codec->flags|=AV_CODEC_FLAG_COPY_OPAQUE;
    d->codec->pkt_timebase={1,1000000};d->codec->width=int(width);d->codec->height=int(height);
    d->codec->extradata=static_cast<uint8_t *>(av_mallocz(bytes+AV_INPUT_BUFFER_PADDING_SIZE));
    if(!d->codec->extradata)return MINE_DECODE_FAILED;
    std::memcpy(d->codec->extradata,extra,bytes);d->codec->extradata_size=int(bytes);
    {VideoFramesLock guard(d->video);int opened=avcodec_open2(d->codec,codec,nullptr);
    if(opened<0 && std::getenv("MINE_TRACE_CGL"))
        std::fprintf(stderr,"mine: VideoToolbox session open failed (%d) format=%d device=%d\n",opened,int(d->format),int(d->device?reinterpret_cast<AVHWDeviceContext *>(d->device->data)->type:-1));
    if(opened<0)return MINE_DECODE_UNAVAILABLE;}
    *out=reinterpret_cast<uintptr_t>(d.release());return MINE_DECODE_OK;
}
int create_prores(uint32_t type,uint32_t width,uint32_t height,uintptr_t *out) {
    if(!out)return MINE_DECODE_INVALID;
    *out=0;
    if(!width || !height || width>16384 || height>16384)return MINE_DECODE_INVALID;
    if(!permitted_build())return MINE_DECODE_UNAVAILABLE;
    const AVCodec *codec=avcodec_find_decoder(AV_CODEC_ID_PRORES);
    if(!codec)return MINE_DECODE_UNAVAILABLE;
    auto d=std::make_unique<Decoder>();
    d->codec=avcodec_alloc_context3(codec);
    if(!d->codec)return MINE_DECODE_FAILED;
    d->proresWidth=d->codec->width=int(width);
    d->proresHeight=d->codec->height=int(height);
    d->codec->codec_tag=MKTAG(uint8_t(type>>24),uint8_t(type>>16),uint8_t(type>>8),uint8_t(type));
    d->codec->thread_count=4;
    d->codec->thread_type=FF_THREAD_SLICE;
    d->codec->flags|=AV_CODEC_FLAG_COPY_OPAQUE;
    d->codec->pkt_timebase={1,1000000};
    if(av_opt_set_int(d->codec->priv_data,"mine_high_depth",1,0)<0 ||
       avcodec_open2(d->codec,codec,nullptr)<0)return MINE_DECODE_UNAVAILABLE;
    *out=reinterpret_cast<uintptr_t>(d.release());return MINE_DECODE_OK;
}
int create_video(uint32_t codec,uint32_t output,const uint8_t *extra,uint32_t bytes,uint32_t width,
                 uint32_t height,uintptr_t *out) {
    if(output>MINE_DECODE_OUTPUT_METAL)return MINE_DECODE_INVALID;
    if(mine_prores_profile(codec)>=0)
        return output==MINE_DECODE_OUTPUT_DEFAULT && !bytes ?
            create_prores(codec,width,height,out):MINE_DECODE_INVALID;
    bool vulkan=output==MINE_DECODE_OUTPUT_METAL;
    std::shared_ptr<mine_gfx_device> probeDevice;
#ifdef MINE_HAVE_CGL_VIDEO
    if(output==MINE_DECODE_OUTPUT_GL)vulkan=cgl_video_requested()&&cgl_video_window_eligible(probeDevice);
#endif
    return create_session(codec,extra,bytes,width,height,out,vulkan,std::move(probeDevice));
}
int create_gl(const uint8_t *extra,uint32_t bytes,uint32_t width,uint32_t height,uintptr_t *out) {
    return create_video(MINE_DECODE_AVC,MINE_DECODE_OUTPUT_GL,extra,bytes,width,height,out);
}
int create(const uint8_t *extra,uint32_t bytes,uint32_t width,uint32_t height,uintptr_t *out) {
    return create_video(MINE_DECODE_AVC,MINE_DECODE_OUTPUT_DEFAULT,extra,bytes,width,height,out);
}
int create_metal(const uint8_t *extra,uint32_t bytes,uint32_t width,uint32_t height,uintptr_t *out) {
    return create_video(MINE_DECODE_AVC,MINE_DECODE_OUTPUT_METAL,extra,bytes,width,height,out);
}
bool prores_packet_matches(const Decoder &decoder,const uint8_t *data,uint32_t bytes) {
    if(bytes<28 || AV_RB16(data+16)!=decoder.proresWidth ||
       AV_RB16(data+18)!=decoder.proresHeight)return false;
    if(!(data[20]&0x0c))return true;

    // The interlace flag describes a full frame with two field pictures.
    // The pinned decoder accepts a first field alone, leaving the other rows unset.
    const uint32_t picture=8u+AV_RB16(data+8);
    if(picture<28 || picture>bytes-16)return false;
    const uint32_t firstSize=AV_RB32(data+picture+1);
    return firstSize>=8 && firstSize<=bytes-picture-8;
}
int send(uintptr_t session,const uint8_t *data,uint32_t bytes,int64_t pts,int64_t dts,uint64_t token) {
    auto *d=reinterpret_cast<Decoder *>(session);
    if(!d || !data || !bytes || bytes>INT32_MAX)return MINE_DECODE_INVALID;
    if(d->proresWidth && !prores_packet_matches(*d,data,bytes))return MINE_DECODE_INVALID;
    AVPacket *packet=av_packet_alloc();if(!packet)return MINE_DECODE_FAILED;
    int status=av_new_packet(packet,int(bytes));
    if(status>=0) {
        std::memcpy(packet->data,data,bytes);packet->pts=pts;packet->dts=dts;
        packet->opaque_ref=av_buffer_alloc(sizeof(token));
        if(!packet->opaque_ref)status=AVERROR(ENOMEM);
        else {std::memcpy(packet->opaque_ref->data,&token,sizeof(token));VideoFramesLock guard(d->video);status=avcodec_send_packet(d->codec,packet);}
    }
    av_packet_free(&packet);
    return status==AVERROR(EAGAIN)?MINE_DECODE_AGAIN:status<0?MINE_DECODE_FAILED:MINE_DECODE_OK;
}
int receive_image(uintptr_t session,mine_decode_image *out,bool download) {
    auto *d=reinterpret_cast<Decoder *>(session);if(!d || !out)return MINE_DECODE_INVALID;
    *out={};
    const bool prores=d->codec->codec_id==AV_CODEC_ID_PRORES;
    if(prores && download)return MINE_DECODE_INVALID;
    auto f=std::make_shared<Frame>();
    AVFrame *&picture=prores?f->cpu:f->gpu;
    picture=av_frame_alloc();if(!picture)return MINE_DECODE_FAILED;
    int e;{VideoFramesLock guard(d->video);e=avcodec_receive_frame(d->codec,picture);}
    if(e>=0 && (!picture->opaque_ref || picture->opaque_ref->size<sizeof(uint64_t)))e=AVERROR(EINVAL);
    if(e>=0 && prores) {
        if(picture->width!=d->proresWidth || picture->height!=d->proresHeight ||
           picture->decode_error_flags)e=AVERROR_INVALIDDATA;
        f->softwareDepth=d->codec->bits_per_raw_sample;
        f->pixelFormat=f->softwareDepth==12?MINE_VIDEO_AYUV16_VIDEO_RANGE:MINE_VIDEO_V216_VIDEO_RANGE;
    }
    if(e>=0 && !prores && (picture->format!=d->format || !picture->hw_frames_ctx ||
        reinterpret_cast<AVHWFramesContext *>(picture->hw_frames_ctx->data)->sw_format!=d->cpuFormat))e=AVERROR(EINVAL);
    if(e>=0 && !prores){
        auto *layout=reinterpret_cast<AVHWFramesContext *>(f->gpu->hw_frames_ctx->data);
        f->cpuFormat=layout->sw_format;
        if(f->cpuFormat==AV_PIX_FMT_P010LE)
            f->pixelFormat=f->gpu->color_range==AVCOL_RANGE_JPEG?MINE_VIDEO_P010_FULL_RANGE:MINE_VIDEO_P010_VIDEO_RANGE;
        else if(d->codec->codec_id==AV_CODEC_ID_AV1 && f->gpu->color_range==AVCOL_RANGE_JPEG)
            f->pixelFormat=MINE_VIDEO_NV12_FULL_RANGE;
        f->layoutWidth=layout->width;f->layoutHeight=layout->height;int lines[4]={};
        if(f->layoutWidth<f->gpu->width||f->layoutHeight<f->gpu->height||av_image_fill_linesizes(lines,f->cpuFormat,f->layoutWidth)<0)e=AVERROR(EINVAL);
        else for(unsigned n=0;n<2;n++)f->cpuStride[n]=(lines[n]+63)&~63;
    }
    if(e>=0){std::memcpy(&f->token,picture->opaque_ref->data,sizeof(f->token));if(download){if(materialize(*f)!=MINE_DECODE_OK)e=AVERROR(EIO);else f->writableCPU=true;}}
    if(e>=0){f->vaDevice=d->vaDevice;f->renderMajor=d->renderMajor;f->renderMinor=d->renderMinor;if(d->video)f->vulkanDevice=d->video->graphics;}
    if(e>=0){uintptr_t handle=nextFrame.fetch_add(1);{std::lock_guard guard(framesMutex);frames.emplace(handle,f);}fill_image(*f,handle,out);receivedFrames++;}
    return e==AVERROR(EAGAIN)?MINE_DECODE_AGAIN:e==AVERROR_EOF?MINE_DECODE_END:e<0?MINE_DECODE_FAILED:MINE_DECODE_OK;
}
// Existing ABI keeps CPU planes valid. New VT receive explicitly opts into HW storage.
int receive(uintptr_t session,mine_decode_image *out){return receive_image(session,out,true);}
int receive_surface(uintptr_t session,mine_decode_image *out){return receive_image(session,out,false);}
int drain(uintptr_t session) {
    auto *d=reinterpret_cast<Decoder *>(session);if(!d)return MINE_DECODE_INVALID;
    VideoFramesLock guard(d->video);int e=avcodec_send_packet(d->codec,nullptr);
    return e==AVERROR(EAGAIN)?MINE_DECODE_AGAIN:e==AVERROR_EOF?MINE_DECODE_END:e<0?MINE_DECODE_FAILED:MINE_DECODE_OK;
}
int output_pending(uintptr_t session) {
    auto *d=reinterpret_cast<Decoder *>(session);
    if(!d || d->codec->codec_id!=AV_CODEC_ID_HEVC)return MINE_DECODE_INVALID;
    VideoFramesLock guard(d->video);
    return av_opt_set_int(d->codec->priv_data,"mine_output_pending",1,0)<0 ?
        MINE_DECODE_FAILED : MINE_DECODE_OK;
}
void flush(uintptr_t session){auto *d=reinterpret_cast<Decoder *>(session);if(d){VideoFramesLock guard(d->video);avcodec_flush_buffers(d->codec);}}
void destroy(uintptr_t session){delete reinterpret_cast<Decoder *>(session);}
void image_release(uintptr_t frame){std::shared_ptr<Frame> release;{std::lock_guard guard(framesMutex);auto i=frames.find(frame);if(i!=frames.end()){release=std::move(i->second);frames.erase(i);}}}
int supported(uint32_t codec) {
    const AVCodecID id=codec_id(codec);
    if(id==AV_CODEC_ID_NONE || !permitted_build() || !avcodec_find_decoder(id))return 0;
    const bool av1=id==AV_CODEC_ID_AV1;
    static constexpr uint8_t avcProfiles[]={100,77,66},hevcProfiles[]={1,2},av1Profiles[]={0};
    std::span<const uint8_t> profiles=id==AV_CODEC_ID_HEVC ? std::span<const uint8_t>(hevcProfiles) :
        av1 ? std::span<const uint8_t>(av1Profiles) : std::span<const uint8_t>(avcProfiles);
    auto vulkanSupported=[&] {
        auto graphics=metal_video_graphics_device();
        if(!graphics)return false;
        mine_gfx_video_device *lease=nullptr;
        if(mine_gfx_video_device_acquire(graphics.get(),&lease,nullptr,0)||!lease)return false;
        mine_gfx_video_output_caps caps{};
        bool ok=std::any_of(profiles.begin(),profiles.end(),[&](uint8_t profile){
            return video_query_output(lease,vulkan_operation(id),profile,8,0,0,caps) ||
                ((av1 || (id==AV_CODEC_ID_HEVC && profile==2)) &&
                 video_query_output(lease,vulkan_operation(id),profile,10,0,0,caps));
        });
        mine_gfx_video_device_release(lease);
        return ok;
    };
    bool preferVulkan=false;
#ifdef MINE_HAVE_CGL_VIDEO
    preferVulkan=cgl_video_requested();
#endif
    if(preferVulkan&&vulkanSupported())return 1;
    for(const auto &name:device_names()){
        auto device=sharedVADevice(name);
        if(device && std::any_of(profiles.begin(),profiles.end(),[&](uint8_t profile){
            const auto vaProfile=va_profile(id,profile);
            return profile_supported(device->reference,vaProfile,av1?8:0) ||
                (av1 && profile_supported(device->reference,vaProfile,10));
        }))return 1;
    }
    return (av1 || id==AV_CODEC_ID_HEVC)&&!preferVulkan&&vulkanSupported();
}
} // namespace
int decode_external_image(std::shared_ptr<ExternalVideoFrame> source,mine_decode_image*out){
 if(!source||!out||!source->owner||!source->planeCount||source->planeCount>2||!source->image.width||!source->image.height)return MINE_DECODE_INVALID;
 auto f=std::make_shared<Frame>();f->external=std::move(source);f->externalImage=f->external->image;
 uintptr_t handle=nextFrame.fetch_add(1);{std::lock_guard guard(framesMutex);frames.emplace(handle,f);}fill_image(*f,handle,out);return MINE_DECODE_OK;
}
namespace {
#include "decode_composition.inc"
#include "decode_cuda_composition.inc"
struct CompositionDevice {std::unique_ptr<VAComposition> va;std::unique_ptr<CUDAComposition> nv;};
std::atomic<uint64_t> compositionFrames{0},compositionDirect{0};
}
int decode_composite_region(void **owner,uint32_t w,uint32_t h,const mine_asset_video_region *region,mine_decode_image *out) {
    if(!owner || !region || !out || !w || !h || w>16384 || h>16384 || ((w|h)&1))return MINE_DECODE_INVALID;
    *out={};auto input=frame_for(region->frame);if(!input)return MINE_DECODE_UNAVAILABLE;
    std::lock_guard lock(input->mutex);
    if(!input->gpu || input->writableCPU || input->failed ||
       (input->cpuFormat!=AV_PIX_FMT_NV12 && input->cpuFormat!=AV_PIX_FMT_P010LE))
        return MINE_DECODE_UNAVAILABLE;
    try {
        if(!*owner)*owner=new CompositionDevice;
        auto *devices=static_cast<CompositionDevice *>(*owner);
        if(input->gpu->format==AV_PIX_FMT_VULKAN) {
            if(region->sw!=region->dw || region->sh!=region->dh)return MINE_DECODE_UNAVAILABLE;
            const char *encoder=std::getenv("MINE_VIDEO_ENCODER");
            if(encoder && *encoder && std::strcmp(encoder,"nvenc"))return MINE_DECODE_UNAVAILABLE;
            auto *ctx=reinterpret_cast<AVHWFramesContext *>(input->gpu->hw_frames_ctx->data);
            if(!devices->nv) {
                auto candidate=std::make_unique<CUDAComposition>();
                if(!candidate->initialize(ctx->device_ctx,w,h,input->cpuFormat))return MINE_DECODE_UNAVAILABLE;
                devices->nv=std::move(candidate);
            }
            if(devices->nv->width!=w || devices->nv->height!=h)return MINE_DECODE_UNAVAILABLE;
            int status=devices->nv->render(input,*region,out);if(!status)++compositionFrames;return status;
        }
        if(input->cpuFormat!=AV_PIX_FMT_NV12)return MINE_DECODE_UNAVAILABLE;
        if(!region->dx && !region->dy && !region->sx && !region->sy && region->sw==w && region->dw==w &&
           region->sh==h && region->dh==h && input->gpu->width==static_cast<int>(w) && input->gpu->height==static_cast<int>(h)) {
            // The encoder retains an FFmpeg device reference independently of our decoder lease.
            // Pin the same VA display across adjacent source sessions, even before the first effect.
            if(!devices->va && input->vaDevice) {
                auto state=std::make_unique<VAComposition>();state->device=input->vaDevice;devices->va=std::move(state);
            }
            uintptr_t key=nextFrame.fetch_add(1);
            {std::lock_guard guard(framesMutex);frames.emplace(key,input);}
            fill_image(*input,key,out);++compositionDirect;return MINE_DECODE_OK;
        }
        if(input->gpu->format!=AV_PIX_FMT_VAAPI || !input->vaDevice)return MINE_DECODE_UNAVAILABLE;
        auto *state=devices->va.get();
        if(!state) {
            auto fresh=std::make_unique<VAComposition>();if(!fresh->initialize(input,w,h))return MINE_DECODE_UNAVAILABLE;
            state=fresh.get();devices->va=std::move(fresh);
        }
        if(state->context==VA_INVALID_ID && (state->device!=input->vaDevice || !state->initialize(input,w,h)))return MINE_DECODE_UNAVAILABLE;
        if(state->width!=w || state->height!=h)return MINE_DECODE_UNAVAILABLE;
        int status=state->render(input,*region,out);if(!status)++compositionFrames;return status;
    }catch(const std::bad_alloc &){return MINE_DECODE_FAILED;}
}
void decode_composite_close(void *owner){delete static_cast<CompositionDevice *>(owner);}
uint64_t decode_composite_count(){return compositionFrames.load();}
uint64_t decode_composite_direct(){return compositionDirect.load();}
std::vector<std::string> decode_encoder_devices(){return device_names();}
int decode_reference_for_encode(uintptr_t handle,AVFrame **out,void **vulkanConversion) {
    if(!out)return MINE_DECODE_INVALID;*out=nullptr;
    auto frame=frame_for(handle);if(!frame)return MINE_DECODE_INVALID;
    std::unique_lock guard(frame->mutex);
    if(frame->failed)return MINE_DECODE_FAILED;
    if(frame->writableCPU || !frame->gpu || !frame->gpu->hw_frames_ctx)return MINE_DECODE_UNAVAILABLE;
    if(frame->gpu->format==AV_PIX_FMT_VULKAN && vulkanConversion) {
        auto w=uint32_t(frame->gpu->width),h=uint32_t(frame->gpu->height);
        mine_asset_video_region full{handle,0,0,0,0,w,h,w,h};mine_decode_image encoded{};
        guard.unlock();
        int result=decode_composite_region(vulkanConversion,w,h,&full,&encoded);
        if(!result){result=decode_reference_for_encode(encoded.frame,out,nullptr);image_release(encoded.frame);}
        return result;
    }
    if(frame->gpu->format==AV_PIX_FMT_CUDA) {
        *out=av_frame_clone(frame->gpu);return *out?MINE_DECODE_OK:MINE_DECODE_FAILED;
    }
    if(frame->gpu->format!=AV_PIX_FMT_VAAPI)return MINE_DECODE_UNAVAILABLE;
    auto *framesContext=reinterpret_cast<AVHWFramesContext *>(frame->gpu->hw_frames_ctx->data);
    auto *deviceContext=reinterpret_cast<AVHWDeviceContext *>(framesContext->device_ref->data);
    auto *va=static_cast<AVVAAPIDeviceContext *>(deviceContext->hwctx);
    auto surface=static_cast<VASurfaceID>(reinterpret_cast<uintptr_t>(frame->gpu->data[3]));
    if(!frame->vaReady) {
        surfaceSynchronizations++;
        if(vaSyncSurface(va->display,surface)!=VA_STATUS_SUCCESS){frame->failed=true;return MINE_DECODE_FAILED;}
        frame->vaReady=true;
    }
    *out=av_frame_clone(frame->gpu);
    return *out?MINE_DECODE_OK:MINE_DECODE_FAILED;
}
void decode_note_renderer_device(const char *node,bool window){
    if(!node||!*node)return;
    auto &state=device_hints();std::lock_guard guard(state.mutex);
    (window?state.window:state.offscreen)=node;
}
void decode_note_egl_display(void *value,bool window){
    auto display=static_cast<EGLDisplay>(value);
    const char *client=eglQueryString(EGL_NO_DISPLAY,EGL_EXTENSIONS);
    if(!client||(!std::strstr(client,"EGL_EXT_device_query")&&
                 !std::strstr(client,"EGL_EXT_device_base")))return;
    auto query=reinterpret_cast<PFNEGLQUERYDISPLAYATTRIBEXTPROC>(eglGetProcAddress("eglQueryDisplayAttribEXT"));
    auto string=reinterpret_cast<PFNEGLQUERYDEVICESTRINGEXTPROC>(eglGetProcAddress("eglQueryDeviceStringEXT"));
    EGLAttrib device=0;
    if(!query||!string||!query(display,EGL_DEVICE_EXT,&device))return;
    auto native=reinterpret_cast<EGLDeviceEXT>(device);
    const char *extensions=string(native,EGL_EXTENSIONS);
    if(!extensions||std::strstr(extensions,"EGL_MESA_device_software"))return;
    const char *node=nullptr;
    if(std::strstr(extensions,"EGL_EXT_device_drm_render_node"))
        node=string(native,EGL_DRM_RENDER_NODE_FILE_EXT);
    if(!node&&std::strstr(extensions,"EGL_EXT_device_drm"))
        node=string(native,EGL_DRM_DEVICE_FILE_EXT);
    if(node&&*node)decode_note_renderer_device(node,window);
}
#ifdef MINE_HAVE_CGL_VIDEO
int decode_vulkan_surface(uintptr_t handle,std::shared_ptr<DecodeSurface> &out){
    out.reset();auto frame=frame_for(handle);if(!frame)return MINE_DECODE_INVALID;
    std::lock_guard guard(frame->mutex);if(frame->failed)return MINE_DECODE_FAILED;
    if(frame->writableCPU||!frame->gpu||frame->gpu->format!=AV_PIX_FMT_VULKAN)return MINE_DECODE_UNAVAILABLE;
    out=std::make_shared<DecodeSurface>();out->serial=handle;out->lifetime=frame;
    out->width=frame->gpu->width;out->height=frame->gpu->height;return MINE_DECODE_OK;
}
int decode_vulkan_dmabuf(uintptr_t handle,std::shared_ptr<DecodeSurface> &out){
    out.reset();auto frame=frame_for(handle);if(!frame)return MINE_DECODE_INVALID;
    std::lock_guard guard(frame->mutex);if(frame->failed)return MINE_DECODE_FAILED;
    if(frame->writableCPU||!frame->gpu||frame->gpu->format!=AV_PIX_FMT_VULKAN)return MINE_DECODE_UNAVAILABLE;
    auto device=metal_video_graphics_device();
    int status=exportVulkanPlanes(frame,device?device.get():nullptr);
    if(status!=MINE_DECODE_OK)return status;
    auto result=std::make_shared<DecodeSurface>();
    result->descriptor=frame->dma;result->lifetime=frame;result->acquireSyncFd=frame->acquireSyncFd;
    result->width=frame->gpu->width;result->height=frame->gpu->height;result->serial=handle;
    out=std::move(result);return MINE_DECODE_OK;
}
#endif
int decode_surface(uintptr_t handle,std::shared_ptr<DecodeSurface> &out) {
    out.reset();auto frame=frame_for(handle);if(!frame)return MINE_DECODE_INVALID;std::lock_guard guard(frame->mutex);
    if(frame->failed)return MINE_DECODE_FAILED;
    if(frame->external||frame->writableCPU||!frame->gpu||frame->gpu->format!=AV_PIX_FMT_VAAPI||
       frame->cpuFormat!=AV_PIX_FMT_NV12)return MINE_DECODE_UNAVAILABLE;
    if(!frame->exported){
        auto *framesContext=reinterpret_cast<AVHWFramesContext *>(frame->gpu->hw_frames_ctx->data);
        auto *deviceContext=reinterpret_cast<AVHWDeviceContext *>(framesContext->device_ref->data);
        auto *va=static_cast<AVVAAPIDeviceContext *>(deviceContext->hwctx);
        VASurfaceID id=static_cast<VASurfaceID>(reinterpret_cast<uintptr_t>(frame->gpu->data[3]));
        // VA export does not synchronize producer writes by specification.
        // A Frame retains this immutable producer surface, so an earlier
        // encoder reference or VPP completion already establishes readiness.
        if(!frame->vaReady) {
            surfaceSynchronizations++;
            if(vaSyncSurface(va->display,id)!=VA_STATUS_SUCCESS){frame->failed=true;return MINE_DECODE_FAILED;}
            frame->vaReady=true;
        }
        VADRMPRIMESurfaceDescriptor descriptor{};
        VAStatus status=vaExportSurfaceHandle(va->display,id,VA_SURFACE_ATTRIB_MEM_TYPE_DRM_PRIME_2,VA_EXPORT_SURFACE_READ_ONLY|VA_EXPORT_SURFACE_SEPARATE_LAYERS,&descriptor);
        if(status==VA_STATUS_ERROR_UNSUPPORTED_MEMORY_TYPE||status==VA_STATUS_ERROR_UNIMPLEMENTED)return MINE_DECODE_UNAVAILABLE;
        if(status!=VA_STATUS_SUCCESS){frame->failed=true;return MINE_DECODE_FAILED;}
        if(descriptor.num_objects>4 || descriptor.num_layers!=2){for(unsigned n=0;n<descriptor.num_objects&&n<4;n++)close(descriptor.objects[n].fd);frame->failed=true;return MINE_DECODE_FAILED;}
        frame->dma=descriptor;frame->exported=true;exportedFrames++;
    }
    auto result=std::make_shared<DecodeSurface>();result->descriptor=frame->dma;result->lifetime=frame;result->width=frame->gpu->width;result->height=frame->gpu->height;result->serial=handle;out=std::move(result);return MINE_DECODE_OK;
}
uint64_t decode_cpu_maps(){return cpuMaps.load();}
void decode_transfer_statistics(uint64_t*a,uint64_t*b,uint64_t*c,uint64_t*d,uint64_t*e){transfer_stats(a,b,c,d,e);}
int decode_surface_status(const std::shared_ptr<DecodeSurface> &surface){if(!surface||!surface->lifetime)return MINE_DECODE_INVALID;auto frame=std::static_pointer_cast<Frame>(surface->lifetime);std::lock_guard guard(frame->mutex);return frame->failed?MINE_DECODE_FAILED:frame->writableCPU?MINE_DECODE_UNAVAILABLE:MINE_DECODE_OK;}
int decode_surface_map(const std::shared_ptr<DecodeSurface> &surface,mine_decode_image *out){
 if(!surface||!surface->lifetime||!out)return MINE_DECODE_INVALID;auto frame=std::static_pointer_cast<Frame>(surface->lifetime);std::lock_guard guard(frame->mutex);cpuMaps++;int status=materialize(*frame);if(!status)fill_image(*frame,0,out);return status;
}
void decode_surface_fail(const std::shared_ptr<DecodeSurface> &surface){if(!surface||!surface->lifetime)return;auto frame=std::static_pointer_cast<Frame>(surface->lifetime);std::lock_guard guard(frame->mutex);frame->failed=true;}
static int differentPhysicalGpu(mine_gfx_device *device,uint32_t major,uint32_t minor,char *diag,size_t cap) {
    uint32_t haveMajor=0,haveMinor=0;
    if(mine_gfx_video_render_node(device,&haveMajor,&haveMinor)) {
        if(!(major||minor))return MINE_GFX_OK;
        if(diag&&cap)std::snprintf(diag,cap,"consumer has no DRM render node; refusing a hidden copy");
        return MINE_GFX_UNSUPPORTED;
    }
    if((major||minor)&&(major!=haveMajor||minor!=haveMinor)) {
        if(diag&&cap)std::snprintf(diag,cap,"producer and consumer physical GPUs differ; refusing cross-GPU copy");
        return MINE_GFX_UNSUPPORTED;
    }
    return MINE_GFX_OK;
}
int decode_metal_plane(uintptr_t handle,mine_gfx_device *device,uint32_t plane,uint32_t width,uint32_t height,
                       mine_gfx_target **out,char *diag,size_t cap,uint32_t *metalFormat) {
    auto frame=frame_for(handle);
    if(!frame||plane>=2||!out)return MINE_GFX_INVALID;
    *out=nullptr;if(metalFormat)*metalFormat=plane?30:10;
    if(frame->external){
        std::lock_guard guard(frame->mutex);
        if(frame->failed||frame->writableCPU||plane>=frame->external->planeCount)return MINE_GFX_UNSUPPORTED;
        auto view=frame->external->planes[plane];if(view.width!=width||view.height!=height)return MINE_GFX_INVALID;if(metalFormat)*metalFormat=view.format;
        if(int gpu=differentPhysicalGpu(device,view.render_major,view.render_minor,diag,cap))return gpu;
        using Owner=std::shared_ptr<Frame>;view.opaque=&frame;
        view.retain=[](void*p)->void*{return new(std::nothrow)Owner(*static_cast<Owner*>(p));};
        view.release=[](void*p){delete static_cast<Owner*>(p);};
        return mine_gfx_video_dma_buf_import(device,&view,out,diag,cap);
    }
    if(!frame->gpu||frame->cpuFormat!=AV_PIX_FMT_NV12)return MINE_GFX_UNSUPPORTED;
    if(frame->gpu->format==AV_PIX_FMT_VAAPI) {
        std::shared_ptr<DecodeSurface> surface;
        int status=decode_surface(handle,surface);
        if(status!=MINE_DECODE_OK)return status==MINE_DECODE_INVALID?MINE_GFX_INVALID:MINE_GFX_UNSUPPORTED;
        std::lock_guard guard(frame->mutex);
        if(frame->failed||frame->writableCPU)return MINE_GFX_UNSUPPORTED;
        uint32_t consumerMajor=0,consumerMinor=0;
        if(mine_gfx_video_render_node(device,&consumerMajor,&consumerMinor))return MINE_GFX_UNSUPPORTED;
        const bool peer=frame->renderMajor!=consumerMajor||frame->renderMinor!=consumerMinor;
        const auto &dma=surface->descriptor;
        if(plane>=dma.num_layers||(plane?(surface->width+1)/2:surface->width)!=width||
           (plane?(surface->height+1)/2:surface->height)!=height||frame->gpu->crop_left||
           frame->gpu->crop_top||frame->gpu->crop_right||frame->gpu->crop_bottom)
            return MINE_GFX_UNSUPPORTED;
        const auto &layer=dma.layers[plane];
        if(!layer.num_planes||layer.num_planes>4||layer.drm_format!=(plane?DRM_FORMAT_GR88:DRM_FORMAT_R8))
            return MINE_GFX_UNSUPPORTED;
        uint32_t object=layer.object_index[0];
        if(object>=dma.num_objects)return MINE_GFX_INVALID;
        mine_gfx_video_dma_buf view{};
        view.width=width;view.height=height;view.format=plane?30:10;
        view.render_major=frame->renderMajor;view.render_minor=frame->renderMinor;
        view.memory_plane_count=layer.num_planes;view.fd=dma.objects[object].fd;
        view.object_size=dma.objects[object].size;view.modifier=dma.objects[object].drm_format_modifier;
        for(unsigned n=0;n<layer.num_planes;n++) {
            if(layer.object_index[n]!=object)return MINE_GFX_UNSUPPORTED;
            view.offsets[n]=layer.offset[n];view.strides[n]=layer.pitch[n];
        }
        using FrameRef=std::shared_ptr<Frame>;
        view.opaque=&frame;
        view.retain=[](void *ref)->void *{return new(std::nothrow) FrameRef(*static_cast<FrameRef *>(ref));};
        view.release=[](void *ref){delete static_cast<FrameRef *>(ref);};
        if (!peer) return mine_gfx_video_dma_buf_import(device,&view,out,diag,cap);
        view.flags |= MINE_GFX_VIDEO_DMA_ALLOW_PRIME;
        if (!mine_gfx_video_dma_buf_import(device,&view,out,diag,cap)) return MINE_GFX_OK;
#ifdef MINE_HAVE_VIDEO_GBM
        if (!frame->vaDevice) return MINE_GFX_UNSUPPORTED;
        if (!frame->prime) {
            auto *ctx = reinterpret_cast<AVHWDeviceContext *>(frame->vaDevice->reference->data);
            auto display = static_cast<AVVAAPIDeviceContext *>(ctx->hwctx)->display;
            auto shared = frame->vaDevice->prime.acquire(display,surface->width,surface->height);
            if (!shared) return MINE_GFX_UNSUPPORTED;
            VACopyObject source{}, destination{};
            source.obj_type = destination.obj_type = VACopyObjectSurface;
            source.object.surface_id = static_cast<VASurfaceID>(reinterpret_cast<uintptr_t>(frame->gpu->data[3]));
            destination.object.surface_id = shared->surface;
            VACopyOption options{};
            options.bits.va_copy_sync = VA_EXEC_ASYNC;
            VAStatus result = vaCopy(display,&destination,&source,options);
            if (result != VA_STATUS_SUCCESS || vaSyncSurface(display,shared->surface) != VA_STATUS_SUCCESS) {
                if (diag && cap) std::snprintf(diag,cap,"VA copy to a PRIME surface failed");
                return MINE_GFX_UNSUPPORTED;
            }
            surfaceSynchronizations++;
            frame->prime = std::move(shared);
        }
        view.memory_plane_count=1;
        view.fd=frame->prime->fd;
        view.object_size=frame->prime->bytes;
        view.modifier=DRM_FORMAT_MOD_LINEAR;
        view.strides[0]=frame->prime->pitch;
        view.offsets[0]=plane?frame->prime->chromaOffset:0;
        int imported=mine_gfx_video_dma_buf_import(device,&view,out,diag,cap);
        if(std::getenv("MINE_TRACE_CGL_FALLBACK"))
            std::fprintf(stderr,"mine: VA PRIME decode plane=%u size=%ux%u producer=%u:%u consumer=%u:%u imported=%d\n",
                plane,width,height,frame->renderMajor,frame->renderMinor,consumerMajor,consumerMinor,!imported);
        return imported;
#else
        return MINE_GFX_UNSUPPORTED;
#endif
    }
    std::lock_guard guard(frame->mutex);
    if(frame->failed||frame->writableCPU||!frame->gpu)return MINE_GFX_UNSUPPORTED;
    if(int gpu=differentPhysicalGpu(device,frame->renderMajor,frame->renderMinor,diag,cap))return gpu;
    using FrameRef=std::shared_ptr<Frame>;
    auto retain=[](void *ref)->void *{return new(std::nothrow) FrameRef(*static_cast<FrameRef *>(ref));};
    auto release=[](void *ref){delete static_cast<FrameRef *>(ref);};
    if(exportVulkanPlanes(frame,device)==MINE_DECODE_OK) {
        const auto &dma=frame->dma;
        if(plane>=dma.num_layers||(plane?(dma.width+1)/2:dma.width)!=width||
           (plane?(dma.height+1)/2:dma.height)!=height)
            return MINE_GFX_UNSUPPORTED;
        const auto &layer=dma.layers[plane];
        if(!layer.num_planes||layer.num_planes>4||layer.drm_format!=(plane?DRM_FORMAT_GR88:DRM_FORMAT_R8))
            return MINE_GFX_UNSUPPORTED;
        uint32_t object=layer.object_index[0];
        if(object>=dma.num_objects)return MINE_GFX_INVALID;
        mine_gfx_video_dma_buf dmaView{};
        dmaView.width=width;dmaView.height=height;dmaView.format=plane?30:10;
        dmaView.render_major=frame->renderMajor;dmaView.render_minor=frame->renderMinor;
        dmaView.memory_plane_count=layer.num_planes;dmaView.fd=dma.objects[object].fd;
        dmaView.object_size=dma.objects[object].size;dmaView.modifier=dma.objects[object].drm_format_modifier;
        for(unsigned n=0;n<layer.num_planes;n++) {
            if(layer.object_index[n]!=object)return MINE_GFX_UNSUPPORTED;
            dmaView.offsets[n]=layer.offset[n];dmaView.strides[n]=layer.pitch[n];
        }
        if(frame->acquireSyncFd>=0){dmaView.flags=1;dmaView.acquire_sync_fd=frame->acquireSyncFd;}
        dmaView.opaque=&frame;dmaView.retain=retain;dmaView.release=release;
        return mine_gfx_video_dma_buf_import(device,&dmaView,out,diag,cap);
    }
    mine_gfx_video_frame view{};
    if(!describeVulkanPicture(frame,view) ||
       (plane?(view.width+1)/2:view.width)!=width || (plane?(view.height+1)/2:view.height)!=height)
        return MINE_GFX_UNSUPPORTED;
    if(mine_gfx_video_same_device(device,view.device)==MINE_GFX_OK) {
        // Vulkan plane views retain the decode allocation's full dimensions.
        // Normalize texture coordinates against the guest's visible extent.
        if (uint32_t(frame->layoutWidth)!=view.width || uint32_t(frame->layoutHeight)!=view.height) {
            if (!frame->visibleMetalPlanes[0]) {
                mine_gfx_target *planes[2]{};
                if (int status=mine_gfx_video_copy_visible_planes(device,&view,planes,diag,cap)) return status;
                for (unsigned i=0;i<2;++i) frame->visibleMetalPlanes[i].reset(planes[i]);
            }
            return mine_gfx_video_retain_plane(frame->visibleMetalPlanes[plane].get(),out,diag,cap);
        }
        return mine_gfx_video_plane_import(device,&view,plane,out,diag,cap);
    }
    // A consumer on another Vulkan device samples a re-export of the decode
    // image's own memory. Same-device consumers never take this path.
    if(std::getenv("MINE_TRACE_CGL_FALLBACK"))
        std::fprintf(stderr,"mine: decode plane cross-device export frame device=%p consumer=%p\n",
            (void*)view.device,(void*)device);
    mine_gfx_video_image_export published{};
    int status=MINE_GFX_UNSUPPORTED;
    if(frame->vulkanDevice && !mine_gfx_video_export_image(frame->vulkanDevice.get(),&view,&published,diag,cap))
        status=mine_gfx_video_image_import(device,&published,plane,&frame,retain,release,out,diag,cap);
    if(published.fd>=0)close(published.fd);
    if(published.acquire_sync_fd>=0)close(published.acquire_sync_fd);
    if(!status)return MINE_GFX_OK;
    if(diag&&cap&&!diag[0])std::snprintf(diag,cap,"decode image is not exportable on this physical device; refusing a hidden copy");
    return status;
}
uintptr_t decode_symbol(const std::string &name) {
    if(name=="_mine_host_decode_create_gl")return reinterpret_cast<uintptr_t>(&create_gl);
    if(name=="_mine_host_decode_create")return reinterpret_cast<uintptr_t>(&create);
    if(name=="_mine_host_decode_create_metal")return reinterpret_cast<uintptr_t>(&create_metal);
    if(name=="_mine_host_decode_create_video")return reinterpret_cast<uintptr_t>(&create_video);
    if(name=="_mine_host_decode_send")return reinterpret_cast<uintptr_t>(&send);
    if(name=="_mine_host_decode_receive")return reinterpret_cast<uintptr_t>(&receive);
    if(name=="_mine_host_decode_cpu_maps")return reinterpret_cast<uintptr_t>(&decode_cpu_maps);
    if(name=="_mine_host_decode_receive_surface")return reinterpret_cast<uintptr_t>(&receive_surface);
    if(name=="_mine_host_decode_image_copy_packed")return reinterpret_cast<uintptr_t>(&copy_packed);
    if(name=="_mine_host_decode_image_info")return reinterpret_cast<uintptr_t>(&image_info);
    if(name=="_mine_host_decode_image_map")return reinterpret_cast<uintptr_t>(&image_map);
    if(name=="_mine_host_decode_image_hardware")return reinterpret_cast<uintptr_t>(&image_hardware);
    if(name=="_mine_host_decode_transfer_stats")return reinterpret_cast<uintptr_t>(&transfer_stats);
    if(name=="_mine_host_decode_drain")return reinterpret_cast<uintptr_t>(&drain);
    if(name=="_mine_host_decode_output_pending")return reinterpret_cast<uintptr_t>(&output_pending);
    if(name=="_mine_host_decode_flush")return reinterpret_cast<uintptr_t>(&flush);
    if(name=="_mine_host_decode_destroy")return reinterpret_cast<uintptr_t>(&destroy);
    if(name=="_mine_host_decode_image_release")return reinterpret_cast<uintptr_t>(&image_release);
    if(name=="_mine_host_decode_supported")return reinterpret_cast<uintptr_t>(&supported);
    return 0;
}
} // namespace mine
