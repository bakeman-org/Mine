/* SPDX-License-Identifier: MIT -- independently authored value container for extension requests. */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSCoder.h>
@class NSAttributedString, NSArray, NSDictionary;
@interface NSExtensionItem : NSObject <NSSecureCoding, NSCopying>
@property(copy) NSAttributedString *attributedTitle;
@property(copy) NSAttributedString *attributedContentText;
@property(copy) NSArray *attachments;
@property(copy) NSDictionary *userInfo;
@end
