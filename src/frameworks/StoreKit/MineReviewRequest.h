/* SPDX-License-Identifier: MIT -- private implementation seams, not a public StoreKit API. */
#pragma once
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
@interface MineReviewRequest : NSObject
- (instancetype)initWithBundle:(NSBundle *)bundle defaults:(NSUserDefaults *)defaults;
- (void)request;
/* Ordinary overridable operations let CPU probes exercise real transport/policy
 * independently of actual desktop presentation. Production uses every body. */
- (NSTimeInterval)currentTime;
- (NSString *)uiUnavailableReason;
- (NSURL *)lookupURLForBundle:(NSString *)identifier;
- (NSModalResponse)confirmReviewOfName:(NSString *)name;
- (BOOL)openReviewURL:(NSURL *)URL;
@end
