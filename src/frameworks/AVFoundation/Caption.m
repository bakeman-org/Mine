/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVCaption.h>
#import <Foundation/Foundation.h>

AVCaptionDimension AVCaptionDimensionMake(CGFloat value, AVCaptionUnitsType units) {
    return (AVCaptionDimension){value, units};
}
AVCaptionPoint AVCaptionPointMake(AVCaptionDimension x, AVCaptionDimension y) {
    return (AVCaptionPoint){x, y};
}
AVCaptionSize AVCaptionSizeMake(AVCaptionDimension width, AVCaptionDimension height) {
    return (AVCaptionSize){width, height};
}

static void invalid(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}
static void invalidArchive(void) {
    @throw [NSException exceptionWithName:NSInvalidUnarchiveOperationException
                                    reason:@"Invalid caption archive" userInfo:nil];
}
static BOOL knownDimension(AVCaptionDimension value) {
    return value.units >= AVCaptionUnitsTypeUnspecified && value.units <= AVCaptionUnitsTypePercent;
}
static BOOL sameDimension(AVCaptionDimension a, AVCaptionDimension b) {
    return a.units == b.units && (a.units == AVCaptionUnitsTypeUnspecified || a.value == b.value);
}
static void checkRegion(AVCaptionPoint origin, AVCaptionSize size, BOOL requireSameSizeUnits) {
    if (!knownDimension(origin.x) || !knownDimension(origin.y) ||
        !knownDimension(size.width) || !knownDimension(size.height))
        invalid(@"Unrecognized caption region units");
    if (requireSameSizeUnits && size.width.units != size.height.units)
        invalid(@"Caption region width and height use different units");
}
static void encodeDimension(NSCoder *coder, NSString *key, AVCaptionDimension value) {
    [coder encodeObject:@[@(value.value), @(value.units)] forKey:key];
}
static AVCaptionDimension decodeDimension(NSCoder *coder, NSString *key) {
    NSSet *classes = [NSSet setWithObjects:NSArray.class, NSNumber.class, nil];
    NSArray *parts = [coder decodeObjectOfClasses:classes forKey:key];
    if (![parts isKindOfClass:NSArray.class] || parts.count != 2 ||
        ![parts[0] isKindOfClass:NSNumber.class] || ![parts[1] isKindOfClass:NSNumber.class])
        invalidArchive();
    return AVCaptionDimensionMake([parts[0] doubleValue], [parts[1] integerValue]);
}

@interface AVCaptionRegion () {
@protected
    NSString *_identifier;
    AVCaptionPoint _origin;
    AVCaptionSize _size;
    AVCaptionRegionScroll _scroll;
    AVCaptionRegionDisplayAlignment _displayAlignment;
    AVCaptionRegionWritingMode _writingMode;
}
@end

@implementation AVCaptionRegion
@synthesize identifier = _identifier, origin = _origin, size = _size, scroll = _scroll;
@synthesize displayAlignment = _displayAlignment, writingMode = _writingMode;

+ (BOOL)supportsSecureCoding { return YES; }

