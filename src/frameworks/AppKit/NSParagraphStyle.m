/* SPDX-License-Identifier: MIT */
#import <AppKit/NSParagraphStyle.h>
#import <Foundation/NSCoder.h>
#include <math.h>

NSTextTabOptionKey const NSTabColumnTerminatorsAttributeName = @"NSTabColumnTerminators";

@implementation NSTextTab
- (instancetype)initWithTextAlignment:(NSTextAlignment)alignment location:(CGFloat)location options:(NSDictionary *)options {
    if (alignment < NSTextAlignmentLeft || alignment > NSTextAlignmentNatural || !isfinite(location) || location < 0 ||
        (options && ![options isKindOfClass:NSDictionary.class])) { [self release]; return nil; }
    if ((self = [super init])) {
        _alignment = alignment;
        _location = location;
        NSMutableDictionary *values = [NSMutableDictionary dictionaryWithDictionary:options ?: @{}];
        id terminators = values[NSTabColumnTerminatorsAttributeName];
        if (terminators) {
            if (![terminators isKindOfClass:NSCharacterSet.class]) { [self release]; return nil; }
            values[NSTabColumnTerminatorsAttributeName] = [[terminators copy] autorelease];
        }
        _options = [values copy];
    }
    return self;
}
+ (NSCharacterSet *)columnTerminatorsForLocale:(NSLocale *)locale {
    NSString *separator = [(locale ?: NSLocale.currentLocale) objectForKey:NSLocaleDecimalSeparator];
    return [NSCharacterSet characterSetWithCharactersInString:separator.length ? separator : @"."];
}
- (instancetype)initWithType:(NSTextTabType)type location:(CGFloat)location {
    switch (type) {
        case NSLeftTabStopType: return [self initWithTextAlignment:NSTextAlignmentLeft location:location options:nil];
        case NSRightTabStopType: return [self initWithTextAlignment:NSTextAlignmentRight location:location options:nil];
        case NSCenterTabStopType: return [self initWithTextAlignment:NSTextAlignmentCenter location:location options:nil];
        case NSDecimalTabStopType: return [self initWithTextAlignment:NSTextAlignmentRight location:location
            options:@{NSTabColumnTerminatorsAttributeName:[[self class] columnTerminatorsForLocale:nil]}];
        default: [self release]; return nil;
    }
}
- (NSTextTabType)tabStopType {
    if (_alignment == NSTextAlignmentCenter) return NSCenterTabStopType;
    if (_alignment == NSTextAlignmentRight) return _options[NSTabColumnTerminatorsAttributeName] ? NSDecimalTabStopType : NSRightTabStopType;
    return NSLeftTabStopType;
}
- (BOOL)isEqual:(id)other {
    NSTextTab *tab = other;
    return self == tab || ([tab isKindOfClass:NSTextTab.class] && _alignment == tab.alignment &&
                           _location == tab.location && [_options isEqual:tab.options]);
}
- (NSUInteger)hash { return [@(_location) hash] ^ _alignment; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) { [self release]; return nil; }
    CGFloat location = [coder decodeDoubleForKey:@"NSLocation"];
    if (![coder containsValueForKey:@"NSAlignment"])
        return [self initWithType:[coder decodeIntegerForKey:@"NSTabStopType"] location:location];
    NSSet *classes = [NSSet setWithArray:@[NSDictionary.class,NSArray.class,NSString.class,NSNumber.class,NSData.class]];
    NSDictionary *stored = [coder decodeObjectOfClasses:classes forKey:@"NSOptions"];
    NSMutableDictionary *options = [NSMutableDictionary dictionaryWithDictionary:stored ?: @{}];
    NSData *terminators = [coder decodeObjectOfClass:NSData.class forKey:@"NSTerminators"];
    if (terminators) options[NSTabColumnTerminatorsAttributeName] = [NSCharacterSet characterSetWithBitmapRepresentation:terminators];
    return [self initWithTextAlignment:[coder decodeIntegerForKey:@"NSAlignment"] location:location options:options];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) @throw [NSException exceptionWithName:NSInvalidArchiveOperationException
        reason:@"Text tabs require a keyed coder" userInfo:nil];
    [coder encodeDouble:_location forKey:@"NSLocation"];
    [coder encodeInteger:_alignment forKey:@"NSAlignment"];
    NSMutableDictionary *options = [[_options mutableCopy] autorelease];
    NSCharacterSet *set = options[NSTabColumnTerminatorsAttributeName];
    [options removeObjectForKey:NSTabColumnTerminatorsAttributeName];
    [coder encodeObject:options forKey:@"NSOptions"];
    [coder encodeObject:set.bitmapRepresentation forKey:@"NSTerminators"];
}
- (void)dealloc { [_options release]; [super dealloc]; }
@end

