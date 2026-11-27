/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSCoder.h>
#import <Foundation/NSDictionary.h>

@interface NSOrthography : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)orthographyWithDominantScript:(NSString *)script
                                  languageMap:(NSDictionary<NSString *, NSArray<NSString *> *> *)map;
+ (instancetype)defaultOrthographyForLanguage:(NSString *)language;
- (instancetype)initWithDominantScript:(NSString *)script
                           languageMap:(NSDictionary<NSString *, NSArray<NSString *> *> *)map;
@property(readonly, copy) NSString *dominantScript, *dominantLanguage;
@property(readonly, copy) NSDictionary<NSString *, NSArray<NSString *> *> *languageMap;
@property(readonly, copy) NSArray<NSString *> *allScripts, *allLanguages;
- (NSArray<NSString *> *)languagesForScript:(NSString *)script;
- (NSString *)dominantLanguageForScript:(NSString *)script;
@end