+ (AVCaptionRegion *)mineRegion:(NSString *)identifier x:(CGFloat)x y:(CGFloat)y
                          width:(CGFloat)width height:(CGFloat)height
                       vertical:(BOOL)vertical alignment:(AVCaptionRegionDisplayAlignment)alignment {
    AVCaptionRegion *region = [[AVCaptionRegion new] autorelease];
    region->_identifier = [identifier copy];
    region->_origin = AVCaptionPointMake(AVCaptionDimensionMake(x, AVCaptionUnitsTypePercent),
                                         AVCaptionDimensionMake(y, AVCaptionUnitsTypePercent));
    region->_size = AVCaptionSizeMake(AVCaptionDimensionMake(width, AVCaptionUnitsTypePercent),
                                      AVCaptionDimensionMake(height, AVCaptionUnitsTypePercent));
    region->_displayAlignment = alignment;
    region->_writingMode = vertical ? AVCaptionRegionWritingModeTopToBottomAndRightToLeft :
                                     AVCaptionRegionWritingModeLeftToRightAndTopToBottom;
    return region;
}
+ (AVCaptionRegion *)appleITTTopRegion {
    return [self mineRegion:@"top" x:0 y:0 width:100 height:15 vertical:NO alignment:AVCaptionRegionDisplayAlignmentBefore];
}
+ (AVCaptionRegion *)appleITTBottomRegion {
    return [self mineRegion:@"bottom" x:0 y:85 width:100 height:15 vertical:NO alignment:AVCaptionRegionDisplayAlignmentAfter];
}
+ (AVCaptionRegion *)appleITTLeftRegion {
    return [self mineRegion:@"left" x:0 y:0 width:15 height:100 vertical:YES alignment:AVCaptionRegionDisplayAlignmentBefore];
}
+ (AVCaptionRegion *)appleITTRightRegion {
    return [self mineRegion:@"right" x:85 y:0 width:15 height:100 vertical:YES alignment:AVCaptionRegionDisplayAlignmentBefore];
}
+ (AVCaptionRegion *)subRipTextBottomRegion {
    return [self mineRegion:nil x:0 y:0 width:100 height:100 vertical:NO alignment:AVCaptionRegionDisplayAlignmentAfter];
}
- (id)mineCopyWithClass:(Class)cls {
    AVCaptionRegion *result = [cls new];
    result->_identifier = [_identifier copy];
    result->_origin = _origin;
    result->_size = _size;
    result->_scroll = _scroll;
    result->_displayAlignment = _displayAlignment;
    result->_writingMode = _writingMode;
    return result;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self isMemberOfClass:AVCaptionRegion.class] ? [self retain] : [self mineCopyWithClass:AVCaptionRegion.class];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    if (_identifier) invalid(@"Cannot mutably copy an identified caption region");
    return [self mineCopyWithClass:AVMutableCaptionRegion.class];
}
- (BOOL)isEqual:(id)value {
    checkRegion(_origin, _size, YES);
    if (value == self) return YES;
    if (![value isKindOfClass:AVCaptionRegion.class]) return NO;
    AVCaptionRegion *other = value;
    AVCaptionPoint origin = other.origin;
    AVCaptionSize size = other.size;
    checkRegion(origin, size, YES);
    if (_identifier || other.identifier) return [_identifier isEqual:other.identifier];
    return sameDimension(_origin.x, origin.x) && sameDimension(_origin.y, origin.y) &&
           sameDimension(_size.width, size.width) && sameDimension(_size.height, size.height);
}
- (NSUInteger)hash {
    if (_identifier) return _identifier.hash;
    AVCaptionDimension dimensions[] = {_origin.x, _origin.y, _size.width, _size.height};
    NSUInteger hash = 0;
    for (unsigned i = 0; i < 4; i++) {
        AVCaptionDimension d = dimensions[i];
        hash = hash * 31 + d.units;
        if (d.units != AVCaptionUnitsTypeUnspecified) hash = hash * 31 + [@(d.value) hash];
    }
    return hash;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    checkRegion(_origin, _size, YES);
    [coder encodeObject:_identifier forKey:@"identifier"];
    encodeDimension(coder, @"x", _origin.x);
    encodeDimension(coder, @"y", _origin.y);
    encodeDimension(coder, @"width", _size.width);
    encodeDimension(coder, @"height", _size.height);
    [coder encodeInteger:_scroll forKey:@"scroll"];
    [coder encodeInteger:_writingMode forKey:@"writingMode"];
    [coder encodeInteger:_displayAlignment forKey:@"displayAlignment"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _identifier = [[coder decodeObjectOfClass:NSString.class forKey:@"identifier"] copy];
        _origin = AVCaptionPointMake(decodeDimension(coder, @"x"), decodeDimension(coder, @"y"));
        _size = AVCaptionSizeMake(decodeDimension(coder, @"width"), decodeDimension(coder, @"height"));
        checkRegion(_origin, _size, YES);
        _scroll = [coder decodeIntegerForKey:@"scroll"];
        _writingMode = [coder decodeIntegerForKey:@"writingMode"];
        _displayAlignment = [coder decodeIntegerForKey:@"displayAlignment"];
    }
    return self;
}
- (void)dealloc { [_identifier release]; [super dealloc]; }
@end

@implementation AVMutableCaptionRegion
@dynamic origin, size, scroll, writingMode, displayAlignment;

- (instancetype)initWithIdentifier:(NSString *)identifier {
    if ((self = [super init])) _identifier = [identifier copy];
    return self;
}
- (void)setOrigin:(AVCaptionPoint)value { _origin = value; }
- (void)setSize:(AVCaptionSize)value { _size = value; }
- (void)setScroll:(AVCaptionRegionScroll)value { _scroll = value; }
- (void)setWritingMode:(AVCaptionRegionWritingMode)value { _writingMode = value; }
- (void)setDisplayAlignment:(AVCaptionRegionDisplayAlignment)value { _displayAlignment = value; }
@end

