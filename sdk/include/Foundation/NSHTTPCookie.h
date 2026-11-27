/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDate.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSURL.h>
typedef NSString *NSHTTPCookiePropertyKey;
FOUNDATION_EXPORT NSHTTPCookiePropertyKey const NSHTTPCookieName, NSHTTPCookieValue,
    NSHTTPCookieOriginURL, NSHTTPCookieVersion, NSHTTPCookieDomain, NSHTTPCookiePath,
    NSHTTPCookieSecure, NSHTTPCookieExpires, NSHTTPCookieComment, NSHTTPCookieCommentURL,
    NSHTTPCookieDiscard, NSHTTPCookieMaximumAge, NSHTTPCookiePort;
@interface NSHTTPCookie : NSObject
+ (instancetype)cookieWithProperties:(NSDictionary<NSHTTPCookiePropertyKey, id> *)properties;
- (instancetype)initWithProperties:(NSDictionary<NSHTTPCookiePropertyKey, id> *)properties;
+ (NSArray<NSHTTPCookie *> *)cookiesWithResponseHeaderFields:(NSDictionary *)headers
                                                      forURL:(NSURL *)URL;
+ (NSDictionary<NSString *, NSString *> *)requestHeaderFieldsWithCookies:
    (NSArray<NSHTTPCookie *> *)cookies;
@property(readonly, copy) NSDictionary *properties;
@property(readonly, copy) NSString *name, *value, *domain, *path;
@property(readonly, copy) NSDate *expiresDate;
@property(readonly, getter=isSecure) BOOL secure;
@property(readonly, getter=isSessionOnly) BOOL sessionOnly;
@property(readonly, getter=isHTTPOnly) BOOL HTTPOnly;
@property(readonly) NSUInteger version;
@property(readonly, copy) NSArray<NSNumber *> *portList;
@end
