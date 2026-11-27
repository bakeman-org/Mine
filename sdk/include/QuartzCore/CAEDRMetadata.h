/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@interface CAEDRMetadata : NSObject <NSCopying,NSSecureCoding>
@property(class,readonly) BOOL isAvailable;
@property(class,readonly,retain) CAEDRMetadata *HLGMetadata;
+ (instancetype)HLGMetadataWithAmbientViewingEnvironment:(NSData *)data;
+ (instancetype)HDR10MetadataWithDisplayInfo:(NSData *)displayData contentInfo:(NSData *)contentData
                         opticalOutputScale:(float)scale;
+ (instancetype)HDR10MetadataWithMinLuminance:(float)minimum maxLuminance:(float)maximum
                         opticalOutputScale:(float)scale;
@end
