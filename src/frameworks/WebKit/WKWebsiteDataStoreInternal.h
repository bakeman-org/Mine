/* SPDX-License-Identifier: MIT */
#pragma once
#import <WebKit/WKWebsiteDataStore.h>

@class MineWKSession;

@interface WKWebsiteDataStore (MineCookieSessions)
- (NSString *)mineDataDirectory;
- (void)mineAttachCookieSession:(MineWKSession *)session;
- (void)mineDetachCookieSession:(MineWKSession *)session;
@end
