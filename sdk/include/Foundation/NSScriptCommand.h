/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
@class NSScriptCommandDescription,NSScriptObjectSpecifier,NSAppleEventDescriptor;
@interface NSScriptCommand : NSObject
+ (NSScriptCommand *)currentCommand;
- (instancetype)initWithCommandDescription:(NSScriptCommandDescription *)description;
@property(readonly,retain) NSScriptCommandDescription *commandDescription;
@property(copy) NSDictionary *arguments;
@property(retain) NSScriptObjectSpecifier *receiversSpecifier;
@property(readonly,retain) id evaluatedReceivers;
@property(readonly,retain) NSAppleEventDescriptor *appleEvent;
@property(readonly,copy) NSDictionary *evaluatedArguments;
@property(retain) id directParameter;
@property NSInteger scriptErrorNumber;
@property(copy) NSString *scriptErrorString;
- (id)executeCommand;
- (id)performDefaultImplementation;
@end
