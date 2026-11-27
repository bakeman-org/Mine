/* SPDX-License-Identifier: MIT -- independently declared coordination interfaces. */
#pragma once
#import <Foundation/NSURL.h>
#import <Foundation/NSOperation.h>
@class NSError, NSSet, NSFileAccessIntent;
#import <Foundation/NSFilePresenter.h>
typedef NSUInteger NSFileCoordinatorReadingOptions;
enum {
    NSFileCoordinatorReadingWithoutChanges = 1UL << 0,
    NSFileCoordinatorReadingResolvesSymbolicLink = 1UL << 1,
    NSFileCoordinatorReadingImmediatelyAvailableMetadataOnly = 1UL << 2,
    NSFileCoordinatorReadingForUploading = 1UL << 3,
};
typedef NSUInteger NSFileCoordinatorWritingOptions;
enum {
    NSFileCoordinatorWritingForDeleting = 1UL << 0,
    NSFileCoordinatorWritingForMoving = 1UL << 1,
    NSFileCoordinatorWritingForMerging = 1UL << 2,
    NSFileCoordinatorWritingForReplacing = 1UL << 3,
    NSFileCoordinatorWritingContentIndependentMetadataOnly = 1UL << 4,
};
@interface NSFileCoordinator : NSObject
- (instancetype)initWithFilePresenter:(id<NSFilePresenter>)presenter;
+ (void)addFilePresenter:(id<NSFilePresenter>)presenter;
+ (void)removeFilePresenter:(id<NSFilePresenter>)presenter;
+ (NSArray<id<NSFilePresenter>> *)filePresenters;
@property(copy) NSString *purposeIdentifier;
- (void)cancel;
- (void)coordinateReadingItemAtURL:(NSURL *)url options:(NSFileCoordinatorReadingOptions)options error:(NSError **)error byAccessor:(void (^)(NSURL *newURL))accessor;
- (void)coordinateWritingItemAtURL:(NSURL *)url options:(NSFileCoordinatorWritingOptions)options error:(NSError **)error byAccessor:(void (^)(NSURL *newURL))accessor;
- (void)coordinateReadingItemAtURL:(NSURL *)readingURL options:(NSFileCoordinatorReadingOptions)readingOptions writingItemAtURL:(NSURL *)writingURL options:(NSFileCoordinatorWritingOptions)writingOptions error:(NSError **)error byAccessor:(void (^)(NSURL *newReadingURL, NSURL *newWritingURL))accessor;
- (void)coordinateWritingItemAtURL:(NSURL *)url options:(NSFileCoordinatorWritingOptions)options writingItemAtURL:(NSURL *)otherURL options:(NSFileCoordinatorWritingOptions)otherOptions error:(NSError **)error byAccessor:(void (^)(NSURL *newURL, NSURL *newOtherURL))accessor;
- (void)prepareForReadingItemsAtURLs:(NSArray<NSURL *> *)readingURLs options:(NSFileCoordinatorReadingOptions)readingOptions writingItemsAtURLs:(NSArray<NSURL *> *)writingURLs options:(NSFileCoordinatorWritingOptions)writingOptions error:(NSError **)error byAccessor:(void (^)(void (^completion)(void)))accessor;
- (void)coordinateAccessWithIntents:(NSArray<NSFileAccessIntent *> *)intents queue:(NSOperationQueue *)queue byAccessor:(void (^)(NSError *error))accessor;
- (void)itemAtURL:(NSURL *)url willMoveToURL:(NSURL *)newURL;
- (void)itemAtURL:(NSURL *)url didMoveToURL:(NSURL *)newURL;
- (void)itemAtURL:(NSURL *)url didChangeUbiquityAttributes:(NSSet *)attributes;
@end
