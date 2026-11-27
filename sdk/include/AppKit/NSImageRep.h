/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@interface NSImageRep : NSObject
+ (instancetype)imageRepWithContentsOfFile:(NSString *)path;
+ (instancetype)imageRepWithContentsOfURL:(NSURL *)url;
+ (NSArray<NSImageRep *> *)imageRepsWithContentsOfFile:(NSString *)path;
+ (NSArray<NSImageRep *> *)imageRepsWithContentsOfURL:(NSURL *)url;
@property(nonatomic) NSSize size;
@property(readonly) NSInteger pixelsWide,pixelsHigh;
@end
