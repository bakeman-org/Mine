/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreML/CoreML.h>
#include <stdint.h>
#include <string.h>
#include <limits.h>
#include <math.h>

static inline NSError *mineMLError(NSInteger code,NSString *message) {
    return [NSError errorWithDomain:MLModelErrorDomain code:code
                          userInfo:@{NSLocalizedDescriptionKey:message}];
}
static inline void mineMLInvalid(NSString *message) {
    [[NSException exceptionWithName:NSInvalidArgumentException reason:message userInfo:nil]raise];
}
static inline void mineMLBounds(void) {
    [[NSException exceptionWithName:NSRangeException reason:@"Multi-array index outside its shape" userInfo:nil]raise];
}
static inline size_t mineMLWidth(MLMultiArrayDataType type) {
    switch(type){case MLMultiArrayDataTypeDouble:return 8;case MLMultiArrayDataTypeFloat32:
    case MLMultiArrayDataTypeInt32:return 4;case MLMultiArrayDataTypeFloat16:return 2;
    case MLMultiArrayDataTypeInt8:return 1;default:return 0;}
}
/* Direct binary64 -> binary16 with ties-to-even, including subnormals. This
   avoids both a host half ABI dependency and double rounding through float. */
static inline uint16_t mineMLHalf(double x) {
    uint64_t b;memcpy(&b,&x,8);uint16_t sign=(b>>48)&0x8000;
    uint64_t fraction=b&0xfffffffffffffull;unsigned exponent=(b>>52)&2047;
    if(exponent==2047)return sign|(fraction?(0x7e00|((fraction>>42)&0x1ff)):0x7c00);
    int e=(int)exponent-1023;
    if(e>15)return sign|0x7c00;
    if(e<-25)return sign;
    uint64_t mantissa=fraction|0x10000000000000ull;
    unsigned shift=e>=-14?42:(unsigned)(28-e);
    uint64_t q=mantissa>>shift,remainder=mantissa&((1ull<<shift)-1),tie=1ull<<(shift-1);
    q+=remainder>tie||(remainder==tie&&(q&1));
    if(e>=-14)return sign|(uint16_t)(((e+14)<<10)+q);
    return sign|(uint16_t)q;
}
static inline double mineMLUnhalf(uint16_t h) {
    unsigned exponent=(h>>10)&31,fraction=h&1023;
    double value=exponent==31?(fraction?NAN:INFINITY):
        exponent?ldexp((double)(1024+fraction),(int)exponent-25):ldexp((double)fraction,-24);
    return h&0x8000?-value:value;
}
static inline BOOL mineMLInteger(id value,int64_t *out) {
    if(![value isKindOfClass:[NSNumber class]])return NO;
    const char *t=[value objCType];
    if(t&&strchr("CSILQ",*t)){
        if([value unsignedLongLongValue]>INT64_MAX)return NO;
        *out=[value longLongValue];return YES;
    }
    if(t&&strchr("csilqB",*t)){*out=[value longLongValue];return YES;}
    double d=[value doubleValue];
    if(!isfinite(d)||d<-0x1p63||d>=0x1p63||trunc(d)!=d)return NO;
    *out=[value longLongValue];return YES;
}
