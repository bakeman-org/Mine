/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>
@interface WebPreferences : NSObject
+ (WebPreferences *)standardPreferences;
- (instancetype)initWithIdentifier:(NSString *)identifier;
@property(copy,readonly) NSString *identifier;
@property BOOL javaScriptEnabled, javaScriptCanOpenWindowsAutomatically, loadsImagesAutomatically;
@property BOOL allowsAnimatedImages, allowsAnimatedImageLooping, javaEnabled, plugInsEnabled;
@end
