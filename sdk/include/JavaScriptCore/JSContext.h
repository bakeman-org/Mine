/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@class JSValue;

typedef void (^JSValueExceptionHandler)(JSValue *exception);

@interface JSContext : NSObject
@property(nonatomic, copy) JSValueExceptionHandler exceptionHandler;
- (JSValue *)evaluateScript:(NSString *)script;
- (JSValue *)evaluateScript:(NSString *)script withSourceURL:(NSURL *)sourceURL;
- (JSValue *)objectForKeyedSubscript:(id)key;
- (void)setObject:(id)object forKeyedSubscript:(id)key;
@end
