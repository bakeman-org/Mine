/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>
#import <Foundation/NSCoder.h>
@interface NSFormatter : NSObject <NSCopying, NSCoding>
- (NSString *)stringForObjectValue:(id)object;
- (NSString *)editingStringForObjectValue:(id)object;
- (BOOL)getObjectValue:(id *)object
             forString:(NSString *)string
      errorDescription:(NSString **)error;
@end
