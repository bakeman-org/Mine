/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSAttributedString.h>
#import <Foundation/Foundation.h>
typedef NSString *NSHelpBookName,*NSHelpAnchorName;
@interface NSHelpManager : NSObject
+ (instancetype)sharedHelpManager;
+ (BOOL)isContextHelpModeActive;
+ (void)setContextHelpModeActive:(BOOL)active;
- (void)setContextHelp:(NSAttributedString *)help forObject:(id)object;
- (NSAttributedString *)contextHelpForObject:(id)object;
- (void)removeContextHelpForObject:(id)object;
- (BOOL)showContextHelpForObject:(id)object locationHint:(NSPoint)point;
- (BOOL)registerBooksInBundle:(NSBundle *)bundle;
- (void)openHelpAnchor:(NSHelpAnchorName)anchor inBook:(NSHelpBookName)book;
- (void)findString:(NSString *)query inBook:(NSHelpBookName)book;
@end
