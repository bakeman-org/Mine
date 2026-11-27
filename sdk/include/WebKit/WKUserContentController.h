/* SPDX-License-Identifier: MIT */
#pragma once
#import <WebKit/WKScriptMessage.h>
#import <WebKit/WKUserScript.h>
#import <Foundation/NSArray.h>

@class WKUserContentController;

@protocol WKScriptMessageHandler <NSObject>
- (void)userContentController:(WKUserContentController *)controller
      didReceiveScriptMessage:(WKScriptMessage *)message;
@end

@interface WKUserContentController : NSObject
@property(nonatomic, readonly, copy) NSArray<WKUserScript *> *userScripts;
- (void)addUserScript:(WKUserScript *)script;
- (void)removeAllUserScripts;
- (void)addScriptMessageHandler:(id<WKScriptMessageHandler>)handler name:(NSString *)name;
- (void)removeScriptMessageHandlerForName:(NSString *)name;
- (void)removeAllScriptMessageHandlers;
@end
