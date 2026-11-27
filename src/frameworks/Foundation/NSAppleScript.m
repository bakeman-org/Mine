/* SPDX-License-Identifier: MIT */
#import <Foundation/NSAppleScript.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSError.h>
NSString *const NSAppleScriptErrorMessage=@"NSAppleScriptErrorMessage";
NSString *const NSAppleScriptErrorBriefMessage=@"NSAppleScriptErrorBriefMessage";
NSString *const NSAppleScriptErrorNumber=@"NSAppleScriptErrorNumber";
NSString *const NSAppleScriptErrorAppName=@"NSAppleScriptErrorAppName";
NSString *const NSAppleScriptErrorRange=@"NSAppleScriptErrorRange";
// NSAppleEventManager is an event transport, not an AppleScript compiler.
// Preserve the source and report unimpErr until an OSA engine is available.
static void unavailable(NSDictionary **error) {
    if(error)*error=@{NSAppleScriptErrorNumber:@(-4),NSAppleScriptErrorMessage:
        @"Mine has no AppleScript compiler or execution component.",
        NSAppleScriptErrorBriefMessage:@"AppleScript is not implemented"};
}
@implementation NSAppleScript {
    NSString *_source;
}
- (instancetype)initWithSource:(NSString *)source {
    if(!source){[self release];return nil;}
    if((self=[super init]))_source=[source copy];return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSDictionary **)error {
    NSError *failure=nil;
    NSString *source=[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&failure];
    if(!source){
        if(error)*error=@{NSAppleScriptErrorNumber:@(failure.code),NSAppleScriptErrorMessage:failure.localizedDescription ?: @"Script could not be read"};
        [self release];return nil;
    }
    return [self initWithSource:source];
}
- (NSString *)source { return _source; }
- (BOOL)isCompiled { return NO; }
- (BOOL)compileAndReturnError:(NSDictionary **)error { unavailable(error);return NO; }
- (NSAppleEventDescriptor *)executeAndReturnError:(NSDictionary **)error { unavailable(error);return nil; }
- (void)dealloc { [_source release];[super dealloc]; }
@end
