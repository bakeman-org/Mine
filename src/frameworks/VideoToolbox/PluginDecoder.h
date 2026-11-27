/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>

enum { MineVTDecodeFlags = kVTDecodeFrame_EnableAsynchronousDecompression |
                           kVTDecodeFrame_DoNotOutputFrame | kVTDecodeFrame_1xRealTimePlayback |
                           kVTDecodeFrame_EnableTemporalProcessing };

@protocol MineVTDecoderProperties <NSObject>
- (OSStatus)copyProperty:(CFStringRef)key allocator:(CFAllocatorRef)allocator out:(CFTypeRef *)out;
- (OSStatus)copySupportedProperties:(CFDictionaryRef *)out;
- (OSStatus)setProperty:(CFStringRef)key value:(CFTypeRef)value;
@end

@interface MineVTPluginDecoder : NSObject <MineVTDecoderProperties>
- (OSStatus)decode:(CMSampleBufferRef)sample flags:(VTDecodeFrameFlags)flags
            refcon:(void *)refcon info:(VTDecodeInfoFlags *)info;
- (BOOL)accepts:(CMFormatDescriptionRef)format;
- (OSStatus)finishDelayedFrames;
- (OSStatus)waitForFrames;
- (void)invalidate;
@end
OSStatus MineVTCreatePluginDecoder(CFAllocatorRef allocator, CMVideoFormatDescriptionRef format,
                                 CFDictionaryRef specification, CFDictionaryRef attributes,
                                 const VTDecompressionOutputCallbackRecord *callback,
                                 VTDecompressionSessionRef *out);
