// SPDX-License-Identifier: MIT
#pragma once

#include <cstddef>
#include <cstdint>
#if defined(__SSE2__)
#include <emmintrin.h>
#endif

namespace mine {
inline void packUyvyToNv12(const uint8_t *source, size_t sourceStride, uint8_t *luma, size_t lumaStride,
                          uint8_t *chroma, size_t chromaStride, unsigned width, unsigned height) {
    // Preserve luma and downsample chroma with equal weights from adjacent rows.
    // Color range and matrix already belong to the samples and need no transform.
    for (unsigned row=0; row<height; row+=2) {
        const auto *top=source+row*sourceStride;
        const auto *bottom=top+sourceStride;
        auto *y0=luma+row*lumaStride;
        auto *y1=y0+lumaStride;
        auto *uv=chroma+(row/2)*chromaStride;
        unsigned x=0;
#if defined(__SSE2__)
        const auto lowByte=_mm_set1_epi16(0xff);
        for (; x+16<=width; x+=16) {
            const auto firstTop=_mm_loadu_si128(reinterpret_cast<const __m128i *>(top+2*x));
            const auto lastTop=_mm_loadu_si128(reinterpret_cast<const __m128i *>(top+2*x+16));
            const auto firstBottom=_mm_loadu_si128(reinterpret_cast<const __m128i *>(bottom+2*x));
            const auto lastBottom=_mm_loadu_si128(reinterpret_cast<const __m128i *>(bottom+2*x+16));
            _mm_storeu_si128(reinterpret_cast<__m128i *>(y0+x),
                _mm_packus_epi16(_mm_srli_epi16(firstTop,8),_mm_srli_epi16(lastTop,8)));
            _mm_storeu_si128(reinterpret_cast<__m128i *>(y1+x),
                _mm_packus_epi16(_mm_srli_epi16(firstBottom,8),_mm_srli_epi16(lastBottom,8)));
            const auto firstUV=_mm_and_si128(_mm_avg_epu8(firstTop,firstBottom),lowByte);
            const auto lastUV=_mm_and_si128(_mm_avg_epu8(lastTop,lastBottom),lowByte);
            _mm_storeu_si128(reinterpret_cast<__m128i *>(uv+x),_mm_packus_epi16(firstUV,lastUV));
        }
#endif
        for (; x<width; ++x) {
            y0[x]=top[2*x+1];
            y1[x]=bottom[2*x+1];
            uv[x]=(unsigned(top[2*x])+bottom[2*x]+1)/2;
        }
    }
}
}
