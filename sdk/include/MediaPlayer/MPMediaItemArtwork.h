/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@class NSImage;
@interface MPMediaItemArtwork : NSObject
- (instancetype)initWithBoundsSize:(CGSize)boundsSize
                     requestHandler:(NSImage *(^)(CGSize size))requestHandler;
@property(nonatomic, readonly) CGRect bounds;
@property(nonatomic, readonly) CGRect imageCropRect;
- (NSImage *)imageWithSize:(CGSize)size;
@end
