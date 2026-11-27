// SPDX-License-Identifier: MIT -- ISO BMFF/HEVC metadata at the FFmpeg boundary.
#pragma once
#include "../../sdk/include/mine/hdr10_abi.h"
extern "C" {
#include <libavutil/mastering_display_metadata.h>
}

namespace mine::hdr10 {
inline AVMasteringDisplayMetadata mastering(const mine_hdr10_metadata &h) {
    AVMasteringDisplayMetadata data{};
    for (unsigned i=0;i<3;++i) {
        const unsigned rgb=(i+1)%3;
        data.display_primaries[rgb][0]={mine_hdr10_be16(h.mastering+4*i),50000};
        data.display_primaries[rgb][1]={mine_hdr10_be16(h.mastering+4*i+2),50000};
    }
    data.white_point[0]={mine_hdr10_be16(h.mastering+12),50000};
    data.white_point[1]={mine_hdr10_be16(h.mastering+14),50000};
    data.max_luminance={static_cast<int>(mine_hdr10_be32(h.mastering+16)),10000};
    data.min_luminance={static_cast<int>(mine_hdr10_be32(h.mastering+20)),10000};
    data.has_primaries=data.has_luminance=1;
    return data;
}

inline AVContentLightMetadata light(const mine_hdr10_metadata &h) {
    return {mine_hdr10_be16(h.light),mine_hdr10_be16(h.light+2)};
}
}
