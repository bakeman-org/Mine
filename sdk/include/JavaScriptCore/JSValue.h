/* SPDX-License-Identifier: MIT */
#pragma once
#import <JavaScriptCore/JSContext.h>

@class JSContext;

@interface JSValue : NSObject
@property(nonatomic, readonly) JSContext *context;
- (BOOL)toBool;
- (NSString *)toString;
- (id)objectForKeyedSubscript:(id)key;
- (void)setObject:(id)object forKeyedSubscript:(id)key;
@end
