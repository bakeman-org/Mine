/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
@class NSString;
enum { NSOperationQueueDefaultMaxConcurrentOperationCount = -1 };
@interface NSOperation : NSObject
@property NSQualityOfService qualityOfService;
- (void)start;
- (void)main;
- (void)cancel;
@property(readonly, getter=isCancelled) BOOL cancelled;
@property(readonly, getter=isExecuting) BOOL executing;
@property(readonly, getter=isFinished) BOOL finished;
@property(readonly, getter=isReady) BOOL ready;
@property(readonly, getter=isConcurrent) BOOL concurrent;
@property(readonly, getter=isAsynchronous) BOOL asynchronous;
@property(readonly, copy) NSArray<NSOperation *> *dependencies;
- (void)addDependency:(NSOperation *)operation;
- (void)removeDependency:(NSOperation *)operation;
- (void)waitUntilFinished;
#if __has_feature(blocks)
@property(copy) void (^completionBlock)(void);
#endif
@end
@interface NSBlockOperation : NSOperation
#if __has_feature(blocks)
+ (instancetype)blockOperationWithBlock:(void (^)(void))block;
- (void)addExecutionBlock:(void (^)(void))block;
@property(readonly, copy) NSArray *executionBlocks;
#endif
@end
@class NSInvocation;
FOUNDATION_EXPORT NSString *const NSInvocationOperationCancelledException, *const NSInvocationOperationVoidResultException;
@interface NSInvocationOperation : NSOperation
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(id)argument;
- (instancetype)initWithInvocation:(NSInvocation *)invocation;
@property(readonly, retain) NSInvocation *invocation;
@property(readonly, retain) id result;
@end
@interface NSOperationQueue : NSObject
+ (NSOperationQueue *)mainQueue;
+ (NSOperationQueue *)currentQueue;
@property NSInteger maxConcurrentOperationCount;
@property(getter=isSuspended) BOOL suspended;
@property(copy) NSString *name;
@property NSQualityOfService qualityOfService;
@property(readonly, copy) NSArray<NSOperation *> *operations;
@property(readonly) NSUInteger operationCount;
- (void)addOperation:(NSOperation *)operation;
#if __has_feature(blocks)
- (void)addOperationWithBlock:(void (^)(void))block;
#endif
- (void)addOperations:(NSArray<NSOperation *> *)operations waitUntilFinished:(BOOL)wait;
- (void)cancelAllOperations;
- (void)waitUntilAllOperationsAreFinished;
@end
