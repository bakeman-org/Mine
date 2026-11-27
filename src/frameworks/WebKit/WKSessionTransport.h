/* SPDX-License-Identifier: MIT -- internal WebKit session ownership. */
#pragma once
#import <objc/NSObject.h>
#include <mine/web_session_abi.h>

@class NSData, NSString;
typedef void (^MineWKSessionEvent)(struct mine_web_session_packet, NSData *);
typedef void (^MineWKSessionReply)(uint32_t operation, uint32_t detail, NSData *);
enum { MineWKSessionDisconnected = 0 };

__attribute__((visibility("hidden")))
@interface MineWKSession : NSObject
- (instancetype)initWithWidth:(int)width height:(int)height dataDirectory:(NSString *)directory
                      options:(uint32_t)options eventHandler:(MineWKSessionEvent)eventHandler;
/* Called on the main thread. A zero identifier means the request was rejected locally. */
- (uint32_t)sendOperation:(uint32_t)operation detail:(uint32_t)detail body:(NSData *)body
              completion:(MineWKSessionReply)reply;
- (void)invalidate;
@end
