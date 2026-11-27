/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSCharacterSet.h>
@class NSLocale;
@interface NSScanner : NSObject <NSCopying>
+ (instancetype)scannerWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string;
@property(readonly,copy) NSString *string;
@property(nonatomic) NSUInteger scanLocation;
@property(nonatomic,copy) NSCharacterSet *charactersToBeSkipped;
@property(nonatomic,retain) NSLocale *locale;
@property BOOL caseSensitive;
@property(readonly,getter=isAtEnd) BOOL atEnd;
- (BOOL)scanHexInt:(unsigned int *)value;
- (BOOL)scanHexLongLong:(unsigned long long *)value;
- (BOOL)scanDouble:(double *)value;
- (BOOL)scanFloat:(float *)value;
- (BOOL)scanHexDouble:(double *)value;
- (BOOL)scanHexFloat:(float *)value;
- (BOOL)scanString:(NSString *)string intoString:(NSString **)result;
- (BOOL)scanCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result;
- (BOOL)scanUpToString:(NSString *)string intoString:(NSString **)result;
- (BOOL)scanUpToCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result;
@end
