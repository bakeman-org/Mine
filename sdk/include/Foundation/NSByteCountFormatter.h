/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSFormatter.h>
typedef NSInteger NSByteCountFormatterCountStyle;
enum { NSByteCountFormatterCountStyleFile, NSByteCountFormatterCountStyleMemory,
       NSByteCountFormatterCountStyleDecimal, NSByteCountFormatterCountStyleBinary };
typedef NSUInteger NSByteCountFormatterUnits;
enum {
    NSByteCountFormatterUseDefault = 0, NSByteCountFormatterUseBytes = 1<<0,
    NSByteCountFormatterUseKB = 1<<1, NSByteCountFormatterUseMB = 1<<2,
    NSByteCountFormatterUseGB = 1<<3, NSByteCountFormatterUseTB = 1<<4,
    NSByteCountFormatterUsePB = 1<<5, NSByteCountFormatterUseEB = 1<<6,
    NSByteCountFormatterUseZB = 1<<7, NSByteCountFormatterUseYBOrHigher = 0xffUL<<8,
    NSByteCountFormatterUseAll = 0xffffUL
};
@interface NSByteCountFormatter : NSFormatter
+ (NSString *)stringFromByteCount:(long long)byteCount countStyle:(NSByteCountFormatterCountStyle)style;
- (NSString *)stringFromByteCount:(long long)byteCount;
@property NSByteCountFormatterCountStyle countStyle;
@property NSByteCountFormatterUnits allowedUnits;
@property BOOL allowsNonnumericFormatting, includesUnit, includesCount, includesActualByteCount;
@property(getter=isAdaptive) BOOL adaptive;
@property BOOL zeroPadsFractionDigits;
@end
