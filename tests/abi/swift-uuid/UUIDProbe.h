/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
void UUIDFail(void) __attribute__((noreturn));
NSUUID * _Nonnull UUIDTracked(void);
void * _Nonnull UUIDPoolPush(void);
void UUIDPoolPop(void * _Nonnull);
NSInteger UUIDDeallocations(void);
