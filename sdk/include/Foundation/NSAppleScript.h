/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
#import <Foundation/NSString.h>
@class NSAppleEventDescriptor, NSURL;
FOUNDATION_EXPORT NSString *const NSAppleScriptErrorMessage, *const NSAppleScriptErrorBriefMessage,
    *const NSAppleScriptErrorNumber, *const NSAppleScriptErrorAppName, *const NSAppleScriptErrorRange;
@interface NSAppleScript : NSObject
- (instancetype)initWithSource:(NSString *)source;
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSDictionary **)error;
@property(readonly,copy) NSString *source;
@property(readonly,getter=isCompiled) BOOL compiled;
- (BOOL)compileAndReturnError:(NSDictionary **)error;
- (NSAppleEventDescriptor *)executeAndReturnError:(NSDictionary **)error;
@end
