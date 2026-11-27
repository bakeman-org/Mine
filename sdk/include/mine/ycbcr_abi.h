/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>

/* CPU preview conversion for an ARM guest. Plane pointers are borrowed only
 * for the call, and RGB is written into a separate, tightly packed BGRA buffer. */
typedef struct {
    float scale[4], red[4], green[4], blue[4];
} mine_ycbcr_matrix;

enum { MINE_YCBCR_2VUY, MINE_YCBCR_NV12, MINE_YCBCR_Y420 };
typedef struct {
    mine_ycbcr_matrix matrix;
    uint32_t format, width, height, stride[3];
} mine_ycbcr_frame;

static inline int mine_ycbcr_span(size_t rows,size_t columns,size_t stride,size_t *span) {
    if (stride<columns || rows-1>(SIZE_MAX-columns)/stride)return 0;
    *span=(rows-1)*stride+columns;
    return 1;
}

static inline int mine_ycbcr_frame_spans(const mine_ycbcr_frame *frame,size_t planes[3],size_t *output) {
    size_t width=frame->width,height=frame->height;
    if (!width || !height || width>SIZE_MAX/4/height)return 0;
    size_t chromaWidth=width/2+width%2,chromaHeight=height/2+height%2;
    *output=width*height*4;
    planes[1]=planes[2]=0;
    switch (frame->format) {
    case MINE_YCBCR_2VUY:
        return mine_ycbcr_span(height,chromaWidth*4,frame->stride[0],&planes[0]);
    case MINE_YCBCR_NV12:
        return mine_ycbcr_span(height,width,frame->stride[0],&planes[0]) &&
            mine_ycbcr_span(chromaHeight,chromaWidth*2,frame->stride[1],&planes[1]);
    case MINE_YCBCR_Y420:
        return mine_ycbcr_span(height,width,frame->stride[0],&planes[0]) &&
            mine_ycbcr_span(chromaHeight,chromaWidth,frame->stride[1],&planes[1]) &&
            mine_ycbcr_span(chromaHeight,chromaWidth,frame->stride[2],&planes[2]);
    default:return 0;
    }
}

#ifdef __cplusplus
extern "C" {
#endif
int mine_host_ycbcr_to_bgra(const mine_ycbcr_frame *,const uint8_t *,const uint8_t *,const uint8_t *,uint8_t *);
#ifdef __cplusplus
}
#endif
