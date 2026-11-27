/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSHTTPCookie.h>

@interface WKHTTPCookieStore : NSObject
- (instancetype)init __attribute__((unavailable));
+ (instancetype)new __attribute__((unavailable));
- (void)getAllCookies:(void (^)(NSArray<NSHTTPCookie *> *cookies))completionHandler;
- (void)deleteCookie:(NSHTTPCookie *)cookie completionHandler:(void (^)(void))completionHandler;
@end