@interface NSParagraphStyle () {
  @protected
    NSTextAlignment _alignment;
    NSLineBreakMode _lineBreakMode;
    BOOL _allowsDefaultTighteningForTruncation;
    NSArray *_tabStops;
    CGFloat _defaultTabInterval;
    CGFloat _minimumLineHeight, _maximumLineHeight, _lineHeightMultiple;
    CGFloat _lineSpacing, _paragraphSpacing, _paragraphSpacingBefore;
    CGFloat _firstLineHeadIndent, _headIndent, _tailIndent, _hyphenationFactor;
}
@end
#define MINE_PARAGRAPH_REAL(name, Name) \
    - (CGFloat)name { return _##name; } \
    - (void)set##Name:(CGFloat)value { _##name = value; }
@implementation NSParagraphStyle
MINE_PARAGRAPH_REAL(minimumLineHeight, MinimumLineHeight)
MINE_PARAGRAPH_REAL(maximumLineHeight, MaximumLineHeight)
MINE_PARAGRAPH_REAL(lineHeightMultiple, LineHeightMultiple)
MINE_PARAGRAPH_REAL(lineSpacing, LineSpacing)
MINE_PARAGRAPH_REAL(paragraphSpacing, ParagraphSpacing)
MINE_PARAGRAPH_REAL(paragraphSpacingBefore, ParagraphSpacingBefore)
MINE_PARAGRAPH_REAL(firstLineHeadIndent, FirstLineHeadIndent)
MINE_PARAGRAPH_REAL(headIndent, HeadIndent)
MINE_PARAGRAPH_REAL(tailIndent, TailIndent)
MINE_PARAGRAPH_REAL(hyphenationFactor, HyphenationFactor)
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) {
        [self release];
        @throw [NSException exceptionWithName:NSInvalidUnarchiveOperationException
                                      reason:@"Unkeyed paragraph style coding is unsupported"
                                    userInfo:nil];
    }
    if ((self = [self init])) {
        if ([coder containsValueForKey:@"NSAlignment"])
            _alignment = [coder decodeIntegerForKey:@"NSAlignment"];
        if ([coder containsValueForKey:@"NSLineBreakMode"])
            _lineBreakMode = [coder decodeIntegerForKey:@"NSLineBreakMode"];
        if ([coder containsValueForKey:@"NSAllowsTighteningForTruncation"])
            _allowsDefaultTighteningForTruncation =
                [coder decodeBoolForKey:@"NSAllowsTighteningForTruncation"];
        if ([coder containsValueForKey:@"NSDefaultTabInterval"]) _defaultTabInterval = [coder decodeDoubleForKey:@"NSDefaultTabInterval"];
        NSSet *classes = [NSSet setWithArray:@[NSArray.class,NSTextTab.class]];
        id stops = [coder decodeObjectOfClasses:classes forKey:@"NSTabStops"];
        if (stops && ![stops isKindOfClass:NSArray.class])
            @throw [NSException exceptionWithName:NSInvalidUnarchiveOperationException
                                          reason:@"Invalid paragraph tab stops"
                                        userInfo:nil];
        if (stops) { [_tabStops release]; _tabStops = [stops copy]; }
    }
    return self;
}
+ (NSParagraphStyle *)defaultParagraphStyle {
    static NSParagraphStyle *style;
    @synchronized(NSParagraphStyle.class) {
        if (!style)
            style = [NSParagraphStyle new];
    }
    return style;
}
- (instancetype)init {
    if ((self = [super init])) {
        _alignment = NSTextAlignmentNatural;
        // macOS exposes no explicit tab stops by default; regular stops come
        // from the default interval. An archived empty style must therefore
        // report an empty tabStops array, not a synthesized grid.
        _defaultTabInterval = 28;
    }
    return self;
}
- (NSTextAlignment)alignment {
    return _alignment;
}
- (NSLineBreakMode)lineBreakMode { return _lineBreakMode; }
- (BOOL)allowsDefaultTighteningForTruncation { return _allowsDefaultTighteningForTruncation; }
- (NSArray *)tabStops { return _tabStops; }
- (CGFloat)defaultTabInterval { return _defaultTabInterval; }
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) @throw [NSException exceptionWithName:NSInvalidArchiveOperationException
        reason:@"Paragraph styles require a keyed coder" userInfo:nil];
    [coder encodeInteger:_alignment forKey:@"NSAlignment"];
    [coder encodeInteger:_lineBreakMode forKey:@"NSLineBreakMode"];
    [coder encodeBool:_allowsDefaultTighteningForTruncation forKey:@"NSAllowsTighteningForTruncation"];
    [coder encodeObject:_tabStops forKey:@"NSTabStops"];
    [coder encodeDouble:_defaultTabInterval forKey:@"NSDefaultTabInterval"];
}
- (id)copyWithZone:(NSZone *)zone {
    if ([self isMemberOfClass:NSParagraphStyle.class])
        return [self retain];
    NSParagraphStyle *style = [NSParagraphStyle new];
    style->_alignment = _alignment;
    style->_lineBreakMode = _lineBreakMode;
    style->_allowsDefaultTighteningForTruncation = _allowsDefaultTighteningForTruncation;
    [style->_tabStops release]; style->_tabStops = [_tabStops copy];
    style->_defaultTabInterval = _defaultTabInterval;
    return style;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = _alignment;
    style.lineBreakMode = _lineBreakMode;
    style.allowsDefaultTighteningForTruncation = _allowsDefaultTighteningForTruncation;
    style.tabStops = _tabStops;
    style.defaultTabInterval = _defaultTabInterval;
    return style;
}
- (void)dealloc {
    [_tabStops release];
    [super dealloc];
}
@end
@implementation NSMutableParagraphStyle
@dynamic alignment, lineBreakMode, allowsDefaultTighteningForTruncation, tabStops, defaultTabInterval;
- (void)setAlignment:(NSTextAlignment)value {
    _alignment = value;
}
- (void)setLineBreakMode:(NSLineBreakMode)value { _lineBreakMode = value; }
- (void)setAllowsDefaultTighteningForTruncation:(BOOL)value { _allowsDefaultTighteningForTruncation = value; }
- (void)setTabStops:(NSArray *)value {
    NSArray *copy = [value ?: @[] sortedArrayUsingComparator:^NSComparisonResult(NSTextTab *a,NSTextTab *b) {
        if (a.location < b.location) return NSOrderedAscending;
        return a.location > b.location ? NSOrderedDescending : NSOrderedSame;
    }];
    [_tabStops release];
    _tabStops = [copy retain];
}
- (void)setDefaultTabInterval:(CGFloat)interval { if (isfinite(interval) && interval >= 0) _defaultTabInterval = interval; }
- (void)addTabStop:(NSTextTab *)stop {
    if ([stop isKindOfClass:NSTextTab.class] && ![_tabStops containsObject:stop]) self.tabStops = [_tabStops arrayByAddingObject:stop];
}
- (void)removeTabStop:(NSTextTab *)stop {
    NSMutableArray *stops = [[_tabStops mutableCopy] autorelease];
    [stops removeObject:stop]; self.tabStops = stops;
}
@end
