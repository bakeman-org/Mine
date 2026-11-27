/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSAttributedString.h>
#import <Foundation/NSCoder.h>
@interface MineAttributeRun : NSObject {
  @public
    NSUInteger length;
    NSDictionary *attributes;
}
@end
@implementation MineAttributeRun
- (void)dealloc {
    [attributes release];
    [super dealloc];
}
@end
static BOOL equal(id a, id b) {
    return a == b || [a isEqual:b];
}
static void invalidAttributedArchive(NSString *reason) {
    mineRaise(NSInvalidUnarchiveOperationException, reason);
}
static NSUInteger readRunInteger(NSData *data, NSUInteger *offset) {
    const uint8_t *bytes = data.bytes;
    NSUInteger result = 0, shift = 0;
    while (*offset < data.length) {
        uint8_t byte = bytes[(*offset)++];
        NSUInteger payload = byte & 0x7f;
        if (shift >= sizeof(NSUInteger) * 8 || payload > (SIZE_MAX >> shift))
            invalidAttributedArchive(@"Attributed string run integer overflows");
        result |= payload << shift;
        if (!(byte & 0x80))
            return result;
        shift += 7;
    }
    invalidAttributedArchive(@"Truncated attributed string run integer");
    return 0;
}
static void checkAttributeDictionary(id attributes) {
    if (![attributes isKindOfClass:NSDictionary.class])
        invalidAttributedArchive(@"Invalid attributed string attributes");
    for (id key in attributes)
        if (![key isKindOfClass:NSString.class])
            invalidAttributedArchive(@"Invalid attributed string attribute name");
}
static void appendRun(NSMutableArray *out, NSDictionary *attrs, NSUInteger n) {
    if (!n)
        return;
    MineAttributeRun *last = out.lastObject;
    if (last && equal(last->attributes, attrs)) {
        last->length += n;
        return;
    }
    MineAttributeRun *run = [MineAttributeRun new];
    run->attributes = [attrs copy];
    run->length = n;
    [out addObject:run];
    [run release];
}
static void appendRange(NSMutableArray *out, NSAttributedString *source, NSRange range) {
    mineCheckRange(range, source.length);
    NSUInteger end = NSMaxRange(range);
    for (NSUInteger i = range.location; i < end;) {
        NSRange actual;
        NSDictionary *attrs = [source attributesAtIndex:i effectiveRange:&actual];
        if (!NSLocationInRange(i, actual))
            mineRaise(NSInternalInconsistencyException,
                      @"Invalid effective range in attributed string");
        NSUInteger stop = NSMaxRange(actual);
        if (stop > end)
            stop = end;
        appendRun(out, attrs, stop - i);
        i = stop;
    }
}
@interface NSAttributedString () {
  @protected
    NSString *_text;
    NSArray *_runs;
}
- (instancetype)mineInit:(NSString *)text runs:(NSArray *)runs;
@end
@implementation NSAttributedString
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding)
        invalidAttributedArchive(@"Unkeyed attributed string coding is unsupported");
    NSString *text = [coder decodeObjectOfClass:NSString.class forKey:@"NSString"];
    if (![text isKindOfClass:NSString.class])
        invalidAttributedArchive(@"Missing attributed string characters");
    id attributes = [coder decodeObjectForKey:@"NSAttributes"];
    NSData *info = [coder decodeObjectOfClass:NSData.class forKey:@"NSAttributeInfo"];
    NSMutableArray *runs = [NSMutableArray array];
    if (!info) {
        if (!attributes && !text.length)
            return [self mineInit:text runs:runs];
        checkAttributeDictionary(attributes);
        appendRun(runs, attributes, text.length);
    } else {
        if (![info isKindOfClass:NSData.class] ||
            ![attributes isKindOfClass:NSArray.class])
            invalidAttributedArchive(@"Invalid attributed string run table");
        for (id dictionary in attributes)
            checkAttributeDictionary(dictionary);
        NSUInteger offset = 0, position = 0;
        while (position < text.length) {
            NSUInteger length = readRunInteger(info, &offset);
            NSUInteger index = readRunInteger(info, &offset);
            if (!length || length > text.length - position || index >= [attributes count])
                invalidAttributedArchive(@"Attributed string run is outside its table or text");
            appendRun(runs, attributes[index], length);
            position += length;
        }
        if (offset != info.length)
            invalidAttributedArchive(@"Attributed string run data has trailing bytes");
    }
    return [self mineInit:text runs:runs];
}
+ (instancetype)attributedStringWithString:(NSString *)s {
    return [[[self alloc] initWithString:s] autorelease];
}
- (instancetype)init {
    return [self initWithString:@""];
}
- (instancetype)initWithString:(NSString *)s {
    return [self initWithString:s attributes:nil];
}
- (instancetype)initWithString:(NSString *)s attributes:(NSDictionary *)a {
    if (!s) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing attributed string");
    }
    NSMutableArray *runs = [NSMutableArray array];
    appendRun(runs, a ?: @{}, s.length);
    return [self mineInit:s runs:runs];
}
- (instancetype)initWithAttributedString:(NSAttributedString *)s {
    if (!s) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing attributed string");
    }
    NSMutableArray *runs = [NSMutableArray array];
    appendRange(runs, s, NSMakeRange(0, s.length));
    return [self mineInit:s.string runs:runs];
}
- (instancetype)mineInit:(NSString *)s runs:(NSArray *)runs {
    if ((self = [super init])) {
        _text = [s copy];
        _runs = [runs copy];
    }
    return self;
}
- (NSString *)string {
    return _text;
}
- (NSUInteger)length {
    return self.string.length;
}
- (NSDictionary *)attributesAtIndex:(NSUInteger)i effectiveRange:(NSRange *)range {
    mineCheckRange(NSMakeRange(i, 1), self.length);
    NSUInteger start = 0;
    for (MineAttributeRun *run in _runs) {
        if (i - start < run->length) {
            if (range)
                *range = NSMakeRange(start, run->length);
            return run->attributes;
        }
        start += run->length;
    }
    mineRaise(NSInternalInconsistencyException, @"Missing attribute run");
}
- (id)attribute:(NSString *)key atIndex:(NSUInteger)i effectiveRange:(NSRange *)range {
    if (!key)
        mineRaise(NSInvalidArgumentException, @"Missing attribute name");
    return [[self attributesAtIndex:i effectiveRange:range] objectForKey:key];
}
- (id)mineAttribute:(NSString *)key at:(NSUInteger)i longest:(NSRange *)out within:(NSRange)limit {
    mineCheckRange(limit, self.length);
    if (!NSLocationInRange(i, limit))
        mineRaise(NSRangeException, @"Character is outside attribute limit");
    NSRange span;
    NSDictionary *attrs = [self attributesAtIndex:i effectiveRange:&span];
    id value = key ? [attrs objectForKey:key] : attrs;
    if (out) {
        NSUInteger lo = span.location, hi = NSMaxRange(span);
        while (lo > limit.location) {
            NSRange r;
            NSDictionary *a = [self attributesAtIndex:lo - 1 effectiveRange:&r];
            if (!equal(value, key ? a[key] : a))
                break;
            lo = r.location;
        }
        while (hi < NSMaxRange(limit)) {
            NSRange r;
            NSDictionary *a = [self attributesAtIndex:hi effectiveRange:&r];
            if (!equal(value, key ? a[key] : a))
                break;
            hi = NSMaxRange(r);
        }
        *out = NSIntersectionRange(NSMakeRange(lo, hi - lo), limit);
    }
    return value;
}
- (NSDictionary *)attributesAtIndex:(NSUInteger)i
              longestEffectiveRange:(NSRange *)out
                            inRange:(NSRange)r {
    return [self mineAttribute:nil at:i longest:out within:r];
}
- (id)attribute:(NSString *)key
                  atIndex:(NSUInteger)i
    longestEffectiveRange:(NSRange *)out
                  inRange:(NSRange)r {
    if (!key)
        mineRaise(NSInvalidArgumentException, @"Missing attribute name");
    return [self mineAttribute:key at:i longest:out within:r];
}
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)r {
    NSMutableArray *runs = [NSMutableArray array];
    appendRange(runs, self, r);
    return [[[NSAttributedString alloc] mineInit:[self.string substringWithRange:r]
                                            runs:runs] autorelease];
}
- (void)mineEnumerate:(NSString *)key
                range:(NSRange)r
              options:(NSUInteger)o
                block:(void (^)(id, NSRange, BOOL *))b {
    mineCheckRange(r, self.length);
    if (!b)
        return;
    BOOL reverse = (o & NSAttributedStringEnumerationReverse) != 0, stop = NO;
    NSUInteger lo = r.location, hi = NSMaxRange(r);
    while (lo < hi && !stop) {
        NSUInteger i = reverse ? hi - 1 : lo, oldLength = self.length;
        NSRange run, remaining = NSMakeRange(lo, hi - lo);
        id value;
        if (o & NSAttributedStringEnumerationLongestEffectiveRangeNotRequired) {
            NSDictionary *a = [self attributesAtIndex:i effectiveRange:&run];
            value = key ? a[key] : a;
            run = NSIntersectionRange(run, remaining);
        } else
            value = [self mineAttribute:key at:i longest:&run within:remaining];
        b(value, run, &stop);
        if (reverse) {
            hi = run.location;
            continue;
        }
        NSUInteger newLength = self.length;
        hi = hi - oldLength + newLength;
        lo = NSMaxRange(run) - oldLength + newLength;
    }
}
- (void)enumerateAttributesInRange:(NSRange)r
                           options:(NSUInteger)o
                        usingBlock:(void (^)(NSDictionary *, NSRange, BOOL *))b {
    [self mineEnumerate:nil range:r options:o block:(void (^)(id, NSRange, BOOL *))b];
}
- (void)enumerateAttribute:(NSString *)key
                   inRange:(NSRange)r
                   options:(NSUInteger)o
                usingBlock:(void (^)(id, NSRange, BOOL *))b {
    if (!key)
        mineRaise(NSInvalidArgumentException, @"Missing attribute name");
    [self mineEnumerate:key range:r options:o block:b];
}
- (BOOL)isEqualToAttributedString:(NSAttributedString *)other {
    if (!other || ![self.string isEqual:other.string])
        return NO;
    for (NSUInteger i = 0; i < self.length;) {
        NSRange a, b;
        id x = [self attributesAtIndex:i effectiveRange:&a], y = [other attributesAtIndex:i
                                                                           effectiveRange:&b];
        if (!equal(x, y))
            return NO;
        i = NSMaxRange(a) < NSMaxRange(b) ? NSMaxRange(a) : NSMaxRange(b);
    }
    return YES;
}
- (BOOL)isEqual:(id)o {
    return o == self ||
           ([o isKindOfClass:NSAttributedString.class] && [self isEqualToAttributedString:o]);
}
- (NSUInteger)hash {
    return self.string.hash;
}
- (NSString *)description {
    return self.string;
}
- (id)copyWithZone:(NSZone *)z {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)z {
    return [[NSMutableAttributedString alloc] initWithAttributedString:self];
}
- (void)dealloc {
    [_text release];
    [_runs release];
    [super dealloc];
}
@end
@interface MineAttributedText : NSMutableString
@property(retain) NSMutableAttributedString *owner;
@end
@implementation MineAttributedText
- (NSUInteger)length {
    return _owner.length;
}
- (unichar)characterAtIndex:(NSUInteger)i {
    return [_owner.string characterAtIndex:i];
}
- (void)getCharacters:(unichar *)p range:(NSRange)r {
    [_owner.string getCharacters:p range:r];
}
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)s {
    [_owner replaceCharactersInRange:r withString:s];
}
- (void)dealloc {
    [_owner release];
    [super dealloc];
}
@end
@implementation NSMutableAttributedString {
    NSUInteger _editing;
}
- (NSMutableString *)mutableString {
    MineAttributedText *s = [[[MineAttributedText alloc] init] autorelease];
    s.owner = self;
    return s;
}
- (id)copyWithZone:(NSZone *)z {
    return [[NSAttributedString alloc] initWithAttributedString:self];
}
- (void)mineDidEdit {}
- (void)mineTransform:(NSRange)range block:(NSDictionary * (^)(NSDictionary *))change {
    mineCheckRange(range, self.length);
    if (!range.length)
        return;
    NSMutableArray *updated = [NSMutableArray array];
    NSUInteger end = NSMaxRange(range), position = 0;
    for (MineAttributeRun *run in _runs) {
        NSUInteger stop = position + run->length;
        if (stop <= range.location || position >= end)
            appendRun(updated, run->attributes, run->length);
        else {
            NSUInteger begin = position < range.location ? range.location : position,
                       last = stop > end ? end : stop;
            appendRun(updated, run->attributes, begin - position);
            appendRun(updated, change(run->attributes), last - begin);
            appendRun(updated, run->attributes, stop - last);
        }
        position = stop;
    }
    NSArray *old = _runs;
    _runs = [updated copy];
    [old release];
    [self mineDidEdit];
}
- (void)setAttributes:(NSDictionary *)a range:(NSRange)r {
    [self mineTransform:r
                  block:^NSDictionary *(NSDictionary *old) {
                    return a ?: @{};
                  }];
}
- (void)addAttributes:(NSDictionary *)a range:(NSRange)r {
    [self mineTransform:r
                  block:^NSDictionary *(NSDictionary *old) {
                    NSMutableDictionary *combined = [[old mutableCopy] autorelease];
                    [combined addEntriesFromDictionary:a];
                    return combined;
                  }];
}
- (void)addAttribute:(NSString *)key value:(id)value range:(NSRange)r {
    if (!key || !value)
        mineRaise(NSInvalidArgumentException, @"Missing attribute");
    [self addAttributes:@{key : value} range:r];
}
- (void)removeAttribute:(NSString *)key range:(NSRange)r {
    if (!key)
        mineRaise(NSInvalidArgumentException, @"Missing attribute name");
    [self mineTransform:r
                  block:^NSDictionary *(NSDictionary *old) {
                    NSMutableDictionary *d = [[old mutableCopy] autorelease];
                    [d removeObjectForKey:key];
                    return d;
                  }];
}
- (void)replaceCharactersInRange:(NSRange)r withAttributedString:(NSAttributedString *)s {
    mineCheckRange(r, self.length);
    if (!s)
        mineRaise(NSInvalidArgumentException, @"Missing replacement");
    NSMutableArray *updated = [NSMutableArray array];
    appendRange(updated, self, NSMakeRange(0, r.location));
    appendRange(updated, s, NSMakeRange(0, s.length));
    NSUInteger end = NSMaxRange(r);
    appendRange(updated, self, NSMakeRange(end, self.length - end));
    NSString *text = [[self.string stringByReplacingCharactersInRange:r withString:s.string] copy];
    NSArray *runs = [updated copy];
    [_text release];
    [_runs release];
    _text = text;
    _runs = runs;
    [self mineDidEdit];
}
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)s {
    mineCheckRange(r, self.length);
    NSDictionary *a = nil;
    if (self.length) {
        NSUInteger index = r.length ? r.location : r.location ? r.location - 1 : 0;
        a = [self attributesAtIndex:index effectiveRange:NULL];
    }
    [self replaceCharactersInRange:r
              withAttributedString:[[[NSAttributedString alloc] initWithString:s
                                                                    attributes:a] autorelease]];
}
- (void)deleteCharactersInRange:(NSRange)r {
    [self replaceCharactersInRange:r withString:@""];
}
- (void)insertAttributedString:(NSAttributedString *)s atIndex:(NSUInteger)i {
    [self replaceCharactersInRange:NSMakeRange(i, 0) withAttributedString:s];
}
- (void)appendAttributedString:(NSAttributedString *)s {
    [self insertAttributedString:s atIndex:self.length];
}
- (void)setAttributedString:(NSAttributedString *)s {
    [self replaceCharactersInRange:NSMakeRange(0, self.length) withAttributedString:s];
}
- (void)beginEditing {
    _editing++;
}
- (void)endEditing {
    if (!_editing)
        mineRaise(NSInternalInconsistencyException, @"Unbalanced attributed string edit");
    _editing--;
}
@end
