/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
void OwnerFail(void) __attribute__((noreturn));
NSData * _Nonnull OwnerArchive(NSInteger kind);
NSData * _Nonnull OwnerMalformed(NSInteger kind);
NSString * _Nonnull OwnerPayload(id _Nonnull object);
void * _Nonnull OwnerPoolPush(void);
void OwnerPoolPop(void * _Nonnull);
void OwnerReset(void);
NSInteger OwnerDeallocations(void);
