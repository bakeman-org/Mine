/* SPDX-License-Identifier: MIT -- Mine request transport integration, not Apple private wire. */
#pragma once
#import <Foundation/NSExtensionContext.h>
@interface NSExtensionContext (MineRequestTransport)
- (instancetype)mineInitWithInputItems:(NSArray *)items identifier:(NSUUID *)identifier completion:(void(^)(NSArray *, NSError *))completion;
- (NSUUID *)mineRequestIdentifier;
- (void)mineDisconnectWithError:(NSError *)error;
@end
