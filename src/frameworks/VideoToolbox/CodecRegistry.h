/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import "../CoreMedia/MediaPlugins.h"

@interface MineVTCodec : NSObject
@property(readonly) CMVideoCodecType codec;
@property(readonly) NSDictionary *info;
@property(readonly) NSString *identity;
@property(readonly) NSInteger rating;
- (VTVideoCodecFactory)factory;
@end
NSArray<MineVTCodec *> *MineVTCodecs(NSString *classID, CMVideoCodecType codec);
CMBaseClassID MineCMBaseObjectClassID(CMBaseObjectRef object);
static inline NSString *MineVTProResEncoderID(CMVideoCodecType codec) {
    return [NSString stringWithFormat:@"org.mine.prores.%c%c%c%c",
        (int)(codec>>24), (int)((codec>>16)&255), (int)((codec>>8)&255), (int)(codec&255)];
}
