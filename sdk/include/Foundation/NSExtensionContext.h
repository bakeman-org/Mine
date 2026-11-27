/* SPDX-License-Identifier: MIT -- independently authored bounded extension request API. */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSCoder.h>
@class NSArray, NSDictionary, NSUUID, NSError, NSURL, NSExtensionContext;
@protocol NSExtensionRequestHandling <NSObject>
- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context;
@end
@interface NSExtensionContext : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithInputItems:(NSArray *)items;
- (instancetype)initWithInputItems:(NSArray *)items contextUUID:(NSUUID *)identifier;
@property(readonly, copy) NSArray *inputItems;
- (void)completeRequestReturningItems:(NSArray *)items completionHandler:(void(^)(BOOL expired))completion;
- (void)completeRequestReturningItems:(NSArray *)items;
- (void)cancelRequestWithError:(NSError *)error;
- (void)openURL:(NSURL *)url completionHandler:(void(^)(BOOL success))completion;
@end
