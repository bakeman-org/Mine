/* SPDX-License-Identifier: MIT -- internal Mine requests over an active real plugin connection. */
#pragma once
#import <PlugInKit/PlugInKit.h>
@protocol MinePKRequesting <PKPlugIn>
- (BOOL)mineBeginRequest:(NSUUID *)identifier items:(NSArray *)items completion:(void(^)(NSArray *,NSError *))completion;
- (NSUUID *)mineBeginRequestWithItems:(NSArray *)items completion:(void(^)(NSArray *,NSError *))completion;
- (void)mineCancelRequest:(NSUUID *)identifier completion:(void(^)(NSError *))completion;
@end
