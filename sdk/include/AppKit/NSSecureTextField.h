/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextField.h>
@interface NSSecureTextField : NSTextField
@end
@interface NSSecureTextFieldCell : NSTextFieldCell
@property(nonatomic) BOOL echosBullets;
@end
