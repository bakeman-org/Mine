/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSGeometry.h>
@class NSLayoutManager, NSTextView;
@interface NSTextContainer : NSObject
- (instancetype)initWithContainerSize:(NSSize)size;
@property(nonatomic) NSSize containerSize;
@property(nonatomic) CGFloat lineFragmentPadding;
@property(nonatomic) NSUInteger maximumNumberOfLines;
@property(nonatomic) NSInteger lineBreakMode;
@property(readonly, assign) NSLayoutManager *layoutManager;
@property(nonatomic, assign) NSTextView *textView;
@property(nonatomic) BOOL widthTracksTextView, heightTracksTextView;
@end
