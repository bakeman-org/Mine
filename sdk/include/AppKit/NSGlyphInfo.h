/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSFont.h>
#include <CoreGraphics/CGFont.h>

typedef unsigned int NSGlyph;
typedef NSUInteger NSCharacterCollection;
enum { NSIdentityMappingCharacterCollection = 0, NSAdobeCNS1CharacterCollection,
    NSAdobeGB1CharacterCollection, NSAdobeJapan1CharacterCollection,
    NSAdobeJapan2CharacterCollection, NSAdobeKorea1CharacterCollection };
FOUNDATION_EXPORT NSString *const NSGlyphInfoAttributeName;

@interface NSGlyphInfo : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)glyphInfoWithCGGlyph:(CGGlyph)glyph forFont:(NSFont *)font baseString:(NSString *)base;
+ (instancetype)glyphInfoWithGlyph:(NSGlyph)glyph forFont:(NSFont *)font baseString:(NSString *)base;
+ (instancetype)glyphInfoWithGlyphName:(NSString *)name forFont:(NSFont *)font baseString:(NSString *)base;
+ (instancetype)glyphInfoWithCharacterIdentifier:(NSUInteger)character collection:(NSCharacterCollection)collection
                                     baseString:(NSString *)base;
@property(readonly, copy) NSString *baseString, *glyphName;
@property(readonly) CGGlyph glyphID;
@property(readonly) NSUInteger characterIdentifier;
@property(readonly) NSCharacterCollection characterCollection;
@end
