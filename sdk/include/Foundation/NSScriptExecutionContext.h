/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
@interface NSScriptExecutionContext : NSObject
+ (NSScriptExecutionContext *)sharedScriptExecutionContext;
@property(retain) id topLevelObject,objectBeingTested,rangeContainerObject;
@end
