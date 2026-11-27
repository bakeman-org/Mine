/* SPDX-License-Identifier: MIT */
#pragma once
#import <WebKit/WKHTTPCookieStore.h>

@interface WKWebsiteDataStore : NSObject
- (instancetype)init __attribute__((unavailable));
+ (instancetype)new __attribute__((unavailable));
+ (WKWebsiteDataStore *)defaultDataStore;
+ (WKWebsiteDataStore *)nonPersistentDataStore;
@property(nonatomic, readonly, getter=isPersistent) BOOL persistent;
@property(nonatomic, readonly, retain) WKHTTPCookieStore *httpCookieStore;
@end
