/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>

@class WKWebView;

@interface WKScriptMessage : NSObject
- (instancetype)init __attribute__((unavailable));
+ (instancetype)new __attribute__((unavailable));
@property(nonatomic, readonly, retain) id body;
@property(nonatomic, readonly, copy) NSString *name;
@property(nonatomic, readonly, weak) WKWebView *webView;
@end
