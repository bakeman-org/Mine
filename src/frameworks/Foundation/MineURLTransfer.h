/* SPDX-License-Identifier: MIT -- internal reuse of the existing URL loading stack. */
#pragma once
#import <Foundation/NSURLSession.h>
@protocol MineURLTransferClient <NSObject>
- (BOOL)mineReceiveResponse:(NSURLResponse *)response;
- (BOOL)mineReceiveBytes:(const void *)bytes length:(NSUInteger)length;
- (NSURLRequest *)mineWillSendRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response;
@end
FOUNDATION_EXPORT NSData *mineURLTransfer(NSURLRequest *request, NSURLSessionConfiguration *configuration,
    uintptr_t handle, id<MineURLTransferClient> client, NSURLResponse **response, NSError **error);
