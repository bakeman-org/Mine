/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
#import <Foundation/NSString.h>
@class NSCoder;
typedef NSString *NSAttributedStringKey __attribute__((swift_wrapper(struct), swift_name("NSAttributedString.Key")));
typedef NSUInteger NSAttributedStringEnumerationOptions;
enum {
    NSAttributedStringEnumerationReverse = 1 << 1,
    NSAttributedStringEnumerationLongestEffectiveRangeNotRequired = 1 << 20
};
@interface NSAttributedString : NSObject <NSCopying, NSMutableCopying>
+ (BOOL)supportsSecureCoding;
- (instancetype)initWithCoder:(NSCoder *)coder;
+ (instancetype)attributedStringWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string
                    attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes;
- (instancetype)initWithAttributedString:(NSAttributedString *)string;
@property(readonly, copy) NSString *string;
@property(readonly) NSUInteger length;
- (NSDictionary *)attributesAtIndex:(NSUInteger)index effectiveRange:(NSRange *)range;
- (NSDictionary *)attributesAtIndex:(NSUInteger)index
              longestEffectiveRange:(NSRange *)range
                            inRange:(NSRange)limit;
- (id)attribute:(NSAttributedStringKey)name
           atIndex:(NSUInteger)index
    effectiveRange:(NSRange *)range;
- (id)attribute:(NSAttributedStringKey)name
                  atIndex:(NSUInteger)index
    longestEffectiveRange:(NSRange *)range
                  inRange:(NSRange)limit;
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range;
- (BOOL)isEqualToAttributedString:(NSAttributedString *)other;
#if __has_feature(blocks)
- (void)enumerateAttribute:(NSAttributedStringKey)name
                   inRange:(NSRange)range
                   options:(NSAttributedStringEnumerationOptions)options
                usingBlock:(void (^)(id, NSRange, BOOL *))block;
- (void)enumerateAttributesInRange:(NSRange)range
                           options:(NSAttributedStringEnumerationOptions)options
                        usingBlock:(void (^)(NSDictionary *, NSRange, BOOL *))block;
#endif
@end
@interface NSMutableAttributedString : NSAttributedString
@property(readonly, retain) NSMutableString *mutableString;
- (void)setAttributes:(NSDictionary *)attributes range:(NSRange)range;
- (void)addAttributes:(NSDictionary *)attributes range:(NSRange)range;
- (void)addAttribute:(NSAttributedStringKey)name value:(id)value range:(NSRange)range;
- (void)removeAttribute:(NSAttributedStringKey)name range:(NSRange)range;
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string;
- (void)replaceCharactersInRange:(NSRange)range withAttributedString:(NSAttributedString *)string;
- (void)deleteCharactersInRange:(NSRange)range;
- (void)insertAttributedString:(NSAttributedString *)string atIndex:(NSUInteger)index;
- (void)appendAttributedString:(NSAttributedString *)string;
- (void)setAttributedString:(NSAttributedString *)string;
- (void)beginEditing;
- (void)endEditing;
@end

#import <Foundation/NSMarkdownAttributes.h>
