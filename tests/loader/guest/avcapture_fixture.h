// SPDX-License-Identifier: MIT
#pragma once
#include <CoreVideo/CoreVideo.h>

static BOOL fixturePixel(CVPixelBufferRef image,size_t width,size_t height,OSType format,unsigned *phase) {
    if(!image || CVPixelBufferGetWidth(image)!=width || CVPixelBufferGetHeight(image)!=height ||
       CVPixelBufferGetPixelFormatType(image)!=format || CVPixelBufferGetPlaneCount(image) ||
       CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly))return NO;
    const uint8_t *base=CVPixelBufferGetBaseAddress(image);
    size_t stride=CVPixelBufferGetBytesPerRow(image);
    BOOL packed=format==kCVPixelFormatType_422YpCbCr8;
    BOOL matches=NO;
    if(base && stride>=width*(packed?2:4)) {
        const uint8_t *left=base+(height-1)*stride;
        const uint8_t *right=left+width*(packed?1:2);
        if(packed) {
            *phase=left[1];
            matches=left[0]==90 && left[1]>=40 && left[1]<100 && left[2]==110 && left[3]==left[1] &&
                right[0]==130 && right[1]==left[1]+110 && right[2]==150 && right[3]==right[1];
        } else {
            *phase=left[0];
            matches=left[0]>=30 && left[0]<90 && left[1]==70 && left[2]==110 && left[3]==255 &&
                right[0]==left[0]+110 && right[1]==180 && right[2]==220 && right[3]==255;
        }
    }
    CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly);
    return matches;
}
