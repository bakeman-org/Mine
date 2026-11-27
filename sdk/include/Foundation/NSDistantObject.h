/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSProxy.h>
#import <Foundation/NSCoder.h>
@class NSConnection;
@interface NSDistantObject : NSProxy <NSCoding>
- (NSConnection *)connectionForProxy;
- (void)setProtocolForProxy:(Protocol *)protocol;
@end
