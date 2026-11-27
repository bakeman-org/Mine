/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BADownloadState) {
    BADownloadStateFailed = -1,
    BADownloadStateCreated = 0,
    BADownloadStateWaiting = 1,
    BADownloadStateDownloading = 2,
    BADownloadStateFinished = 3,
};

typedef NSInteger BADownloaderPriority;
FOUNDATION_EXPORT BADownloaderPriority const BADownloaderPriorityMin;
FOUNDATION_EXPORT BADownloaderPriority const BADownloaderPriorityDefault;
FOUNDATION_EXPORT BADownloaderPriority const BADownloaderPriorityMax;

@interface BADownload : NSObject <NSCopying, NSSecureCoding>
@property (readonly, copy) NSString *identifier;
@property (readonly, copy) NSString *uniqueIdentifier;
@property (readonly, getter=isEssential) BOOL essential;
@property (readonly) BADownloaderPriority priority;
@property (readonly) BADownloadState state;
- (instancetype)copyAsNonEssential;
- (instancetype)initWithCoder:(NSCoder *)coder;
@end

NS_ASSUME_NONNULL_END
