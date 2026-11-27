/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/AppKit.h>
#include <Security/SecTrust.h>
@interface SFCertificatePanel : NSPanel
+ (instancetype)sharedCertificatePanel;
@property(copy) NSArray *policies;
@property(copy) NSString *defaultButtonTitle,*alternateButtonTitle;
- (NSInteger)runModalForCertificates:(NSArray *)certificates showGroup:(BOOL)showGroup;
- (NSInteger)runModalForTrust:(SecTrustRef)trust showGroup:(BOOL)showGroup;
- (void)beginSheetForWindow:(NSWindow *)window modalDelegate:(id)delegate didEndSelector:(SEL)selector
                contextInfo:(void *)context certificates:(NSArray *)certificates showGroup:(BOOL)showGroup;
- (void)beginSheetForWindow:(NSWindow *)window modalDelegate:(id)delegate didEndSelector:(SEL)selector
                contextInfo:(void *)context trust:(SecTrustRef)trust showGroup:(BOOL)showGroup;
@end