@implementation AVCaptionRuby
@synthesize text = _text, position = _position, alignment = _alignment;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithText:(NSString *)text {
    return [self initWithText:text position:AVCaptionRubyPositionBefore alignment:AVCaptionRubyAlignmentDistributeSpaceBetween];
}
- (instancetype)initWithText:(NSString *)text position:(AVCaptionRubyPosition)position alignment:(AVCaptionRubyAlignment)alignment {
    if (!text) invalid(@"Missing ruby text");
    if ((self = [super init])) {
        _text = [text copy];
        _position = position;
        _alignment = alignment;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (BOOL)isEqual:(id)value {
    if (![value isKindOfClass:AVCaptionRuby.class]) return NO;
    AVCaptionRuby *other = value;
    return _position == other.position && _alignment == other.alignment && [_text isEqual:other.text];
}
- (NSUInteger)hash { return _text.hash ^ (_position << 8) ^ _alignment; }
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_text forKey:@"text"];
    [coder encodeInteger:_position forKey:@"position"];
    [coder encodeInteger:_alignment forKey:@"alignment"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithText:[coder decodeObjectOfClass:NSString.class forKey:@"text"]
                     position:[coder decodeIntegerForKey:@"position"] alignment:[coder decodeIntegerForKey:@"alignment"]];
}
- (void)dealloc { [_text release]; [super dealloc]; }
@end

/* CGColor follows Create/Copy ownership and need not implement keyed coding. */
@interface MineAVCaptionColor : NSObject <NSSecureCoding> {
    CGColorRef _color;
    id _space;
    NSArray *_components;
}
- (instancetype)initWithColor:(CGColorRef)color;
- (CGColorRef)copyColor;
@end

@implementation MineAVCaptionColor
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithColor:(CGColorRef)color {
    if (!color) invalid(@"Missing caption color");
    if ((self = [super init])) {
        _color = CGColorRetain(color);
        CGColorSpaceRef space = CGColorGetColorSpace(color);
        _space = (id)CGColorSpaceCopyName(space);
        if (!_space) _space = (id)CGColorSpaceCopyICCData(space);
        const CGFloat *components = CGColorGetComponents(color);
        size_t count = CGColorGetNumberOfComponents(color);
        NSMutableArray *values = [NSMutableArray arrayWithCapacity:count];
        for (size_t i = 0; i < count; i++) [values addObject:@(components[i])];
        _components = [values copy];
    }
    return self;
}
- (CGColorRef)copyColor { return CGColorRetain(_color); }
- (BOOL)isEqual:(id)other {
    if (other == self) return YES;
    if (![other isKindOfClass:MineAVCaptionColor.class]) return NO;
    MineAVCaptionColor *value = other;
    return [_space isEqual:value->_space] && [_components isEqual:value->_components];
}
- (NSUInteger)hash { return [_space hash] ^ _components.hash; }
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!_space) invalid(@"Caption color has no named space or ICC profile");
    [coder encodeObject:_space forKey:@"space"];
    [coder encodeObject:_components forKey:@"components"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    id identifier = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSString.class, NSData.class, nil] forKey:@"space"];
    NSArray *parts = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, nil] forKey:@"components"];
    if (![parts isKindOfClass:NSArray.class] || !parts.count || parts.count > 5) invalidArchive();
    CGFloat values[5]; /* Grayscale, RGB or CMYK, with alpha. */
    for (NSUInteger i = 0; i < parts.count; i++) {
        if (![parts[i] isKindOfClass:NSNumber.class]) invalidArchive();
        values[i] = [parts[i] doubleValue];
    }
    CGColorSpaceRef space = NULL;
    if ([identifier isKindOfClass:NSString.class]) space = CGColorSpaceCreateWithName((CFStringRef)identifier);
    if ([identifier isKindOfClass:NSData.class]) space = CGColorSpaceCreateWithICCData((CFDataRef)identifier);
    if (!space) invalidArchive();
    CGColorRef color = NULL;
    if (parts.count == CGColorSpaceGetNumberOfComponents(space) + 1) color = CGColorCreate(space, values);
    CGColorSpaceRelease(space);
    if (!color) invalidArchive();
    self = [self initWithColor:color];
    CGColorRelease(color);
    return self;
}
- (void)dealloc { CGColorRelease(_color); [_space release]; [_components release]; [super dealloc]; }
@end

static NSString *const textColor = @"textColor", *const backgroundColor = @"backgroundColor";
static NSString *const weight = @"fontWeight", *const style = @"fontStyle", *const decoration = @"decoration";
static NSString *const combine = @"textCombine", *const ruby = @"ruby";

