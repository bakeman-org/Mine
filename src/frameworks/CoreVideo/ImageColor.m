/* SPDX-License-Identifier: MIT -- interpret CoreVideo image-buffer color metadata without mapping pixels. */
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import "../CoreGraphics/MineColorInternal.h"

CFStringRef const kCVImageBufferPreferredCleanApertureKey=CFSTR("PreferredCleanAperture");
CFStringRef const kCVImageBufferICCProfileKey=CFSTR("CVImageBufferICCProfile");
CFStringRef const kCVImageBufferCGColorSpaceKey=CFSTR("CGColorSpace");
CFStringRef const kCVImageBufferLogTransferFunctionKey=CFSTR("LogTransferFunction");
CFStringRef const kCVImageBufferLogTransferFunction_AppleLog=CFSTR("com.apple.rec2020.apple-log");
CFStringRef const kCVImageBufferLogTransferFunction_AppleLog2=CFSTR("com.apple.apple-wide-gamut.apple-log");

typedef struct { CFStringRef const *name; unsigned code; } ColorCode;
static unsigned codeFor(CFTypeRef value,const ColorCode *table,size_t count) {
    for(size_t i=0;i<count;i++)if(CFEqual(value,*table[i].name))return table[i].code;
    return 0;
}
static const ColorCode matrices[] = {
    {&kCVImageBufferYCbCrMatrix_ITU_R_709_2,1}, {&kCVImageBufferYCbCrMatrix_ITU_R_601_4,6},
    {&kCVImageBufferYCbCrMatrix_SMPTE_240M_1995,7}, {&kCVImageBufferYCbCrMatrix_ITU_R_2020,9}
};
static const ColorCode primaries[]={
    {&kCVImageBufferColorPrimaries_ITU_R_709_2,1},{&kCVImageBufferColorPrimaries_EBU_3213,5},
    {&kCVImageBufferColorPrimaries_SMPTE_C,6},{&kCVImageBufferColorPrimaries_ITU_R_2020,9},
    {&kCVImageBufferColorPrimaries_DCI_P3,11},{&kCVImageBufferColorPrimaries_P3_D65,12}
};
static const ColorCode transfers[]={
    {&kCVImageBufferTransferFunction_ITU_R_709_2,1},{&kCVImageBufferTransferFunction_SMPTE_240M_1995,7},
    {&kCVImageBufferTransferFunction_Linear,8},{&kCVImageBufferTransferFunction_sRGB,13},
    {&kCVImageBufferTransferFunction_ITU_R_2020,15},{&kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ,16},
    {&kCVImageBufferTransferFunction_SMPTE_ST_428_1,17},{&kCVImageBufferTransferFunction_ITU_R_2100_HLG,18}
};
int CVYCbCrMatrixGetIntegerCodePointForString(CFStringRef value) {
    return codeFor(value, matrices, sizeof(matrices) / sizeof(matrices[0])) ?: 2;
}
static CFStringRef stringFor(int code,const ColorCode *table,size_t count) {
    for(size_t i=0;i<count;++i) if((int)table[i].code==code)return *table[i].name;
    return NULL;
}
#define COUNT(table) (sizeof(table)/sizeof((table)[0]))
CFStringRef CVYCbCrMatrixGetStringForIntegerCodePoint(int code) {
    return stringFor(code==5 ? 6 : code,matrices,COUNT(matrices));
}
int CVColorPrimariesGetIntegerCodePointForString(CFStringRef value) {
    return codeFor(value,primaries,COUNT(primaries)) ?: 2;
}
CFStringRef CVColorPrimariesGetStringForIntegerCodePoint(int code) {
    return stringFor(code,primaries,COUNT(primaries));
}
int CVTransferFunctionGetIntegerCodePointForString(CFStringRef value) {
    return codeFor(value,transfers,COUNT(transfers)) ?: 2;
}
CFStringRef CVTransferFunctionGetStringForIntegerCodePoint(int code) {
    if (code==14) code=15;
    return stringFor(code,transfers,COUNT(transfers));
}
CGColorSpaceRef CVImageBufferCreateColorSpaceFromAttachments(CFDictionaryRef attachments) {
    if(![(id)attachments isKindOfClass:NSDictionary.class])return NULL;
    CFDataRef icc=(CFDataRef)CFDictionaryGetValue(attachments,kCVImageBufferICCProfileKey);
    CGColorSpaceRef space=icc?CGColorSpaceCreateWithICCData(icc):NULL;
    if(space)return space;
    CFTypeRef matrix=CFDictionaryGetValue(attachments,kCVImageBufferYCbCrMatrixKey);
    CFTypeRef p=CFDictionaryGetValue(attachments,kCVImageBufferColorPrimariesKey);
    CFTypeRef t=CFDictionaryGetValue(attachments,kCVImageBufferTransferFunctionKey);
    if(!p || !t || !matrix || !(CFEqual(matrix,kCVImageBufferYCbCrMatrix_ITU_R_601_4) ||
        CFEqual(matrix,kCVImageBufferYCbCrMatrix_ITU_R_709_2) || CFEqual(matrix,kCVImageBufferYCbCrMatrix_ITU_R_2020) ||
        CFEqual(matrix,kCVImageBufferYCbCrMatrix_SMPTE_240M_1995)))return NULL;
    unsigned prim=codeFor(p,primaries,sizeof(primaries)/sizeof(primaries[0]));
    if(!prim)return NULL;
    if(CFEqual(t,kCVImageBufferTransferFunction_UseGamma)) {
        id gamma=(id)CFDictionaryGetValue(attachments,kCVImageBufferGammaLevelKey);
        return [gamma isKindOfClass:NSNumber.class]?mine_cgcolor_create_video_space(prim,0,[gamma doubleValue]):NULL;
    }
    unsigned transfer=codeFor(t,transfers,sizeof(transfers)/sizeof(transfers[0]));
    return transfer?mine_cgcolor_create_video_space(prim,transfer,0):NULL;
}
