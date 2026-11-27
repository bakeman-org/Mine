// SPDX-License-Identifier: MIT
// Hardware AVC and HEVC, and software ProRes, through the locked LGPL FFmpeg ABI.
#include "../../sdk/include/mine/encode_abi.h"
#include "../../sdk/include/mine/prores_abi.h"
#include "../../sdk/include/mine/video_pixel_formats.h"
#include "decode_encode.hpp"
#include "decode_devices.hpp"
#include "encode_bitstream.hpp"
#include "encode_cuda.hpp"
#include "encode_uyvy.hpp"
#include "hdr10.hpp"
#include "metal_surface_interop.hpp"
#include "prores_encode.hpp"
extern "C" {
#include <ffnvcodec/nvEncodeAPI.h>
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_vaapi.h>
#include <libavutil/opt.h>
#include <libswscale/swscale.h>
#include <va/va_drmcommon.h>
#include <va/va_vpp.h>
}
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <drm_fourcc.h>
#include <linux/dma-buf.h>
#include <sys/ioctl.h>
#include <memory>
#include <mine_gfx.h>
#include <mutex>
#include <new>
#include <poll.h>
#include <string>
#include <unordered_map>
#include <unistd.h>

namespace mine { namespace {
constexpr uint32_t bgra=0x42475241;
static_assert(MINE_ENCODE_HEVC_MAIN==AV_PROFILE_HEVC_MAIN && MINE_ENCODE_HEVC_MAIN10==AV_PROFILE_HEVC_MAIN_10);
static_assert(MINE_ENCODE_CONFIG_PRE_SLICE==104 && MINE_ENCODE_CONFIG_PRE_HDR10==112);
bool isP010(uint32_t pixelFormat) {
    return pixelFormat==MINE_VIDEO_P010_VIDEO_RANGE || pixelFormat==MINE_VIDEO_P010_FULL_RANGE;
}
AVPixelFormat encoderSurfaceFormat(const mine_encode_config &config) {
    return config.codec==MINE_ENCODE_HVC1 && config.profile==MINE_ENCODE_HEVC_MAIN10 ?
        AV_PIX_FMT_P010LE : AV_PIX_FMT_NV12;
}
struct PacketRelease {
    void operator()(AVPacket *packet) const { av_packet_free(&packet); }
};
using Packet = std::unique_ptr<AVPacket,PacketRelease>;
struct EncodedPacket {
    std::vector<uint8_t> data;
    std::shared_ptr<const std::vector<uint8_t>> configuration;
    Packet prores;
};
std::mutex packetsMutex;
std::unordered_map<uintptr_t,std::unique_ptr<EncodedPacket>> packets;
uintptr_t nextPacket=1;
struct EncoderProviders { const AVCodec *vaapi=nullptr,*nvenc=nullptr; };
EncoderProviders avcProviders, hevcProviders;
uint32_t providerMask=0;
std::once_flag providerOnce;
uint32_t register_encoders() {
    std::call_once(providerOnce,[] {
        avcProviders={avcodec_find_encoder_by_name("h264_vaapi"),avcodec_find_encoder_by_name("h264_nvenc")};
        hevcProviders={avcodec_find_encoder_by_name("hevc_vaapi"),avcodec_find_encoder_by_name("hevc_nvenc")};
        if(avcProviders.vaapi)providerMask|=MINE_ENCODE_BACKEND_VAAPI;
        if(avcProviders.nvenc)providerMask|=MINE_ENCODE_BACKEND_NVENC;
        if(hevcProviders.vaapi)providerMask|=MINE_ENCODE_HEVC_VAAPI;
        if(hevcProviders.nvenc)providerMask|=MINE_ENCODE_HEVC_NVENC;
        if(avcodec_find_encoder_by_name("prores_ks"))providerMask|=MINE_ENCODE_PRORES_SOFTWARE;
    });
    return providerMask;
}
#include "encode_surface.inc"

struct Encoder {
    mine_encode_config config{};
    AVCodecContext *codec=nullptr;
    AVBufferRef *device=nullptr,*frames=nullptr;
    std::string vaPath;
    SwsContext *converter=nullptr;
    void *vulkanConversion=nullptr;
    VASurfaceEncoder vaSurface;
    CUDASurfaceEncoder cudaSurface;
    std::mutex mutex;
    mine_encode_state state{};
    std::unique_ptr<ProResEncoder> prores;
    Packet proresPending;
    mine_encode_packet proresTiming{};
    Encoder(){state.size=sizeof(state);}
    bool eof=false;
    uint64_t segmentFrames=0;
    std::shared_ptr<const std::vector<uint8_t>> packetConfiguration;
    void close() {
        avcodec_free_context(&codec);av_buffer_unref(&frames);av_buffer_unref(&device);
        vaPath.clear();
        sws_freeContext(converter);converter=nullptr;packetConfiguration.reset();eof=false;segmentFrames=0;
        state.opened=state.draining=0;
    }
    ~Encoder(){close();decode_composite_close(vulkanConversion);}
};
bool licensed_build() {
    const char *c=avcodec_configuration();
    return std::strstr(avcodec_license(),"LGPL")&&!std::strstr(c,"--enable-gpl")&&
        !std::strstr(c,"--enable-nonfree")&&!std::strstr(c,"--enable-version3");
}
bool valid_config(const mine_encode_config *c) {
    const int prores=mine_prores_profile(c->codec);
    if(prores>=0) {
        const uint32_t format=c->pixel_format;
        const bool pixels=format==MINE_VIDEO_BGRA || (prores>=4?format==MINE_VIDEO_AYUV16_VIDEO_RANGE:
            format==MINE_VIDEO_P210_VIDEO_RANGE || format==MINE_VIDEO_V216_VIDEO_RANGE);
        return c->size==sizeof(*c) && pixels && c->profile==uint32_t(prores) && c->width &&
            c->height && c->width<=16384 && c->height<=16384 && (prores>=4 || !(c->width&1)) &&
            c->fps_num && c->fps_den && c->fps_num<=INT32_MAX && c->fps_den<=INT32_MAX &&
            !c->preferred_backend && !c->color_range && c->color_primaries<=255 &&
            c->color_transfer<=255 && c->color_matrix<=255 && !c->hdr10.flags &&
            c->gop==1 && !c->bframes && !c->level && !c->bitrate && !c->max_rate &&
            !c->buffer_bits && !c->max_h264_slice_bytes && !c->flags &&
            c->quality_qp==UINT32_MAX && c->entropy==UINT32_MAX &&
            c->par_num && c->par_den && c->par_num<=INT32_MAX && c->par_den<=INT32_MAX;
    }
    const bool validProfile = c->codec==MINE_ENCODE_AVC1 ?
        ((c->profile==66||c->profile==77||c->profile==100)&&c->level<=62&&
         !(c->profile==66&&(c->bframes||c->entropy==1))&&(c->entropy==UINT32_MAX||c->entropy<=1)) :
        (c->codec==MINE_ENCODE_HVC1 && (c->profile==MINE_ENCODE_HEVC_MAIN || c->profile==MINE_ENCODE_HEVC_MAIN10) &&
         !c->level && c->entropy==UINT32_MAX && !c->max_h264_slice_bytes);
    if (!mine_hdr10_valid(&c->hdr10) || (c->hdr10.flags &&
        (c->codec!=MINE_ENCODE_HVC1 || c->profile!=MINE_ENCODE_HEVC_MAIN10)))return false;
    return c->size==sizeof(*c)&&validProfile&&c->width&&c->height&&
        c->width<=16384&&c->height<=16384&&!(c->width&1)&&!(c->height&1)&&
        (c->pixel_format==MINE_VIDEO_NV12_VIDEO_RANGE||c->pixel_format==MINE_VIDEO_NV12_FULL_RANGE||c->pixel_format==bgra||
         (c->pixel_format==MINE_VIDEO_UYVY&&c->codec==MINE_ENCODE_AVC1)||
         (isP010(c->pixel_format)&&encoderSurfaceFormat(*c)==AV_PIX_FMT_P010LE))&&
        !(c->flags&~uint32_t(MINE_ENCODE_REALTIME|MINE_ENCODE_PREFER_SPEED))&&
        c->gop&&c->gop<=INT32_MAX&&c->bframes<=2&&
        (c->quality_qp==UINT32_MAX||c->quality_qp<=51)&&
        c->bitrate<=INT64_MAX&&c->max_rate<=INT64_MAX&&c->buffer_bits<=INT32_MAX&&
        c->fps_num&&c->fps_den&&c->fps_num<=INT32_MAX&&c->fps_den<=INT32_MAX&&
        c->preferred_backend<=MINE_ENCODE_BACKEND_NVENC&&c->par_num&&c->par_den&&
        c->par_num<=INT32_MAX&&c->par_den<=INT32_MAX&&c->max_h264_slice_bytes<=INT32_MAX;
}
int create(const mine_encode_config *config,uintptr_t *out) {
    if(!out)return MINE_ENCODE_INVALID;
    *out=0;
    if (!config || (config->size != sizeof(*config) && config->size != MINE_ENCODE_CONFIG_PRE_SLICE &&
                    config->size != MINE_ENCODE_CONFIG_PRE_HDR10))
        return MINE_ENCODE_INVALID;
    mine_encode_config normalized{};
    std::memcpy(&normalized, config, config->size);
    normalized.size = sizeof(normalized);
    config = &normalized;
    if(!valid_config(config))return MINE_ENCODE_INVALID;
    const uint32_t supported = mine_prores_profile(config->codec)>=0 ? MINE_ENCODE_PRORES_SOFTWARE :
        config->codec==MINE_ENCODE_HVC1 ?
        MINE_ENCODE_HEVC_VAAPI|MINE_ENCODE_HEVC_NVENC : MINE_ENCODE_BACKEND_VAAPI|MINE_ENCODE_BACKEND_NVENC;
    if(!licensed_build()||!(register_encoders()&supported))
        return MINE_ENCODE_UNAVAILABLE;
    auto e=std::unique_ptr<Encoder>(new(std::nothrow)Encoder);
    if(!e)return MINE_ENCODE_FAILED;
    e->config=*config;*out=reinterpret_cast<uintptr_t>(e.release());return 0;
}
int prores_status(int result) {
    if(!result)return MINE_ENCODE_OK;
    if(result==MINE_EXPORT_UNSUPPORTED)return MINE_ENCODE_UNSUPPORTED;
    return result==MINE_EXPORT_INVALID?MINE_ENCODE_INVALID:MINE_ENCODE_FAILED;
}
int prepareProRes(Encoder &e) {
    if(e.prores)return MINE_ENCODE_OK;
    const auto &c=e.config;
    auto encoder=std::unique_ptr<ProResEncoder>(new(std::nothrow)ProResEncoder);
    if(!encoder)return MINE_ENCODE_FAILED;
    mine_asset_writer_video video{};
    video.width=c.width;video.height=c.height;
    video.frame_rate_numerator=c.fps_num;video.frame_rate_denominator=c.fps_den;
    const uint32_t color=c.color_primaries | (c.color_transfer<<8) | (c.color_matrix<<16) |
        (uint32_t(AVCOL_RANGE_MPEG)<<24);
    int status=prores_status(encoder->open(video,mine_prores_profile(c.codec),color));
    if(status)return status;
    e.state.backend=MINE_ENCODE_BACKEND_PRORES;
    e.state.opened=1;
    e.prores=std::move(encoder);
    return MINE_ENCODE_OK;
}
int sendProRes(Encoder &e,const mine_encode_input &in) {
    if(in.gpu_frame || (in.flags&~uint32_t(MINE_ENCODE_FORCE_KEY)))return MINE_ENCODE_UNSUPPORTED;
    if(e.proresPending)return MINE_ENCODE_AGAIN;
    int status=prepareProRes(e);
    if(status)return status;
    Packet packet(av_packet_alloc());
    if(!packet)return MINE_ENCODE_FAILED;
    status=prores_status(e.prores->encode(in.planes[0],in.strides[0],in.planes[1],in.strides[1],e.config.pixel_format,packet.get()));
    if(status)return status;
    e.proresTiming={};
    e.proresTiming.pts=e.proresTiming.dts=in.pts;
    e.proresTiming.duration=in.duration>0?in.duration:0;
    e.proresTiming.token=in.token;
    e.proresTiming.flags=MINE_ENCODE_PACKET_KEY;
    e.proresPending=std::move(packet);
    ++e.state.accepted;
    ++e.state.cpu_frames;
    return MINE_ENCODE_OK;
}
void publishPacket(std::unique_ptr<EncodedPacket> packet,mine_encode_packet &result) {
    std::lock_guard guard(packetsMutex);
    result.handle=nextPacket++;
    packets.emplace(result.handle,std::move(packet));
}
int receiveProRes(Encoder &e,mine_encode_packet &out) {
    if(!e.proresPending)return MINE_ENCODE_AGAIN;
    try {
        auto encoded=std::make_unique<EncodedPacket>();
        encoded->prores=std::move(e.proresPending);
        mine_encode_packet result=e.proresTiming;
        result.data=encoded->prores->data;
        result.size=uint32_t(encoded->prores->size);
        publishPacket(std::move(encoded),result);
        out=result;
        ++e.state.packets;
        return MINE_ENCODE_OK;
    } catch(const std::bad_alloc &) { return MINE_ENCODE_FAILED; }
}
bool configure_hdr10(AVCodecContext *codec,const mine_hdr10_metadata &hdr) {
    if(hdr.flags&MINE_HDR10_MASTERING) {
        auto *side=av_frame_side_data_new(&codec->decoded_side_data,&codec->nb_decoded_side_data,
            AV_FRAME_DATA_MASTERING_DISPLAY_METADATA,sizeof(AVMasteringDisplayMetadata),0);
        if(!side)return false;
        *reinterpret_cast<AVMasteringDisplayMetadata *>(side->data)=hdr10::mastering(hdr);
    }
    if(hdr.flags&MINE_HDR10_CONTENT_LIGHT) {
        auto *side=av_frame_side_data_new(&codec->decoded_side_data,&codec->nb_decoded_side_data,
            AV_FRAME_DATA_CONTENT_LIGHT_LEVEL,sizeof(AVContentLightMetadata),0);
        if(!side)return false;
        *reinterpret_cast<AVContentLightMetadata *>(side->data)=hdr10::light(hdr);
    }
    return true;
}
int open_backend(Encoder &e,uint32_t backend,const char *deviceName,AVFrame *reference) {
    register_encoders();
    const bool hevc=e.config.codec==MINE_ENCODE_HVC1;
    const auto &providers=hevc?hevcProviders:avcProviders;
    const AVCodec *implementation=backend==MINE_ENCODE_BACKEND_VAAPI?providers.vaapi:providers.nvenc;
    if(!implementation)return MINE_ENCODE_UNAVAILABLE;
    if (e.config.max_h264_slice_bytes && backend != MINE_ENCODE_BACKEND_NVENC)
        return MINE_ENCODE_UNSUPPORTED;
    e.close();const auto &c=e.config;
    const AVPixelFormat surfaceFormat=encoderSurfaceFormat(c);
    if(backend==MINE_ENCODE_BACKEND_VAAPI) {
        if(reference) {
            if(reference->format!=AV_PIX_FMT_VAAPI||!reference->hw_frames_ctx)return MINE_ENCODE_UNSUPPORTED;
            auto *context=reinterpret_cast<AVHWFramesContext *>(reference->hw_frames_ctx->data);
            if(context->sw_format!=surfaceFormat)return MINE_ENCODE_UNSUPPORTED;
            e.frames=av_buffer_ref(reference->hw_frames_ctx);e.device=av_buffer_ref(context->device_ref);
        } else {
            if(av_hwdevice_ctx_create(&e.device,AV_HWDEVICE_TYPE_VAAPI,deviceName,nullptr,0)<0)return MINE_ENCODE_UNAVAILABLE;
            e.frames=av_hwframe_ctx_alloc(e.device);
            if(e.frames) {
                auto *context=reinterpret_cast<AVHWFramesContext *>(e.frames->data);
                context->format=AV_PIX_FMT_VAAPI;context->sw_format=surfaceFormat;
                context->width=int(c.width);context->height=int(c.height);context->initial_pool_size=8+int(c.bframes);
                if(av_hwframe_ctx_init(e.frames)<0){e.close();return MINE_ENCODE_UNAVAILABLE;}
            }
        }
        if(!e.frames||!e.device){e.close();return MINE_ENCODE_FAILED;}
    }else if(reference) {
        if(reference->format!=AV_PIX_FMT_CUDA || !reference->hw_frames_ctx)return MINE_ENCODE_UNSUPPORTED;
        auto *context=reinterpret_cast<AVHWFramesContext *>(reference->hw_frames_ctx->data);
        if(context->sw_format!=surfaceFormat)return MINE_ENCODE_UNSUPPORTED;
        e.frames=av_buffer_ref(reference->hw_frames_ctx);e.device=av_buffer_ref(context->device_ref);
        if(!e.frames || !e.device){e.close();return MINE_ENCODE_FAILED;}
    }
    e.codec=avcodec_alloc_context3(implementation);
    if(!e.codec){e.close();return MINE_ENCODE_FAILED;}
    auto *ctx=e.codec;
    ctx->width=int(c.width);ctx->height=int(c.height);
    const AVPixelFormat cpuFormat=c.pixel_format==bgra && surfaceFormat==AV_PIX_FMT_NV12 ? AV_PIX_FMT_BGRA : surfaceFormat;
    ctx->pix_fmt=backend==MINE_ENCODE_BACKEND_VAAPI?AV_PIX_FMT_VAAPI:reference?AV_PIX_FMT_CUDA:cpuFormat;
    ctx->time_base={1,1000000};ctx->framerate={int(c.fps_num),int(c.fps_den)};
    ctx->sample_aspect_ratio={int(c.par_num),int(c.par_den)};
    ctx->gop_size=int(c.gop);ctx->max_b_frames=int(c.bframes);
    ctx->profile=int(c.profile);ctx->level=c.level?int(c.level):AV_LEVEL_UNKNOWN;
    ctx->bit_rate=int64_t(c.bitrate);ctx->rc_max_rate=int64_t(c.max_rate);ctx->rc_buffer_size=int(c.buffer_bits);
    ctx->color_primaries=static_cast<AVColorPrimaries>(c.color_primaries);
    ctx->color_trc=static_cast<AVColorTransferCharacteristic>(c.color_transfer);
    ctx->colorspace=static_cast<AVColorSpace>(c.color_matrix);
    ctx->color_range=c.color_range?AVCOL_RANGE_JPEG:AVCOL_RANGE_MPEG;
    if(!configure_hdr10(ctx,c.hdr10)){e.close();return MINE_ENCODE_FAILED;}
    ctx->flags|=AV_CODEC_FLAG_GLOBAL_HEADER|AV_CODEC_FLAG_COPY_OPAQUE;
    ctx->thread_count=1;
    if(e.frames)ctx->hw_frames_ctx=av_buffer_ref(e.frames);
    if(e.device)ctx->hw_device_ctx=av_buffer_ref(e.device);
    if((e.frames&&!ctx->hw_frames_ctx)||(e.device&&!ctx->hw_device_ctx)){e.close();return MINE_ENCODE_FAILED;}
    AVDictionary *options=nullptr;
    if(!c.bitrate)av_dict_set_int(&options,"qp",c.quality_qp==UINT32_MAX?26:c.quality_qp,0);
    if(c.entropy!=UINT32_MAX)av_dict_set(&options,"coder",c.entropy?"cabac":"cavlc",0);
    if(backend==MINE_ENCODE_BACKEND_NVENC) {
        if(hevc && surfaceFormat==AV_PIX_FMT_P010LE)av_dict_set(&options,"profile","main10",0);
        if (c.max_h264_slice_bytes)
            av_dict_set_int(&options,"max_slice_size",c.max_h264_slice_bytes,0);
        av_dict_set(&options,"preset",(c.flags&(MINE_ENCODE_REALTIME|MINE_ENCODE_PREFER_SPEED))?"p3":"p5",0);
        if(c.flags&MINE_ENCODE_REALTIME)av_dict_set(&options,"tune","ll",0);
        av_dict_set(&options,"forced-idr","1",0);av_dict_set(&options,"rc-lookahead","0",0);
        av_dict_set_int(&options,"delay",c.bframes?c.bframes+1:0,0);
        if(const char *gpu=std::getenv("MINE_NVENC_DEVICE");gpu&&*gpu) {
            uint32_t index=0;
            if(!decode_devices::number(gpu,index)||index>255){av_dict_free(&options);e.close();return MINE_ENCODE_INVALID;}
            av_dict_set_int(&options,"gpu",index,0);
        }
    } else if (c.flags&MINE_ENCODE_PREFER_SPEED) {
        auto *hardware=reinterpret_cast<AVHWDeviceContext *>(e.device->data);
        auto *vaapi=static_cast<AVVAAPIDeviceContext *>(hardware->hwctx);
        VAProfile profile=hevc?(surfaceFormat==AV_PIX_FMT_P010LE?VAProfileHEVCMain10:VAProfileHEVCMain):c.profile==66?VAProfileH264ConstrainedBaseline:
                          c.profile==77?VAProfileH264Main:VAProfileH264High;
        VAConfigAttrib quality{VAConfigAttribEncQualityRange,VA_ATTRIB_NOT_SUPPORTED};
        if(vaGetConfigAttributes(vaapi->display,profile,VAEntrypointEncSlice,&quality,1)==VA_STATUS_SUCCESS &&
           quality.value!=VA_ATTRIB_NOT_SUPPORTED && quality.value>0 && quality.value<=INT32_MAX)
            ctx->compression_level=static_cast<int>(quality.value);
    }
    int result=avcodec_open2(ctx,implementation,&options);
    bool unused=av_dict_count(options)!=0;av_dict_free(&options);
    if(result<0||unused){e.close();return result==AVERROR(ENOMEM)?MINE_ENCODE_FAILED:MINE_ENCODE_UNAVAILABLE;}
    if(backend==MINE_ENCODE_BACKEND_VAAPI&&deviceName)e.vaPath=deviceName;
    e.state.backend=backend;e.state.opened=1;
    return 0;
}
bool disabled_hardware() {
    const char *name=std::getenv("MINE_VIDEO_ENCODER");return name&&std::strcmp(name,"none")==0;
}
int requested_backend(const mine_encode_config &config,uint32_t &wanted) {
    wanted=config.preferred_backend;
    if(const char *name=std::getenv("MINE_VIDEO_ENCODER");name&&*name) {
        if(!std::strcmp(name,"vaapi"))wanted=MINE_ENCODE_BACKEND_VAAPI;
        else if(!std::strcmp(name,"nvenc"))wanted=MINE_ENCODE_BACKEND_NVENC;
        else return MINE_ENCODE_INVALID;
    }
    return MINE_ENCODE_OK;
}
int open(Encoder &e,AVFrame *reference=nullptr) {
    if(disabled_hardware())return MINE_ENCODE_UNAVAILABLE;
    uint32_t wanted=0;
    if(int result=requested_backend(e.config,wanted))return result;
    uint32_t vendor=0;
    if(const char *s=std::getenv("MINE_METAL_DEVICE_VENDOR");s&&*s)
        if(!decode_devices::vendor_number(s,vendor))return MINE_ENCODE_INVALID;
    if(reference) {
        uint32_t backend=reference->format==AV_PIX_FMT_CUDA?MINE_ENCODE_BACKEND_NVENC:MINE_ENCODE_BACKEND_VAAPI;
        if(wanted && wanted!=backend)return MINE_ENCODE_UNSUPPORTED;
        return open_backend(e,backend,nullptr,reference);
    }
    if(wanted!=MINE_ENCODE_BACKEND_NVENC) {
        for(const auto &device:decode_encoder_devices()) {
            int result=open_backend(e,MINE_ENCODE_BACKEND_VAAPI,device.c_str(),nullptr);
            if(!result)return 0;
            if(result==MINE_ENCODE_FAILED)return result;
        }
        if(wanted==MINE_ENCODE_BACKEND_VAAPI)return MINE_ENCODE_UNAVAILABLE;
    }
    if(vendor&&vendor!=0x10de)return MINE_ENCODE_UNAVAILABLE;
    return open_backend(e,MINE_ENCODE_BACKEND_NVENC,nullptr,nullptr);
}
int metal_frame(Encoder &e,uint64_t handle,AVFrame **out) {
    uint32_t wanted=0;
    if(int result=requested_backend(e.config,wanted))return result;
    if(e.segmentFrames) {
        if(e.codec->pix_fmt!=AV_PIX_FMT_VAAPI&&e.codec->pix_fmt!=AV_PIX_FMT_CUDA)
            return MINE_ENCODE_UNSUPPORTED;
        wanted=e.state.backend;
    }
    mine_gfx_interop_info identity{sizeof(identity),0,0,0};
    auto source=metal_surface_command(handle,&identity);
    if(!source)return MINE_ENCODE_UNSUPPORTED;
    try {
        if(wanted!=MINE_ENCODE_BACKEND_NVENC) {
            AVBufferRef *existing=e.segmentFrames?e.frames:nullptr;
            const int status=e.vaSurface.prepare(source,identity,e.config,existing,e.vaPath,out);
            if(status!=MINE_ENCODE_UNSUPPORTED||wanted==MINE_ENCODE_BACKEND_VAAPI)
                return status;
        }
        return e.cudaSurface.prepare(source.get(),e.config,out);
    } catch(const std::bad_alloc &) {return MINE_ENCODE_FAILED;}
}
int shared_host_frame(Encoder &e,const mine_encode_input &input,AVFrame **out) {
    uint32_t wanted=0;
    if(int result=requested_backend(e.config,wanted))return result;
    if(e.segmentFrames) {
        if(e.codec->pix_fmt!=AV_PIX_FMT_VAAPI&&e.codec->pix_fmt!=AV_PIX_FMT_CUDA)
            return MINE_ENCODE_UNSUPPORTED;
        wanted=e.state.backend;
    } else if(!wanted) {
        uint32_t vendor=0;
        if(const char *value=std::getenv("MINE_METAL_DEVICE_VENDOR");value&&*value&&
           !decode_devices::vendor_number(value,vendor))
            return MINE_ENCODE_INVALID;
        if(vendor==0x10de)wanted=MINE_ENCODE_BACKEND_NVENC;
        else if(vendor)wanted=MINE_ENCODE_BACKEND_VAAPI;
    }
    try {
        if(wanted!=MINE_ENCODE_BACKEND_NVENC) {
            if(e.segmentFrames)
                return e.vaSurface.prepareHost(input,e.config,e.frames,e.vaPath,out);
            for(const auto &path:decode_encoder_devices()) {
                int status=e.vaSurface.prepareHost(input,e.config,nullptr,path,out);
                if(status!=MINE_ENCODE_UNSUPPORTED)return status;
            }
            if(wanted==MINE_ENCODE_BACKEND_VAAPI)return MINE_ENCODE_UNSUPPORTED;
        }
        return e.cudaSurface.prepareHost(input,e.config,out);
    } catch(const std::bad_alloc &) {return MINE_ENCODE_FAILED;}
}
int prepare(uintptr_t handle) {
    auto *e=reinterpret_cast<Encoder *>(handle);if(!e)return MINE_ENCODE_INVALID;
    std::lock_guard lock(e->mutex);
    if(mine_prores_profile(e->config.codec)>=0)return prepareProRes(*e);
    return e->codec?0:open(*e);
}
int cpu_frame(Encoder &e,const mine_encode_input &input,AVFrame **out) {
    const auto &c=e.config;
    const bool rgb=c.pixel_format==bgra;
    const bool uyvy=c.pixel_format==MINE_VIDEO_UYVY;
    const bool tenBit=isP010(c.pixel_format);
    const uint32_t rowBytes=c.width*(rgb?4:(tenBit||uyvy)?2:1);
    if(!input.planes[0]||input.strides[0]<rowBytes||input.strides[0]>INT32_MAX||
       (!rgb&&!uyvy&&(!input.planes[1]||input.strides[1]<rowBytes||input.strides[1]>INT32_MAX)))return MINE_ENCODE_INVALID;
    const bool hardwareInput=e.codec->pix_fmt==AV_PIX_FMT_VAAPI || e.codec->pix_fmt==AV_PIX_FMT_CUDA;
    const AVPixelFormat source=rgb?AV_PIX_FMT_BGRA:tenBit?AV_PIX_FMT_P010LE:AV_PIX_FMT_NV12;
    const AVPixelFormat destination=hardwareInput?encoderSurfaceFormat(c):e.codec->pix_fmt;
    AVFrame *cpu=av_frame_alloc();if(!cpu)return MINE_ENCODE_FAILED;
    cpu->width=int(c.width);cpu->height=int(c.height);
    cpu->format=destination;
    int result=av_frame_get_buffer(cpu,64);
    if(result>=0&&uyvy) {
        packUyvyToNv12(input.planes[0],input.strides[0],cpu->data[0],cpu->linesize[0],
                      cpu->data[1],cpu->linesize[1],c.width,c.height);
        e.state.conversions++;
    } else if(result>=0&&source!=destination) {
        e.converter=sws_getCachedContext(e.converter,int(c.width),int(c.height),source,
            int(c.width),int(c.height),destination,SWS_BILINEAR,nullptr,nullptr,nullptr);
        if(!e.converter)result=AVERROR(ENOMEM);
        else {
            const int *coeff=sws_getCoefficients(c.color_matrix==1?SWS_CS_ITU709:
                c.color_matrix==7?SWS_CS_SMPTE240M:c.color_matrix==9?SWS_CS_BT2020:SWS_CS_ITU601);
            result=sws_setColorspaceDetails(e.converter,coeff,rgb?1:int(c.color_range),coeff,int(c.color_range),0,1<<16,1<<16);
            if(result>=0){const uint8_t *planes[4]={input.planes[0],rgb?nullptr:input.planes[1],nullptr,nullptr};
                int lines[4]={int(input.strides[0]),rgb?0:int(input.strides[1]),0,0};
                result=sws_scale(e.converter,planes,lines,0,int(c.height),cpu->data,cpu->linesize);
                if(result==int(c.height)){result=0;e.state.conversions++;}else result=AVERROR(EIO);}
        }
    } else if(result>=0) {
        unsigned planes=rgb?1:2;
        for(unsigned n=0;n<planes;++n)for(uint32_t row=0;row<(n?c.height/2:c.height);++row)
            std::memcpy(cpu->data[n]+size_t(row)*cpu->linesize[n],input.planes[n]+size_t(row)*input.strides[n],rowBytes);
    }
    if(result<0){av_frame_free(&cpu);return MINE_ENCODE_FAILED;}
    e.state.cpu_frames++;
    if(hardwareInput) {
        AVFrame *hw=av_frame_alloc();
        if(!hw){av_frame_free(&cpu);return MINE_ENCODE_FAILED;}
        result=av_hwframe_get_buffer(e.frames,hw,0);
        if(result>=0)result=av_hwframe_transfer_data(hw,cpu,0);
        av_frame_free(&cpu);
        if(result<0){av_frame_free(&hw);return MINE_ENCODE_FAILED;}
        e.state.uploads++;*out=hw;
    } else *out=cpu;
    return 0;
}
int send(uintptr_t handle,const mine_encode_input *input) {
    auto *e=reinterpret_cast<Encoder *>(handle);
    constexpr uint32_t flags=MINE_ENCODE_FORCE_KEY|MINE_ENCODE_INPUT_METAL_SURFACE|MINE_ENCODE_INPUT_SHARED_HOST;
    if(!e||!input||!input->token||input->pts==INT64_MIN||(input->flags&~flags))
        return MINE_ENCODE_INVALID;
    const bool metalInput=input->flags&MINE_ENCODE_INPUT_METAL_SURFACE;
    const bool hostInput=input->flags&MINE_ENCODE_INPUT_SHARED_HOST;
    if(metalInput&&(!input->gpu_frame||e->config.pixel_format!=bgra))
        return MINE_ENCODE_INVALID;
    if(hostInput) {
        if(input->gpu_frame||e->config.pixel_format!=bgra||!input->planes[0]||
           input->strides[0]<e->config.width*4||input->strides[0]>INT32_MAX||
           uint64_t(input->strides[0])*e->config.height>input->allocation_size)
            return MINE_ENCODE_INVALID;
    } else if(input->allocation_size) return MINE_ENCODE_INVALID;
    std::lock_guard lock(e->mutex);
    if(mine_prores_profile(e->config.codec)>=0)return sendProRes(*e,*input);
    if(disabled_hardware())return MINE_ENCODE_UNAVAILABLE;
    if((metalInput||hostInput)&&encoderSurfaceFormat(e->config)==AV_PIX_FMT_P010LE)return MINE_ENCODE_UNSUPPORTED;
    if(e->state.draining&&!e->eof)return MINE_ENCODE_INVALID;
    if(e->eof)e->close();
    AVFrame *frame=nullptr;
    if(input->gpu_frame||hostInput) {
        int result=hostInput?shared_host_frame(*e,*input,&frame):
            metalInput?metal_frame(*e,input->gpu_frame,&frame):
            decode_reference_for_encode(input->gpu_frame,&frame,&e->vulkanConversion);
        if(result)return result==MINE_ENCODE_UNAVAILABLE?MINE_ENCODE_UNSUPPORTED:result;
        if(frame->width!=int(e->config.width)||frame->height!=int(e->config.height)) {av_frame_free(&frame);return MINE_ENCODE_INVALID;}
        auto *frames=reinterpret_cast<AVHWFramesContext *>(frame->hw_frames_ctx->data);
        auto *other=e->frames?reinterpret_cast<AVHWFramesContext *>(e->frames->data):nullptr;
        uint32_t backend=frame->format==AV_PIX_FMT_CUDA?MINE_ENCODE_BACKEND_NVENC:MINE_ENCODE_BACKEND_VAAPI;
        bool same=e->codec&&e->state.backend==backend&&other&&frames->sw_format==other->sw_format&&
            frames->device_ref->data==other->device_ref->data;
        if(!same) {
            if(e->segmentFrames){av_frame_free(&frame);return MINE_ENCODE_UNSUPPORTED;}
            if(hostInput&&backend==MINE_ENCODE_BACKEND_VAAPI) {
                const auto &path=e->vaSurface.path();
                result=open_backend(*e,backend,path.empty()?nullptr:path.c_str(),frame);
            } else result=open(*e,frame);
            if(result){av_frame_free(&frame);return result;}
        }
    } else {
        if(!e->codec){int result=open(*e);if(result)return result;}
        int result=cpu_frame(*e,*input,&frame);if(result)return result;
    }
    frame->pts=input->pts;frame->duration=input->duration>0?input->duration:0;
    frame->sample_aspect_ratio={int(e->config.par_num),int(e->config.par_den)};
    frame->color_primaries=static_cast<AVColorPrimaries>(e->config.color_primaries);
    frame->color_trc=static_cast<AVColorTransferCharacteristic>(e->config.color_transfer);
    frame->colorspace=static_cast<AVColorSpace>(e->config.color_matrix);
    frame->color_range=e->config.color_range?AVCOL_RANGE_JPEG:AVCOL_RANGE_MPEG;
    for(int i=0;i<e->codec->nb_decoded_side_data;++i) {
        if(av_frame_side_data_clone(&frame->side_data,&frame->nb_side_data,e->codec->decoded_side_data[i],
                                   AV_FRAME_SIDE_DATA_FLAG_UNIQUE)<0) {
            av_frame_free(&frame);
            return MINE_ENCODE_FAILED;
        }
    }
    if(input->flags&MINE_ENCODE_FORCE_KEY)frame->pict_type=AV_PICTURE_TYPE_I;
    av_buffer_unref(&frame->opaque_ref);frame->opaque_ref=av_buffer_alloc(sizeof(input->token));
    if(!frame->opaque_ref){av_frame_free(&frame);return MINE_ENCODE_FAILED;}
    std::memcpy(frame->opaque_ref->data,&input->token,sizeof(input->token));
    int result=avcodec_send_frame(e->codec,frame);av_frame_free(&frame);
    if(result==AVERROR(EAGAIN))return MINE_ENCODE_AGAIN;
    if(result<0)return MINE_ENCODE_FAILED;
    if(input->gpu_frame)e->state.gpu_frames++;
    if(hostInput)e->state.shared_host_frames++;
    if(metalInput||hostInput)e->state.conversions++;
    e->state.accepted++;e->segmentFrames++;return 0;
}
int receive(uintptr_t handle,mine_encode_packet *out) {
    auto *e=reinterpret_cast<Encoder *>(handle);if(!e||!out)return MINE_ENCODE_INVALID;*out={};
    std::lock_guard lock(e->mutex);
    if(mine_prores_profile(e->config.codec)>=0)return receiveProRes(*e,*out);
    if(!e->codec)return MINE_ENCODE_AGAIN;
    Packet packet(av_packet_alloc());
    if(!packet)return MINE_ENCODE_FAILED;
    int result=avcodec_receive_packet(e->codec,packet.get());
    if(result<0){if(result==AVERROR_EOF){e->eof=true;return MINE_ENCODE_END;}return result==AVERROR(EAGAIN)?MINE_ENCODE_AGAIN:MINE_ENCODE_FAILED;}
    try {
        auto encoded=std::make_unique<EncodedPacket>();
        const bool hevc=e->config.codec==MINE_ENCODE_HVC1;
        if(!packet->opaque_ref || packet->opaque_ref->size<sizeof(uint64_t) || packet->size<=0 ||
           !encode_bits::sample(packet->data,size_t(packet->size),encoded->data,hevc))return MINE_ENCODE_FAILED;
#if NVENCAPI_MAJOR_VERSION < 13
        // Older NVENC headers have no static HDR metadata fields. Emit the
        // matching HEVC prefix SEI on random-access packets after normalization.
        if(hevc && e->state.backend==MINE_ENCODE_BACKEND_NVENC && (packet->flags&AV_PKT_FLAG_KEY) &&
           !encode_bits::insert_hdr10(encoded->data,e->config.hdr10))return MINE_ENCODE_FAILED;
#endif
        if(!e->packetConfiguration) {
            auto configuration=std::make_shared<std::vector<uint8_t>>();
            const auto normalize=hevc?encode_bits::hevc_parameter_sets:encode_bits::avcc_config;
            if(e->codec->extradata_size<=0 ||
               !normalize(e->codec->extradata,size_t(e->codec->extradata_size),*configuration))return MINE_ENCODE_FAILED;
            e->packetConfiguration=std::move(configuration);
        }
        encoded->configuration=e->packetConfiguration;
        mine_encode_packet output{};
        output.data=encoded->data.data();output.avcc=encoded->configuration->data();
        output.size=uint32_t(encoded->data.size());output.avcc_size=uint32_t(encoded->configuration->size());
        output.pts=packet->pts;output.dts=packet->dts;output.duration=packet->duration;
        std::memcpy(&output.token,packet->opaque_ref->data,sizeof(output.token));
        if(packet->flags&AV_PKT_FLAG_KEY)output.flags|=MINE_ENCODE_PACKET_KEY;
        if(packet->flags&AV_PKT_FLAG_DISPOSABLE)output.flags|=MINE_ENCODE_PACKET_DISPOSABLE;
        publishPacket(std::move(encoded),output);
        *out=output;
    } catch(const std::bad_alloc &) {
        return MINE_ENCODE_FAILED;
    }
    e->state.packets++;return 0;
}
int complete(uintptr_t handle) {
    auto *e=reinterpret_cast<Encoder *>(handle);if(!e)return MINE_ENCODE_INVALID;
    std::lock_guard lock(e->mutex);
    if(!e->codec||e->eof||e->state.draining)return 0;
    int result=avcodec_send_frame(e->codec,nullptr);
    if(result==AVERROR(EAGAIN))return MINE_ENCODE_AGAIN;
    if(result<0&&result!=AVERROR_EOF)return MINE_ENCODE_FAILED;
    e->state.draining=1;return 0;
}
int query(uintptr_t handle,mine_encode_state *out) {
    auto *e=reinterpret_cast<Encoder *>(handle);if(!e||!out||out->size!=sizeof(*out))return MINE_ENCODE_INVALID;
    std::lock_guard lock(e->mutex);*out=e->state;return 0;
}
void destroy(uintptr_t handle){delete reinterpret_cast<Encoder *>(handle);}
void packet_release(uintptr_t handle){std::lock_guard lock(packetsMutex);packets.erase(handle);}
} // namespace
uintptr_t encode_symbol(const std::string &name) {
    if(name=="_mine_host_encode_register")return reinterpret_cast<uintptr_t>(&register_encoders);
    if(name=="_mine_host_encode_create")return reinterpret_cast<uintptr_t>(&create);
    if(name=="_mine_host_encode_prepare")return reinterpret_cast<uintptr_t>(&prepare);
    if(name=="_mine_host_encode_send")return reinterpret_cast<uintptr_t>(&send);
    if(name=="_mine_host_encode_receive")return reinterpret_cast<uintptr_t>(&receive);
    if(name=="_mine_host_encode_complete")return reinterpret_cast<uintptr_t>(&complete);
    if(name=="_mine_host_encode_query")return reinterpret_cast<uintptr_t>(&query);
    if(name=="_mine_host_encode_destroy")return reinterpret_cast<uintptr_t>(&destroy);
    if(name=="_mine_host_encode_packet_release")return reinterpret_cast<uintptr_t>(&packet_release);
    return 0;
}
} // namespace mine
