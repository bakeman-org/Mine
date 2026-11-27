/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSCoder.h>

FOUNDATION_EXPORT NSString *const kCAFilterColorMonochrome;
FOUNDATION_EXPORT NSString *const kCAFilterGaussianBlur;
FOUNDATION_EXPORT NSString *const kCAFilterColorSaturate;
FOUNDATION_EXPORT NSString *const kCAFilterColorInvert;
FOUNDATION_EXPORT NSString *const kCAFilterColorBrightness;
FOUNDATION_EXPORT NSString *const kCAFilterColorContrast;

@interface CAFilter : NSObject <NSCopying, NSCoding>
+ (instancetype)filterWithType:(NSString *)type;
@property(nonatomic, readonly, copy) NSString *type;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, getter=isEnabled) BOOL enabled;
@end
