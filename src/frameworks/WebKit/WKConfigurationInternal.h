/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
#import <WebKit/WKWebViewConfiguration.h>

#define MineWKScriptMessageHandlersDidChangeNotification @"MineWKScriptMessageHandlersDidChangeNotification"

@interface WKUserContentController (MineScriptMessages)
- (NSArray<NSString *> *)mineScriptMessageHandlerNames;
- (BOOL)mineDispatchScriptMessageNamed:(NSString *)name body:(id)body webView:(WKWebView *)view;
@end

@interface WKWebViewConfiguration (MineURLSchemes)
- (NSArray<NSString *> *)mineURLSchemeHandlerNames;
@end

@interface WKPreferences (MinePagePreferences)
- (BOOL)_developerExtrasEnabled;
- (BOOL)_allowFileAccessFromFileURLs;
@end

__attribute__((visibility("hidden"))) BOOL mineWKHandlesURLScheme(NSString *scheme);
