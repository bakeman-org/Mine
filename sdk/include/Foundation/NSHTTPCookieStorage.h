/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSHTTPCookie.h>
#import <Foundation/NSNotification.h>
typedef NSUInteger NSHTTPCookieAcceptPolicy;
enum {
    NSHTTPCookieAcceptPolicyAlways,
    NSHTTPCookieAcceptPolicyNever,
    NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain
};
FOUNDATION_EXPORT NSNotificationName const NSHTTPCookieManagerCookiesChangedNotification,
    NSHTTPCookieManagerAcceptPolicyChangedNotification;
@interface NSHTTPCookieStorage : NSObject
+ (NSHTTPCookieStorage *)sharedHTTPCookieStorage;
@property NSHTTPCookieAcceptPolicy cookieAcceptPolicy;
@property(readonly, copy) NSArray<NSHTTPCookie *> *cookies;
- (NSArray<NSHTTPCookie *> *)cookiesForURL:(NSURL *)url;
- (void)setCookie:(NSHTTPCookie *)cookie;
- (void)deleteCookie:(NSHTTPCookie *)cookie;
- (void)setCookies:(NSArray<NSHTTPCookie *> *)cookies
             forURL:(NSURL *)url
    mainDocumentURL:(NSURL *)mainDocumentURL;
@end