@interface AVCaption () {
@protected
    NSMutableAttributedString *_content;
    CMTimeRange _timeRange;
    AVCaptionRegion *_region;
    AVCaptionAnimation _animation;
    AVCaptionTextAlignment _textAlignment;
}
@end

@implementation AVCaption
@synthesize timeRange = _timeRange, region = _region, animation = _animation, textAlignment = _textAlignment;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithText:(NSString *)text timeRange:(CMTimeRange)timeRange {
    if ((self = [super init])) {
        _content = [[NSMutableAttributedString alloc] initWithString:text];
        _timeRange = timeRange;
    }
    return self;
}
- (NSString *)text { return _content.string; }
- (id)mineValue:(NSString *)key atIndex:(NSInteger)index range:(NSRange *)range {
    return [_content attribute:key atIndex:(NSUInteger)index longestEffectiveRange:range inRange:NSMakeRange(0, _content.length)];
}
- (CGColorRef)textColorAtIndex:(NSInteger)i range:(NSRange *)range {
    return [[self mineValue:textColor atIndex:i range:range] copyColor];
}
- (CGColorRef)backgroundColorAtIndex:(NSInteger)i range:(NSRange *)range {
    return [[self mineValue:backgroundColor atIndex:i range:range] copyColor];
}
- (AVCaptionFontWeight)fontWeightAtIndex:(NSInteger)i range:(NSRange *)range {
    return [[self mineValue:weight atIndex:i range:range] integerValue];
}
- (AVCaptionFontStyle)fontStyleAtIndex:(NSInteger)i range:(NSRange *)range {
    return [[self mineValue:style atIndex:i range:range] integerValue];
}
- (AVCaptionDecoration)decorationAtIndex:(NSInteger)i range:(NSRange *)range {
    return [[self mineValue:decoration atIndex:i range:range] unsignedIntegerValue];
}
- (AVCaptionTextCombine)textCombineAtIndex:(NSInteger)i range:(NSRange *)range {
    return [[self mineValue:combine atIndex:i range:range] integerValue];
}
- (AVCaptionRuby *)rubyAtIndex:(NSInteger)i range:(NSRange *)range {
    return [self mineValue:ruby atIndex:i range:range];
}
- (id)mineCopyWithClass:(Class)cls {
    AVCaption *value = [[cls alloc] initWithText:self.text timeRange:_timeRange];
    [value->_content setAttributedString:_content];
    value->_region = [_region copy];
    value->_animation = _animation;
    value->_textAlignment = _textAlignment;
    return value;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self isMemberOfClass:AVCaption.class] ? [self retain] : [self mineCopyWithClass:AVCaption.class];
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [self mineCopyWithClass:AVMutableCaption.class]; }
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.text forKey:@"text"];
    CFDictionaryRef time = CMTimeRangeCopyAsDictionary(_timeRange, NULL);
    [coder encodeObject:(id)time forKey:@"timeRange"];
    CFRelease(time);
    [coder encodeObject:_region forKey:@"region"];
    [coder encodeInteger:_animation forKey:@"animation"];
    [coder encodeInteger:_textAlignment forKey:@"textAlignment"];
    NSMutableArray *runs = [NSMutableArray array];
    for (NSUInteger i = 0; i < _content.length;) {
        NSRange r;
        NSDictionary *attributes = [_content attributesAtIndex:i effectiveRange:&r];
        if (attributes.count) [runs addObject:@[@(r.location), @(r.length), attributes]];
        i = NSMaxRange(r);
    }
    [coder encodeObject:runs forKey:@"styles"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSSet *timeClasses = [NSSet setWithObjects:NSDictionary.class, NSString.class, NSNumber.class, nil];
    NSDictionary *time = [coder decodeObjectOfClasses:timeClasses forKey:@"timeRange"];
    NSString *text = [coder decodeObjectOfClass:NSString.class forKey:@"text"];
    if (![text isKindOfClass:NSString.class] || ![time isKindOfClass:NSDictionary.class]) invalidArchive();
    if ((self = [self initWithText:text timeRange:CMTimeRangeMakeFromDictionary((CFDictionaryRef)time)])) {
        _region = [[coder decodeObjectOfClass:AVCaptionRegion.class forKey:@"region"] copy];
        _animation = [coder decodeIntegerForKey:@"animation"];
        _textAlignment = [coder decodeIntegerForKey:@"textAlignment"];
        NSSet *classes = [NSSet setWithObjects:NSArray.class, NSDictionary.class, NSNumber.class, NSString.class,
                                               MineAVCaptionColor.class, AVCaptionRuby.class, nil];
        NSArray *runs = [coder decodeObjectOfClasses:classes forKey:@"styles"];
        if (![runs isKindOfClass:NSArray.class]) invalidArchive();
        NSUInteger end = 0;
        for (NSArray *run in runs) {
            if (![run isKindOfClass:NSArray.class] || run.count != 3 ||
                ![run[0] isKindOfClass:NSNumber.class] || ![run[1] isKindOfClass:NSNumber.class] ||
                ![run[2] isKindOfClass:NSDictionary.class]) invalidArchive();
            NSRange r = NSMakeRange([run[0] unsignedIntegerValue], [run[1] unsignedIntegerValue]);
            if (!r.length || r.location < end || r.location > text.length || r.length > text.length - r.location) invalidArchive();
            NSDictionary *attributes = run[2];
            for (NSString *key in attributes) {
                Class expected;
                if ([key isEqual:textColor] || [key isEqual:backgroundColor]) expected = MineAVCaptionColor.class;
                else if ([key isEqual:ruby]) expected = AVCaptionRuby.class;
                else if ([key isEqual:weight] || [key isEqual:style] || [key isEqual:combine] || [key isEqual:decoration]) expected = NSNumber.class;
                else { invalidArchive(); return nil; }
                if (![attributes[key] isKindOfClass:expected]) invalidArchive();
            }
            [_content addAttributes:attributes range:r];
            end = NSMaxRange(r);
        }
    }
    return self;
}
- (void)dealloc { [_content release]; [_region release]; [super dealloc]; }
@end

