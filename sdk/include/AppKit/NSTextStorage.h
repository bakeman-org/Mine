/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSAttributedString.h>
@class NSLayoutManager;
@interface NSTextStorage : NSMutableAttributedString
@property(readonly, copy) NSArray<NSLayoutManager *> *layoutManagers;
- (void)addLayoutManager:(NSLayoutManager *)manager;
- (void)removeLayoutManager:(NSLayoutManager *)manager;
@end
