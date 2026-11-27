// SPDX-License-Identifier: MIT -- synchronous native ProRes encoding.
#pragma once
#include "../../sdk/include/mine/asset_export_abi.h"
#include "../../sdk/include/mine/video_pixel_formats.h"
#include <cerrno>
#include <climits>
#include <cstddef>
#include <cstring>
#include <memory>
#include <utility>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/intreadwrite.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>
}

namespace mine {
class ProResEncoder {
    struct Release {
        void operator()(AVCodecContext *value) const { avcodec_free_context(&value); }
        void operator()(AVFrame *value) const { av_frame_free(&value); }
        void operator()(SwsContext *value) const { sws_freeContext(value); }
    };
    std::unique_ptr<AVCodecContext, Release> codec_;
    std::unique_ptr<AVFrame, Release> frame_;
    std::unique_ptr<AVFrame, Release> bgra_;
    std::unique_ptr<SwsContext, Release> scaler_;

    int convertBGRA(const uint8_t *pixels,uint32_t stride) {
        const unsigned width=frame_->width,height=frame_->height;
        if(stride<width*4u || stride>INT_MAX)return MINE_EXPORT_INVALID;
        if(!scaler_) {
            std::unique_ptr<AVFrame,Release> input(av_frame_alloc());
            if(!input)return MINE_EXPORT_MEMORY;
            input->width=width;
            input->height=height;
            input->format=AV_PIX_FMT_BGRA;
            if(av_frame_get_buffer(input.get(),64)<0)return MINE_EXPORT_MEMORY;
            std::unique_ptr<SwsContext,Release> scaler(sws_getContext(
                width,height,AV_PIX_FMT_BGRA,width,height,static_cast<AVPixelFormat>(frame_->format),
                SWS_BILINEAR,nullptr,nullptr,nullptr));
            if(!scaler)return MINE_EXPORT_MEMORY;
            int matrix=SWS_CS_DEFAULT;
            switch(frame_->colorspace) {
            case AVCOL_SPC_BT709:matrix=SWS_CS_ITU709;break;
            case AVCOL_SPC_FCC:matrix=SWS_CS_FCC;break;
            case AVCOL_SPC_SMPTE240M:matrix=SWS_CS_SMPTE240M;break;
            case AVCOL_SPC_BT2020_NCL:matrix=SWS_CS_BT2020;break;
            default:break;
            }
            const int *coefficients=sws_getCoefficients(matrix);
            if(sws_setColorspaceDetails(scaler.get(),coefficients,1,coefficients,0,0,1<<16,1<<16)<0)
                return MINE_EXPORT_UNSUPPORTED;
            bgra_=std::move(input);
            scaler_=std::move(scaler);
        }
        // CoreVideo callers may leave no readable padding after the last row.
        const size_t bytes=width*4u;
        for(unsigned row=0;row<height;++row)
            std::memcpy(bgra_->data[0]+std::size_t(row)*bgra_->linesize[0],
                        pixels+std::size_t(row)*stride,bytes);
        if(sws_scale(scaler_.get(),bgra_->data,bgra_->linesize,0,height,frame_->data,frame_->linesize)!=static_cast<int>(height))
            return MINE_EXPORT_IO;
        if(frame_->data[3]) {
            for(unsigned row=0;row<height;++row) {
                const uint8_t *source=pixels+std::size_t(row)*stride;
                auto *alpha=frame_->data[3]+std::size_t(row)*frame_->linesize[3];
                for(unsigned x=0;x<width;++x)AV_WL16(alpha+2*x,source[4*x+3]*257u);
            }
        }
        return MINE_EXPORT_OK;
    }

