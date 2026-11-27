/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSFileCoordinator.h>
@interface NSFileAccessIntent : NSObject
+ (instancetype)readingIntentWithURL:(NSURL *)url options:(NSFileCoordinatorReadingOptions)options;
+ (instancetype)writingIntentWithURL:(NSURL *)url options:(NSFileCoordinatorWritingOptions)options;
@property(readonly,copy) NSURL *URL;
@end
