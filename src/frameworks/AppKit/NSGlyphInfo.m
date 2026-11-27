/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineGlyphInfo.h"
#include <string.h>

NSString *const NSGlyphInfoAttributeName = @"NSGlyphInfo";

@interface NSGlyphInfo ()
- (NSFont *)mineFont;
@end
@implementation NSGlyphInfo {
    NSFont *_font;
    NSString *_glyphName;
}
- (instancetype)mineInitWithGlyph:(NSUInteger)glyph font:(NSFont *)font name:(NSString *)name
                        collection:(NSCharacterCollection)collection base:(NSString *)base {
    if (![base isKindOfClass:NSString.class] || !base.length || glyph > UINT16_MAX ||
        collection > NSAdobeKorea1CharacterCollection ||
        (font && (![font isKindOfClass:NSFont.class] || glyph >= font.numberOfGlyphs))) {
        [self release]; return nil;
    }
    if ((self = [super init])) {
        _font = [font retain]; _glyphName = [name copy]; _baseString = [base copy];
        _characterIdentifier = glyph; _characterCollection = collection;
    }
    return self;
}
+ (instancetype)glyphInfoWithCGGlyph:(CGGlyph)glyph forFont:(NSFont *)font baseString:(NSString *)base {
    return [self glyphInfoWithGlyph:glyph forFont:font baseString:base];
}
+ (instancetype)glyphInfoWithGlyph:(NSGlyph)glyph forFont:(NSFont *)font baseString:(NSString *)base {
    if (![font isKindOfClass:NSFont.class]) return nil;
    return [[[self alloc] mineInitWithGlyph:glyph font:font name:nil collection:NSIdentityMappingCharacterCollection base:base] autorelease];
}
+ (instancetype)glyphInfoWithGlyphName:(NSString *)name forFont:(NSFont *)font baseString:(NSString *)base {
    if (![name isKindOfClass:NSString.class] || !name.length || ![font isKindOfClass:NSFont.class]) return nil;
    uint32_t glyph = mine_font_glyph_with_name(font.mineFace,name.UTF8String);
    if (!glyph && ![name isEqual:@".notdef"]) return nil;
    return [[[self alloc] mineInitWithGlyph:glyph font:font name:name collection:NSIdentityMappingCharacterCollection base:base] autorelease];
}
+ (instancetype)glyphInfoWithCharacterIdentifier:(NSUInteger)character collection:(NSCharacterCollection)collection
                                     baseString:(NSString *)base {
    return [[[self alloc] mineInitWithGlyph:character font:nil name:nil collection:collection base:base] autorelease];
}
- (NSFont *)mineFont { return _font; }
- (CGGlyph)glyphID { return _characterCollection == NSIdentityMappingCharacterCollection ? (CGGlyph)_characterIdentifier : 0; }
- (NSString *)glyphName {
    if (_glyphName) return _glyphName;
    if (!_font) return nil;
    char bytes[128];
    int64_t length = mine_font_glyph_name(_font.mineFace,self.glyphID,bytes,sizeof(bytes));
    return length > 0 && (uint64_t)length <= sizeof(bytes) ? [NSString stringWithUTF8String:bytes] : nil;
}
- (NSUInteger)hash { return _baseString.hash ^ _characterIdentifier ^ _characterCollection; }
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:NSGlyphInfo.class]) return NO;
    NSGlyphInfo *other = object;
    return _characterIdentifier == other.characterIdentifier && _characterCollection == other.characterCollection &&
        [_baseString isEqual:other.baseString] && (_font == other->_font || [_font isEqual:other->_font]);
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) { [self release]; return nil; }
    NSFontDescriptor *descriptor = [coder decodeObjectOfClass:NSFontDescriptor.class forKey:@"NSFontDescriptor"];
    NSFont *font = descriptor ? [NSFont fontWithDescriptor:descriptor size:0] : nil;
    NSString *name = [coder decodeObjectOfClass:NSString.class forKey:@"NSGlyphName"];
    NSString *base = [coder decodeObjectOfClass:NSString.class forKey:@"NSBaseString"];
    return [self mineInitWithGlyph:[coder decodeIntegerForKey:@"NSGlyph"] font:font name:name
                        collection:[coder decodeIntegerForKey:@"NSCharacterCollection"] base:base];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) mineRaise(NSInvalidArchiveOperationException,@"Glyph info requires a keyed coder");
    [coder encodeObject:_font.fontDescriptor forKey:@"NSFontDescriptor"];
    [coder encodeObject:_glyphName forKey:@"NSGlyphName"];
    [coder encodeObject:_baseString forKey:@"NSBaseString"];
    [coder encodeInteger:_characterIdentifier forKey:@"NSGlyph"];
    [coder encodeInteger:_characterCollection forKey:@"NSCharacterCollection"];
}
- (void)dealloc { [_font release]; [_glyphName release]; [_baseString release]; [super dealloc]; }
@end

BOOL mineGlyphInfoAt(NSDictionary *attributes, NSFont **font, NSString *string,
                     NSRange run, struct mine_glyph *glyph, NSUInteger *length) {
    NSGlyphInfo *info = attributes[NSGlyphInfoAttributeName];
    if (![info isKindOfClass:NSGlyphInfo.class] || info.characterCollection != NSIdentityMappingCharacterCollection) return NO;
    NSUInteger count = info.baseString.length;
    if (!count || count > run.length || ![info.baseString isEqual:[string substringWithRange:NSMakeRange(run.location,count)]]) return NO;
    NSFont *chosen = info.mineFont ?: *font;
    uint32_t index = info.glyphID;
    if (index >= chosen.numberOfGlyphs) return NO;
    struct mine_font_glyph_metrics metrics;
    if (mine_font_glyph_metrics(chosen.mineFace,&index,1,&metrics)) return NO;
    *glyph = (struct mine_glyph){.glyph = index, .xAdvance = metrics.advance_x};
    *length = count;
    *font = chosen;
    return YES;
}
