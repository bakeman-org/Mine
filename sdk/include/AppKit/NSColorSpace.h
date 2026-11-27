/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#include <CoreGraphics/CoreGraphics.h>
typedef NSInteger NSColorSpaceModel;
enum { NSUnknownColorSpaceModel=-1,NSGrayColorSpaceModel=0,NSRGBColorSpaceModel=1,
 NSCMYKColorSpaceModel=2,NSLABColorSpaceModel=3,NSDeviceNColorSpaceModel=4,
 NSIndexedColorSpaceModel=5,NSPatternColorSpaceModel=6 };
@interface NSColorSpace : NSObject <NSCopying>
+ (NSColorSpace *)genericRGBColorSpace;
+ (NSColorSpace *)genericGrayColorSpace;
+ (NSColorSpace *)genericCMYKColorSpace;
+ (NSColorSpace *)deviceRGBColorSpace;
+ (NSColorSpace *)deviceGrayColorSpace;
+ (NSColorSpace *)deviceCMYKColorSpace;
+ (NSColorSpace *)sRGBColorSpace;
+ (NSColorSpace *)extendedSRGBColorSpace;
+ (NSColorSpace *)linearSRGBColorSpace;
+ (NSColorSpace *)extendedLinearSRGBColorSpace;
- (instancetype)initWithCGColorSpace:(CGColorSpaceRef)space;
- (instancetype)initWithICCProfileData:(NSData *)data;
@property(readonly) CGColorSpaceRef CGColorSpace;
@property(readonly) NSColorSpaceModel colorSpaceModel;
@property(readonly) NSInteger numberOfColorComponents;
@property(readonly,copy) NSString *localizedName;
@property(readonly,copy) NSData *ICCProfileData;
@end
