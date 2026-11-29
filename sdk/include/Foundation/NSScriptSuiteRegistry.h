/* SPDX-License-Identifier: MIT -- public script suite registry ABI subset. */
#pragma once
#import <Foundation/NSObjCRuntime.h>

@interface NSScriptSuiteRegistry : NSObject
+ (NSScriptSuiteRegistry *)sharedScriptSuiteRegistry;
@end
