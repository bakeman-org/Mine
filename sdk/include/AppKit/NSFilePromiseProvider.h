/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSPasteboard.h>
@class NSFilePromiseProvider,NSOperationQueue;
@protocol NSFilePromiseProviderDelegate <NSObject>
- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)provider fileNameForType:(NSString *)fileType;
- (void)filePromiseProvider:(NSFilePromiseProvider *)provider writePromiseToURL:(NSURL *)url
          completionHandler:(void (^)(NSError *errorOrNil))completionHandler;
@optional
- (NSOperationQueue *)operationQueueForFilePromiseProvider:(NSFilePromiseProvider *)provider;
@end
@interface NSFilePromiseProvider : NSObject <NSPasteboardWriting>
- (instancetype)initWithFileType:(NSString *)fileType delegate:(id<NSFilePromiseProviderDelegate>)delegate;
@property(nonatomic,copy) NSString *fileType;
@property(nonatomic,weak) id<NSFilePromiseProviderDelegate> delegate;
@property(nonatomic,retain) id userInfo;
@end
