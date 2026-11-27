/* SPDX-License-Identifier: MIT */
#pragma once
#import "PluginDecoder.h"

@interface MineVTPluginEncoder : NSObject <MineVTDecoderProperties>
- (OSStatus)prepare;
- (CVPixelBufferPoolRef)pool;
- (OSStatus)encode:(CVImageBufferRef)image pts:(CMTime)pts duration:(CMTime)duration
           options:(CFDictionaryRef)options refcon:(void *)refcon flags:(VTEncodeInfoFlags *)flags;
- (OSStatus)complete:(CMTime)until;
- (void)invalidate;
@end

OSStatus MineVTCreatePluginEncoder(CFAllocatorRef, CMVideoDimensions, CMVideoCodecType,
                                   NSDictionary *, NSDictionary *, CFAllocatorRef,
                                   VTCompressionOutputCallback, void *, VTCompressionSessionRef *);