@implementation AVMutableCaption
@dynamic text, timeRange, region, animation, textAlignment;
- (void)setText:(NSString *)value {
    NSMutableAttributedString *fresh = [[NSMutableAttributedString alloc] initWithString:value];
    [_content release]; _content = fresh;
}
- (void)setTimeRange:(CMTimeRange)value { _timeRange = value; }
- (void)setRegion:(AVCaptionRegion *)value {
    if (value) checkRegion(value.origin, value.size, NO);
    AVCaptionRegion *fresh = [value copy];
    [_region release]; _region = fresh;
}
- (void)setAnimation:(AVCaptionAnimation)value { _animation = value; }
- (void)setTextAlignment:(AVCaptionTextAlignment)value {
    if (value < AVCaptionTextAlignmentStart || value > AVCaptionTextAlignmentRight) invalid(@"Invalid caption alignment");
    _textAlignment = value;
}
- (void)mineSet:(id)value key:(NSString *)key range:(NSRange)r {
    if (value) [_content addAttribute:key value:value range:r];
    else [_content removeAttribute:key range:r];
}
- (void)setTextColor:(CGColorRef)value inRange:(NSRange)r {
    [self mineSet:[[[MineAVCaptionColor alloc] initWithColor:value] autorelease] key:textColor range:r];
}
- (void)setBackgroundColor:(CGColorRef)value inRange:(NSRange)r {
    [self mineSet:[[[MineAVCaptionColor alloc] initWithColor:value] autorelease] key:backgroundColor range:r];
}
- (void)setFontWeight:(AVCaptionFontWeight)v inRange:(NSRange)r { [self mineSet:v ? @(v) : nil key:weight range:r]; }
- (void)setFontStyle:(AVCaptionFontStyle)v inRange:(NSRange)r { [self mineSet:v ? @(v) : nil key:style range:r]; }
- (void)setDecoration:(AVCaptionDecoration)v inRange:(NSRange)r { [self mineSet:v ? @(v) : nil key:decoration range:r]; }
- (void)setTextCombine:(AVCaptionTextCombine)v inRange:(NSRange)r { [self mineSet:v ? @(v) : nil key:combine range:r]; }
- (void)setRuby:(AVCaptionRuby *)value inRange:(NSRange)r { [self mineSet:value key:ruby range:r]; }
- (void)removeTextColorInRange:(NSRange)r { [_content removeAttribute:textColor range:r]; }
- (void)removeBackgroundColorInRange:(NSRange)r { [_content removeAttribute:backgroundColor range:r]; }
- (void)removeFontWeightInRange:(NSRange)r { [_content removeAttribute:weight range:r]; }
- (void)removeFontStyleInRange:(NSRange)r { [_content removeAttribute:style range:r]; }
- (void)removeDecorationInRange:(NSRange)r { [_content removeAttribute:decoration range:r]; }
- (void)removeTextCombineInRange:(NSRange)r { [_content removeAttribute:combine range:r]; }
- (void)removeRubyInRange:(NSRange)r { [_content removeAttribute:ruby range:r]; }
@end
