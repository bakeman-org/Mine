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


int BridgeErrorLayoutValid(void);
int BridgeCFErrorFamily(CFErrorRef _Nonnull);
CFErrorRef _Nonnull BridgeTrackedCFError(void) __attribute__((cf_returns_retained));
NSInteger BridgeErrorObjectsFreed(void);
NSDictionary * _Nonnull BridgePayloadInfo(CFDictionaryRef _Nonnull);
NSObject * _Nonnull BridgeInfoPayload(NSDictionary * _Nonnull);
NSError * _Nonnull BridgeOverrideNSError(void);
CFErrorRef _Nonnull BridgeMutableCFError(void) __attribute__((cf_returns_retained));
