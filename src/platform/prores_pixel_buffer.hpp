// SPDX-License-Identifier: MIT
#pragma once

#include "../../sdk/include/mine/video_pixel_formats.h"
#include <algorithm>
#include <cstddef>
extern "C" {
#include <libavutil/frame.h>
#include <libavutil/intreadwrite.h>
}

namespace mine {
enum class ProResPackStatus { ok, invalid, unsupported };

// The pinned decoder provides left-aligned YCbCr and the original 16-bit alpha.
inline ProResPackStatus copyProResPacked(const AVFrame &frame, unsigned depth, uint32_t format,
                                         void *data, uint64_t stride, uint64_t capacity) {
    const bool chromaFull=frame.format==AV_PIX_FMT_YUV444P16LE || frame.format==AV_PIX_FMT_YUVA444P16LE;
    const bool chromaHalf=frame.format==AV_PIX_FMT_YUV422P16LE || frame.format==AV_PIX_FMT_YUVA422P16LE;
    const bool ayuv=format==MINE_VIDEO_AYUV16_VIDEO_RANGE;
    if ((!chromaFull && !chromaHalf) || frame.color_range==AVCOL_RANGE_JPEG ||
        (depth!=10 && depth!=12) || (!ayuv && format!=MINE_VIDEO_V216_VIDEO_RANGE))
        return ProResPackStatus::unsupported;
    if (frame.width<=0 || frame.height<=0) return ProResPackStatus::invalid;
    const size_t width=frame.width,height=frame.height,rowBytes=8*(ayuv?width:(width+1)/2);
    if (!data || stride<rowBytes || capacity<rowBytes || (height>1 && stride>(capacity-rowBytes)/(height-1)))
        return ProResPackStatus::invalid;
    const unsigned shift=16-depth;
    for(size_t row=0;row<height;++row) {
        const uint8_t *y=frame.data[0]+static_cast<ptrdiff_t>(row)*frame.linesize[0];
        const uint8_t *u=frame.data[1]+static_cast<ptrdiff_t>(row)*frame.linesize[1];
        const uint8_t *v=frame.data[2]+static_cast<ptrdiff_t>(row)*frame.linesize[2];
        const uint8_t *a=frame.data[3]?frame.data[3]+static_cast<ptrdiff_t>(row)*frame.linesize[3]:nullptr;
        auto *out=static_cast<uint8_t *>(data)+row*stride;
        if (ayuv) {
            for (size_t x=0;x<width;++x) {
                size_t c=chromaFull?x:x/2;
                AV_WL16(out+8*x,a?AV_RL16(a+2*x):UINT16_MAX);
                AV_WL16(out+8*x+2,AV_RL16(y+2*x));
                AV_WL16(out+8*x+4,AV_RL16(u+2*c));
                AV_WL16(out+8*x+6,AV_RL16(v+2*c));
            }
        } else {
            for (size_t x=0;x<width;x+=2) {
                size_t next=std::min(x+1,width-1);
                unsigned cb=AV_RL16(u+x),cr=AV_RL16(v+x);
                if (chromaFull) {
                    const unsigned rounding=1u<<shift;
                    cb=((AV_RL16(u+2*x)+AV_RL16(u+2*next)+rounding)>>(shift+1))<<shift;
                    cr=((AV_RL16(v+2*x)+AV_RL16(v+2*next)+rounding)>>(shift+1))<<shift;
                }
                AV_WL16(out+4*x,cb);
                AV_WL16(out+4*x+2,AV_RL16(y+2*x));
                AV_WL16(out+4*x+4,cr);
                AV_WL16(out+4*x+6,AV_RL16(y+2*next));
            }
        }
    }
    return ProResPackStatus::ok;
}

} // namespace mine
