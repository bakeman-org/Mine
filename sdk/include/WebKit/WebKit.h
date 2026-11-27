/* SPDX-License-Identifier: MIT */
#pragma once
#import <WebKit/WKWebView.h>
#import <WebKit/WebPreferences.h>
#import <WebKit/WKWebsiteDataStore.h>
#import <AppKit/NSView.h>
#import <WebKit/WKWebViewConfiguration.h>
@class NSURL;
@interface WebFrame : NSObject
- (void)loadHTMLString:(NSString *)string baseURL:(NSURL *)baseURL;
@end
@interface WebView : NSView
@property(readonly) WebFrame *mainFrame;
@property(retain) WebPreferences *preferences;
- (instancetype)initWithFrame:(NSRect)frame
                    frameName:(NSString *)frameName
                    groupName:(NSString *)groupName;
@end
