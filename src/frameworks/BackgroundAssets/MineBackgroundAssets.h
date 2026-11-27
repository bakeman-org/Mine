/* SPDX-License-Identifier: MIT */
#pragma once
#import <BackgroundAssets/BackgroundAssets.h>

@interface BADownload (MineAssetState)
- (void)mineSetState:(BADownloadState)state;
@end

@interface BAURLDownload (MineAssetRequest)
@property (readonly) NSURLRequest *mineRequest;
@property (readonly) NSString *mineApplicationGroup;
@property (readonly) NSUInteger mineFileSize;
- (NSDictionary *)mineRecord;
+ (instancetype)mineDownloadWithRecord:(NSDictionary *)record;
@end

FOUNDATION_EXPORT BOOL mineAssetIsHTTPS(NSURL *url);
FOUNDATION_EXPORT NSError *mineAssetError(BAErrorCode code, NSString *reason, NSError *underlying);
FOUNDATION_EXPORT NSError *mineAssetFilesystemError(void);
FOUNDATION_EXPORT NSString *mineAssetPathKey(NSString *identifier);
FOUNDATION_EXPORT NSDictionary *mineAssetReadPlist(NSString *path);
FOUNDATION_EXPORT BOOL mineAssetWritePlist(NSDictionary *fields, NSString *path, NSError **error);

// Returns an error on failure. Resumable interruptions leave the validated
// partial file and its metadata in place so a later launch can continue.
FOUNDATION_EXPORT NSError *mineTransferAsset(BAURLDownload *download, uintptr_t handle,
    NSString *partialPath, NSString *resumePath, NSString *cancelPath,
    void (^progress)(int64_t, int64_t, int64_t), BOOL *paused);
