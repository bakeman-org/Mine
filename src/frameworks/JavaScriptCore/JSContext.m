/* SPDX-License-Identifier: MIT */
/* JSContext and JSValue expose the JavaScriptCore ObjC bridge ABI. The engine
 * behind them is not wired, so contexts can be created and values registered,
 * but evaluation reports failure through the exception callback. */
#import <JavaScriptCore/JSContext.h>
#import <JavaScriptCore/JSValue.h>

@implementation JSContext
- (instancetype)init {
    if ((self = [super init])) _exceptionHandler = nil;
    return self;
}
- (JSValue *)evaluateScript:(NSString *)script {
    (void)script;
    if (_exceptionHandler) _exceptionHandler(nil);
    return nil;
}
- (JSValue *)evaluateScript:(NSString *)script withSourceURL:(NSURL *)sourceURL {
    (void)sourceURL;
    return [self evaluateScript:script];
}
- (JSValue *)objectForKeyedSubscript:(id)key { (void)key; return nil; }
- (void)setObject:(id)object forKeyedSubscript:(id)key { (void)object; (void)key; }
@end

@implementation JSValue
- (JSContext *)context { return nil; }
- (BOOL)toBool { return NO; }
- (NSString *)toString { return @""; }
- (id)objectForKeyedSubscript:(id)key { (void)key; return nil; }
- (void)setObject:(id)object forKeyedSubscript:(id)key { (void)object; (void)key; }
@end
