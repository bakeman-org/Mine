/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@interface SFUniversalLink : NSObject
- (nullable instancetype)initWithWebpageURL:(NSURL *)URL;
@property(nonatomic, readonly, copy) NSURL *webpageURL;
@property(nonatomic, readonly, copy) NSURL *applicationURL;
@property(nonatomic, getter=isEnabled) BOOL enabled;
@end
