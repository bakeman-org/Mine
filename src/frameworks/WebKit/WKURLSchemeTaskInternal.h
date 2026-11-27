/* SPDX-License-Identifier: MIT */
#pragma once
#import <WebKit/WKWebViewConfiguration.h>
#include <mine/web_session_abi.h>

typedef void (^MineWKSchemeReply)(uint32_t operation, NSData *body);

__attribute__((visibility("hidden")))
@interface MineWKURLSchemeTask : NSObject <WKURLSchemeTask>
- (instancetype)initWithRequest:(NSURLRequest *)request handler:(id<WKURLSchemeHandler>)handler
                      completion:(MineWKSchemeReply)completion;
@property(nonatomic, readonly, copy) NSURLRequest *request;
@property(nonatomic, readonly, retain) id<WKURLSchemeHandler> handler;
- (void)mineStop;
@end