    int pack4444(const uint8_t *pixels,uint32_t stride) {
        const unsigned width=frame_->width,height=frame_->height;
        if(stride<width*8u || stride>INT_MAX)return MINE_EXPORT_INVALID;
        for(unsigned row=0;row<height;++row) {
            const uint8_t *source=pixels+std::size_t(row)*stride;
            auto *alpha=frame_->data[3]+std::size_t(row)*frame_->linesize[3];
            auto *luma=frame_->data[0]+std::size_t(row)*frame_->linesize[0];
            auto *cb=frame_->data[1]+std::size_t(row)*frame_->linesize[1];
            auto *cr=frame_->data[2]+std::size_t(row)*frame_->linesize[2];
            for(unsigned x=0;x<width;++x) {
                AV_WL16(alpha+2*x,AV_RL16(source+8*x));
                // ProRes 4444 uses the top 12 bits of each video-range color word.
                AV_WL16(luma+2*x,AV_RL16(source+8*x+2)>>4);
                AV_WL16(cb+2*x,AV_RL16(source+8*x+4)>>4);
                AV_WL16(cr+2*x,AV_RL16(source+8*x+6)>>4);
            }
        }
        return MINE_EXPORT_OK;
    }

    int packV216(const uint8_t *pixels,uint32_t stride) {
        const unsigned width=frame_->width,height=frame_->height;
        if(stride<width*4u || stride>INT_MAX)return MINE_EXPORT_INVALID;
        for(unsigned row=0;row<height;++row) {
            const uint8_t *source=pixels+std::size_t(row)*stride;
            auto *y=frame_->data[0]+std::size_t(row)*frame_->linesize[0];
            auto *cb=frame_->data[1]+std::size_t(row)*frame_->linesize[1];
            auto *cr=frame_->data[2]+std::size_t(row)*frame_->linesize[2];
            for(unsigned pair=0;pair<width/2;++pair) {
                AV_WL16(cb+2*pair,AV_RL16(source+8*pair)>>6);
                AV_WL16(y+4*pair,AV_RL16(source+8*pair+2)>>6);
                AV_WL16(cr+2*pair,AV_RL16(source+8*pair+4)>>6);
                AV_WL16(y+4*pair+2,AV_RL16(source+8*pair+6)>>6);
            }
        }
        return MINE_EXPORT_OK;
    }

  public:
    int open(const mine_asset_writer_video &video, int profile, uint32_t color) {
        if (codec_ || profile < 0 || profile > 5 || !video.width || !video.height ||
            (profile<4 && (video.width & 1)) ||
            video.width > 16384 || video.height > 16384 || !video.frame_rate_numerator ||
            !video.frame_rate_denominator || video.frame_rate_numerator > INT_MAX ||
            video.frame_rate_denominator > INT_MAX)
            return MINE_EXPORT_INVALID;

        const auto primaries = static_cast<AVColorPrimaries>(color & 255);
        const auto transfer = static_cast<AVColorTransferCharacteristic>((color >> 8) & 255);
        const auto matrix = static_cast<AVColorSpace>((color >> 16) & 255);
        const uint32_t range = color >> 24;
        if (color && (range >= AVCOL_RANGE_NB || !av_color_primaries_name(primaries) ||
                      !av_color_transfer_name(transfer) || !av_color_space_name(matrix)))
            return MINE_EXPORT_INVALID;
        // ProRes input YUV and the codec both use video range.
        if (range == AVCOL_RANGE_JPEG) return MINE_EXPORT_UNSUPPORTED;

        const AVCodec *implementation = avcodec_find_encoder_by_name("prores_ks");
        if (!implementation) return MINE_EXPORT_UNSUPPORTED;
        std::unique_ptr<AVCodecContext, Release> codec(avcodec_alloc_context3(implementation));
        std::unique_ptr<AVFrame, Release> frame(av_frame_alloc());
        if (!codec || !frame) return MINE_EXPORT_MEMORY;
        codec->width = int(video.width);
        codec->height = int(video.height);
        const bool alpha=profile>=4;
        codec->pix_fmt = alpha?AV_PIX_FMT_YUVA444P12LE:AV_PIX_FMT_YUV422P10LE;
        codec->framerate = {int(video.frame_rate_numerator), int(video.frame_rate_denominator)};
        codec->time_base = {codec->framerate.den, codec->framerate.num};
        codec->thread_count = 1; // The caller needs one packet per submission, with no frame delay.
        codec->profile = profile;
        codec->color_range = AVCOL_RANGE_MPEG;
        if (color) {
            codec->color_primaries = primaries;
            codec->color_trc = transfer;
            codec->colorspace = matrix;
        }
        int status = av_opt_set_int(codec->priv_data, "profile", profile, 0);
        if (status >= 0 && alpha) status=av_opt_set_int(codec->priv_data,"mine_alpha16",1,0);
        if (status >= 0) status = avcodec_open2(codec.get(), implementation, nullptr);
        if (status < 0) return status == AVERROR(ENOMEM) ? MINE_EXPORT_MEMORY : MINE_EXPORT_UNSUPPORTED;

        frame->width = codec->width;
        frame->height = codec->height;
        frame->format = codec->pix_fmt;
        frame->color_primaries = codec->color_primaries;
        frame->color_trc = codec->color_trc;
        frame->colorspace = codec->colorspace;
        frame->color_range = codec->color_range;
        if (av_frame_get_buffer(frame.get(), 64) < 0) return MINE_EXPORT_MEMORY;
        codec_ = std::move(codec);
        frame_ = std::move(frame);
        return MINE_EXPORT_OK;
    }

