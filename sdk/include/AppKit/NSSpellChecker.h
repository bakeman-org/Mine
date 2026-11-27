/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@class NSView;
typedef NS_ENUM(NSInteger, NSCorrectionIndicatorType) {
    NSCorrectionIndicatorTypeDefault = 0,
    NSCorrectionIndicatorTypeReversion = 1,
    NSCorrectionIndicatorTypeGuesses = 2,
};
@interface NSSpellChecker : NSObject
+ (NSSpellChecker *)sharedSpellChecker;
+ (NSInteger)uniqueSpellDocumentTag;
@property(readonly,copy) NSArray *availableLanguages, *userPreferredLanguages;
@property(readonly,copy) NSString *language;
@property BOOL automaticallyIdentifiesLanguages;
- (BOOL)setLanguage:(NSString *)language;
- (NSRange)checkSpellingOfString:(NSString *)string startingAt:(NSInteger)start;
- (NSRange)checkSpellingOfString:(NSString *)string startingAt:(NSInteger)start language:(NSString *)language
                            wrap:(BOOL)wrap inSpellDocumentWithTag:(NSInteger)tag wordCount:(NSInteger *)count;
- (NSArray *)guessesForWordRange:(NSRange)range inString:(NSString *)string language:(NSString *)language inSpellDocumentWithTag:(NSInteger)tag;
- (void)showCorrectionIndicatorOfType:(NSCorrectionIndicatorType)type
                         primaryString:(NSString *)primaryString
                    alternativeStrings:(NSArray<NSString *> *)alternativeStrings
                       forStringInRect:(NSRect)rect
                                  view:(NSView *)view
                     completionHandler:(void (^)(NSString *acceptedString))completionHandler;
- (void)dismissCorrectionIndicatorForView:(NSView *)view;
- (NSInteger)countWordsInString:(NSString *)string language:(NSString *)language;
- (void)ignoreWord:(NSString *)word inSpellDocumentWithTag:(NSInteger)tag;
- (NSArray *)ignoredWordsInSpellDocumentWithTag:(NSInteger)tag;
- (void)setIgnoredWords:(NSArray *)words inSpellDocumentWithTag:(NSInteger)tag;
- (void)closeSpellDocumentWithTag:(NSInteger)tag;
- (void)learnWord:(NSString *)word;
- (BOOL)hasLearnedWord:(NSString *)word;
- (void)unlearnWord:(NSString *)word;
@end
