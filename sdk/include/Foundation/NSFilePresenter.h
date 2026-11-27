/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSURL.h>
#import <Foundation/NSOperation.h>
@class NSError, NSFileVersion;
@protocol NSFilePresenter <NSObject>
@property(readonly,copy) NSURL *presentedItemURL;
@property(readonly,retain) NSOperationQueue *presentedItemOperationQueue;
@optional
- (void)relinquishPresentedItemToReader:(void (^)(void (^reacquirer)(void)))reader;
- (void)relinquishPresentedItemToWriter:(void (^)(void (^reacquirer)(void)))writer;
- (void)savePresentedItemChangesWithCompletionHandler:(void (^)(NSError *error))completion;
- (void)accommodatePresentedItemDeletionWithCompletionHandler:(void (^)(NSError *error))completion;
- (void)accommodatePresentedSubitemDeletionAtURL:(NSURL *)url completionHandler:(void (^)(NSError *error))completion;
- (void)presentedItemDidChange;
- (void)presentedItemDidMoveToURL:(NSURL *)url;
- (void)presentedItemDidGainVersion:(NSFileVersion *)version;
- (void)presentedItemDidLoseVersion:(NSFileVersion *)version;
- (void)presentedSubitemDidAppearAtURL:(NSURL *)url;
- (void)presentedSubitemDidChangeAtURL:(NSURL *)url;
- (void)presentedSubitemAtURL:(NSURL *)oldURL didMoveToURL:(NSURL *)newURL;
- (void)presentedSubitemAtURL:(NSURL *)url didGainVersion:(NSFileVersion *)version;
- (void)presentedSubitemAtURL:(NSURL *)url didLoseVersion:(NSFileVersion *)version;
@end