    int encode(const uint8_t *y,uint32_t yStride,const uint8_t *uv,uint32_t uvStride,uint32_t format,AVPacket *packet) {
        if (!frame_ || !y || !packet) return MINE_EXPORT_INVALID;
        av_packet_unref(packet);
        if (av_frame_make_writable(frame_.get()) < 0) return MINE_EXPORT_MEMORY;
        if (format==MINE_VIDEO_BGRA) {
            int status=convertBGRA(y,yStride);
            return status?status:send(packet);
        }
        if (codec_->profile>=4) {
            if(format!=MINE_VIDEO_AYUV16_VIDEO_RANGE)return MINE_EXPORT_INVALID;
            int status=pack4444(y,yStride);
            return status?status:send(packet);
        }
        if (format==MINE_VIDEO_V216_VIDEO_RANGE) {
            int status=packV216(y,yStride);
            return status?status:send(packet);
        }
        if (!uv || format!=MINE_VIDEO_P210_VIDEO_RANGE)return MINE_EXPORT_INVALID;
        const unsigned width = frame_->width, height = frame_->height;
        const unsigned rowBytes = width * 2;
        if (yStride < rowBytes || uvStride < rowBytes || yStride > INT_MAX || uvStride > INT_MAX)
            return MINE_EXPORT_INVALID;
        for (unsigned row = 0; row < height; ++row) {
            auto *luma = frame_->data[0] + std::size_t(row) * frame_->linesize[0];
            auto *cb = frame_->data[1] + std::size_t(row) * frame_->linesize[1];
            auto *cr = frame_->data[2] + std::size_t(row) * frame_->linesize[2];
            const auto *sourceY = y + std::size_t(row) * yStride;
            const auto *sourceUV = uv + std::size_t(row) * uvStride;
            // CoreVideo x422 uses the top ten bits of each 16-bit word.
            // Chroma is interleaved CbCr with one pair per two pixels on every row.
            for (unsigned x = 0; x < width; ++x)
                AV_WL16(luma + 2 * x, AV_RL16(sourceY + 2 * x) >> 6);
            for (unsigned x = 0; x < width / 2; ++x) {
                AV_WL16(cb + 2 * x, AV_RL16(sourceUV + 4 * x) >> 6);
                AV_WL16(cr + 2 * x, AV_RL16(sourceUV + 4 * x + 2) >> 6);
            }
        }
        return send(packet);
    }

  private:
    int send(AVPacket *packet) {
        int status = avcodec_send_frame(codec_.get(), frame_.get());
        if (status >= 0) status = avcodec_receive_packet(codec_.get(), packet);
        if (status < 0 || packet->size <= 0) {
            av_packet_unref(packet);
            return status == AVERROR(ENOMEM) ? MINE_EXPORT_MEMORY : MINE_EXPORT_IO;
        }
        return MINE_EXPORT_OK;
    }
};
} // namespace mine
