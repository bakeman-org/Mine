// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/ycbcr_abi.h"
#include <algorithm>
#include <cfenv>
#include <cmath>

namespace {
[[gnu::always_inline]] inline float channel(const float coefficients[4],float y,float cb,float cr) {
    // Preserve the fused operations emitted by the ARM64 framework compiler.
    const float value=std::fma(coefficients[2],cr,std::fma(coefficients[1],cb,coefficients[0]*y));
    return std::clamp(value,0.0f,1.0f)*255;
}

[[gnu::always_inline]] inline void storeBGRA(uint8_t *pixel,const mine_ycbcr_matrix &matrix,float y,float cb,float cr) {
    pixel[0]=static_cast<uint8_t>(std::lrint(channel(matrix.blue,y,cb,cr)));
    pixel[1]=static_cast<uint8_t>(std::lrint(channel(matrix.green,y,cb,cr)));
    pixel[2]=static_cast<uint8_t>(std::lrint(channel(matrix.red,y,cb,cr)));
    pixel[3]=255;
}
}

#if defined(__x86_64__) && (defined(__GNUC__) || defined(__clang__))
__attribute__((target_clones("default","fma")))
#endif
int mine_host_ycbcr_to_bgra(const mine_ycbcr_frame *frame,const uint8_t *luma,
                           const uint8_t *chroma,const uint8_t *redChroma,uint8_t *output) {
    if (std::fegetround()!=FE_TONEAREST)return 0;
    const auto &matrix=frame->matrix;
    float yValues[256],cValues[256];
    for (unsigned i=0;i<256;++i) {
        const float sample=static_cast<float>(i)/255.0f;
        yValues[i]=(sample-matrix.scale[0])*matrix.scale[1];
        cValues[i]=(sample-matrix.scale[2])*matrix.scale[3];
    }
    const size_t width=frame->width,height=frame->height;
    if (frame->format==MINE_YCBCR_2VUY) {
        for (size_t row=0;row<height;++row) {
            const auto *pair=luma+row*frame->stride[0];
            auto *destination=output+row*width*4;
            for (size_t col=0;col<width;col+=2,pair+=4) {
                const float cb=cValues[pair[0]],cr=cValues[pair[2]];
                storeBGRA(destination+col*4,matrix,yValues[pair[1]],cb,cr);
                if (col+1<width)storeBGRA(destination+(col+1)*4,matrix,yValues[pair[3]],cb,cr);
            }
        }
    } else {
        const bool separate=frame->format==MINE_YCBCR_Y420;
        const size_t chromaStep=separate ? 1 : 2;
        for (size_t row=0;row<height;++row) {
            const auto *yRow=luma+row*frame->stride[0],*cbRow=chroma+(row/2)*frame->stride[1];
            const auto *crRow=separate ? redChroma+(row/2)*frame->stride[2] : cbRow+1;
            auto *destination=output+row*width*4;
            for (size_t col=0;col<width;col+=2) {
                const size_t at=(col/2)*chromaStep;
                const float cb=cValues[cbRow[at]],cr=cValues[crRow[at]];
                storeBGRA(destination+col*4,matrix,yValues[yRow[col]],cb,cr);
                if (col+1<width)storeBGRA(destination+(col+1)*4,matrix,yValues[yRow[col+1]],cb,cr);
            }
        }
    }
    return 1;
}
