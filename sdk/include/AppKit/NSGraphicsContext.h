/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@interface NSGraphicsContext : NSObject
+ (NSGraphicsContext *)currentContext;
+ (void)setCurrentContext:(NSGraphicsContext *)context;
+ (void)saveGraphicsState;
+ (void)restoreGraphicsState;
- (void)saveGraphicsState;
- (void)restoreGraphicsState;
@property(readonly, getter=isFlipped) BOOL flipped;
@end
