/* SPDX-License-Identifier: MIT */
#pragma once
#import "MineAVCaptureInternal.h"

/* These values come from the Linux V4L2 UAPI carried by capture_abi.h. */
enum {
    MineV4L2ColorSMPTE170M=1,MineV4L2ColorRec709=3,MineV4L2Color470BG=6,
    MineV4L2ColorJPEG=7,MineV4L2ColorSRGB=8,MineV4L2ColorBT2020=10,
    MineV4L2Matrix601=1,MineV4L2Matrix709=2,MineV4L2MatrixSYCC=5,MineV4L2MatrixBT2020=6,
    MineV4L2Transfer709=1,MineV4L2TransferSRGB=2,MineV4L2TransferPQ=7,
    MineV4L2RangeFull=1,MineV4L2RangeLimited=2
};

static inline void MineAVCaptureAttachCameraColor(CVPixelBufferRef image,
                                                   const mine_capture_video_format *format) {
    if(format->pixel_format!=kCVPixelFormatType_422YpCbCr8)return;
    CFStringRef primaries=NULL,matrix=NULL,transfer=NULL;
    uint32_t matrixCode=format->ycbcr_encoding,transferCode=format->transfer_function;
    switch(format->colorspace) {
    case MineV4L2ColorSMPTE170M:
        primaries=kCVImageBufferColorPrimaries_SMPTE_C;
        break;
    case MineV4L2Color470BG:
        primaries=kCVImageBufferColorPrimaries_EBU_3213;
        break;
    case MineV4L2ColorRec709:
    case MineV4L2ColorJPEG:
    case MineV4L2ColorSRGB:
        primaries=kCVImageBufferColorPrimaries_ITU_R_709_2;
        break;
    case MineV4L2ColorBT2020:
        primaries=kCVImageBufferColorPrimaries_ITU_R_2020;
        break;
    }
    if(primaries) {
        if(!matrixCode) {
            if(format->colorspace==MineV4L2ColorRec709)matrixCode=MineV4L2Matrix709;
            else if(format->colorspace==MineV4L2ColorBT2020)matrixCode=MineV4L2MatrixBT2020;
            else matrixCode=MineV4L2Matrix601;
        }
        if(!transferCode)
            transferCode=(format->colorspace==MineV4L2ColorJPEG || format->colorspace==MineV4L2ColorSRGB)
                ? MineV4L2TransferSRGB : MineV4L2Transfer709;
    }
    switch(matrixCode) {
    case MineV4L2Matrix601:case MineV4L2MatrixSYCC:matrix=kCVImageBufferYCbCrMatrix_ITU_R_601_4;break;
    case MineV4L2Matrix709:matrix=kCVImageBufferYCbCrMatrix_ITU_R_709_2;break;
    case MineV4L2MatrixBT2020:matrix=kCVImageBufferYCbCrMatrix_ITU_R_2020;break;
    }
    switch(transferCode) {
    case MineV4L2Transfer709:transfer=kCVImageBufferTransferFunction_ITU_R_709_2;break;
    case MineV4L2TransferSRGB:transfer=kCVImageBufferTransferFunction_sRGB;break;
    case MineV4L2TransferPQ:transfer=kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ;break;
    }
    if(primaries)CVBufferSetAttachment(image,kCVImageBufferColorPrimariesKey,primaries,kCVAttachmentMode_ShouldPropagate);
    if(matrix)CVBufferSetAttachment(image,kCVImageBufferYCbCrMatrixKey,matrix,kCVAttachmentMode_ShouldPropagate);
    if(transfer)CVBufferSetAttachment(image,kCVImageBufferTransferFunctionKey,transfer,kCVAttachmentMode_ShouldPropagate);
    BOOL full=format->quantization==MineV4L2RangeFull || (!format->quantization && format->colorspace==MineV4L2ColorJPEG);
    if(full || format->quantization==MineV4L2RangeLimited)
        CVBufferSetAttachment(image,kCMFormatDescriptionExtension_FullRangeVideo,full?kCFBooleanTrue:kCFBooleanFalse,
                              kCVAttachmentMode_ShouldPropagate);
}
