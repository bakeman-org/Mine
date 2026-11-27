/* SPDX-License-Identifier: MIT -- independently authored public tokenizer ABI. */
#pragma once
#import <Foundation/Foundation.h>
typedef NSInteger NLTokenUnit;
enum {NLTokenUnitWord=0,NLTokenUnitSentence=1,NLTokenUnitParagraph=2,NLTokenUnitDocument=3};
typedef enum __attribute__((flag_enum,enum_extensibility(open),swift_name("NLTokenizer.Attributes"))) NLTokenizerAttributes : NSUInteger {NLTokenizerAttributeNumeric=1UL,NLTokenizerAttributeSymbolic=2UL,NLTokenizerAttributeEmoji=4UL} NLTokenizerAttributes;
typedef NSString *NLLanguage;
@interface NLTokenizer:NSObject {
 NLTokenUnit _unit;NSString *_string,*_language,*_cacheString;NSData *_cache;
}
- (instancetype _Nullable)initWithUnit:(NLTokenUnit)unit;
@property(readonly) NLTokenUnit unit;
@property(retain,nullable) NSString *string;
- (void)setLanguage:(NLLanguage _Nullable)language;
- (NSRange)tokenRangeAtIndex:(NSUInteger)index __attribute__((swift_private));
- (NSRange)tokenRangeForRange:(NSRange)range;
- (NSArray * _Nonnull)tokensForRange:(NSRange)range;
- (void)enumerateTokensInRange:(NSRange)range usingBlock:(void (__attribute__((noescape)) ^ _Nonnull)(NSRange,NLTokenizerAttributes,BOOL * _Nonnull))block __attribute__((swift_private));
@end
