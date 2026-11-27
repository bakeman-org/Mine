/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSOrthography.h>
#import <Foundation/NSRange.h>
@class NSValue;

typedef NSString *NSLinguisticTagScheme __attribute__((swift_wrapper(struct)));
typedef NSString *NSLinguisticTag __attribute__((swift_wrapper(struct)));
typedef enum __attribute__((enum_extensibility(closed))) NSLinguisticTaggerUnit : NSInteger {
    NSLinguisticTaggerUnitWord, NSLinguisticTaggerUnitSentence,
    NSLinguisticTaggerUnitParagraph, NSLinguisticTaggerUnitDocument
} NSLinguisticTaggerUnit;
typedef enum __attribute__((flag_enum, enum_extensibility(open))) NSLinguisticTaggerOptions : NSUInteger {
    NSLinguisticTaggerOmitWords = 1, NSLinguisticTaggerOmitPunctuation = 2,
    NSLinguisticTaggerOmitWhitespace = 4, NSLinguisticTaggerOmitOther = 8, NSLinguisticTaggerJoinNames = 16
} NSLinguisticTaggerOptions;
FOUNDATION_EXPORT NSLinguisticTagScheme const NSLinguisticTagSchemeTokenType, NSLinguisticTagSchemeLanguage;
FOUNDATION_EXPORT NSLinguisticTagScheme const NSLinguisticTagSchemeScript, NSLinguisticTagSchemeLexicalClass;
FOUNDATION_EXPORT NSLinguisticTagScheme const NSLinguisticTagSchemeLemma, NSLinguisticTagSchemeNameType;
FOUNDATION_EXPORT NSLinguisticTagScheme const NSLinguisticTagSchemeNameTypeOrLexicalClass;
FOUNDATION_EXPORT NSLinguisticTag const NSLinguisticTagWord, NSLinguisticTagPunctuation;
FOUNDATION_EXPORT NSLinguisticTag const NSLinguisticTagWhitespace, NSLinguisticTagOther;

@interface NSLinguisticTagger : NSObject
- (instancetype)initWithTagSchemes:(NSArray<NSLinguisticTagScheme> *)tagSchemes options:(NSUInteger)options;
+ (NSArray<NSLinguisticTagScheme> *)availableTagSchemesForUnit:(NSLinguisticTaggerUnit)unit language:(NSString *)language;
+ (NSArray<NSLinguisticTagScheme> *)availableTagSchemesForLanguage:(NSString *)language;
+ (NSString *)dominantLanguageForString:(NSString *)string;
@property(readonly, copy) NSArray<NSLinguisticTagScheme> *tagSchemes;
@property(retain) NSString *string;
@property(readonly, copy) NSString *dominantLanguage;
- (void)setOrthography:(NSOrthography *)orthography range:(NSRange)range;
- (NSOrthography *)orthographyAtIndex:(NSUInteger)index effectiveRange:(NSRange *)range;
- (void)stringEditedInRange:(NSRange)range changeInLength:(NSInteger)delta;
- (NSRange)tokenRangeAtIndex:(NSUInteger)index unit:(NSLinguisticTaggerUnit)unit;
- (NSRange)sentenceRangeForRange:(NSRange)range;
- (NSLinguisticTag)tagAtIndex:(NSUInteger)index unit:(NSLinguisticTaggerUnit)unit
                      scheme:(NSLinguisticTagScheme)scheme tokenRange:(NSRange *)tokenRange;
- (NSLinguisticTag)tagAtIndex:(NSUInteger)index scheme:(NSLinguisticTagScheme)scheme
                  tokenRange:(NSRange *)tokenRange sentenceRange:(NSRange *)sentenceRange;
- (NSArray<NSLinguisticTag> *)tagsInRange:(NSRange)range unit:(NSLinguisticTaggerUnit)unit
                                 scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options
                            tokenRanges:(NSArray<NSValue *> **)tokenRanges;
- (NSArray<NSLinguisticTag> *)tagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme
                                options:(NSLinguisticTaggerOptions)options tokenRanges:(NSArray<NSValue *> **)tokenRanges;
#if __has_feature(blocks)
- (void)enumerateTagsInRange:(NSRange)range unit:(NSLinguisticTaggerUnit)unit
                      scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options
                  usingBlock:(void (^)(NSLinguisticTag, NSRange, BOOL *))block;
- (void)enumerateTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme
                     options:(NSLinguisticTaggerOptions)options
                  usingBlock:(void (^)(NSLinguisticTag, NSRange, NSRange, BOOL *))block;
#endif
@end

@interface NSString (NSLinguisticAnalysis)
- (NSArray<NSLinguisticTag> *)linguisticTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme
                                          options:(NSLinguisticTaggerOptions)options orthography:(NSOrthography *)orthography
                                      tokenRanges:(NSArray<NSValue *> **)tokenRanges;
#if __has_feature(blocks)
- (void)enumerateLinguisticTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme
                               options:(NSLinguisticTaggerOptions)options orthography:(NSOrthography *)orthography
                            usingBlock:(void (^)(NSLinguisticTag, NSRange, NSRange, BOOL *))block;
#endif
@end
