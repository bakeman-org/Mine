/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
void BridgeFail(void) __attribute__((noreturn));
NSMutableArray * _Nonnull BridgeStrings(void);
NSMutableArray * _Nonnull BridgeTrackedArray(void);
void BridgeMutate(NSMutableArray * _Nonnull);
NSInteger BridgeKind(NSArray * _Nonnull, NSInteger index);
void * _Nonnull BridgePoolPush(void);
void BridgePoolPop(void * _Nonnull);
NSInteger BridgeDeallocations(void);
NSError * _Nonnull BridgeNSError(void);
