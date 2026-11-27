/* SPDX-License-Identifier: MIT */
#pragma once
#import <BackgroundAssets/BADownload.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const BAErrorDomain;
typedef NS_ENUM(NSInteger, BAErrorCode) {
    BAErrorCodeDownloadInvalid = 0,
    BAErrorCodeCallerConnectionInvalid = 56,
    BAErrorCodeDownloadAlreadyScheduled = 100,
    BAErrorCodeDownloadNotScheduled = 101,
    BAErrorCodeDownloadFailedToStart = 102,
    BAErrorCodeDownloadAlreadyFailed = 103,
    BAErrorCodeDownloadDoesNotExist = 113,
};

@protocol BADownloadManagerDelegate <NSObject>
@optional
- (void)downloadDidBegin:(BADownload *)download;
- (void)downloadDidPause:(BADownload *)download;
- (void)download:(BADownload *)download didWriteBytes:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
 totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite;
- (void)download:(BADownload *)download finishedWithFileURL:(NSURL *)fileURL;
- (void)download:(BADownload *)download failedWithError:(NSError *)error;
@end

@interface BADownloadManager : NSObject
@property (class, readonly, strong) BADownloadManager *sharedManager;
@property (nullable, weak) id<BADownloadManagerDelegate> delegate;
- (BOOL)scheduleDownload:(BADownload *)download error:(NSError **)error;
- (BOOL)startForegroundDownload:(BADownload *)download error:(NSError **)error;
- (BOOL)cancelDownload:(BADownload *)download error:(NSError **)error;
- (nullable NSArray<BADownload *> *)fetchCurrentDownloads:(NSError **)error;
- (void)fetchCurrentDownloadsWithCompletionHandler:
    (void (^)(NSArray<BADownload *> *downloads, NSError * _Nullable error))completionHandler;
- (void)performWithExclusiveControl:(void (^)(BOOL acquired, NSError * _Nullable error))performHandler;
- (void)performWithExclusiveControlBeforeDate:(NSDate *)date
    performHandler:(void (^)(BOOL acquired, NSError * _Nullable error))performHandler;
@end

NS_ASSUME_NONNULL_END
