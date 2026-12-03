/* SPDX-License-Identifier: MIT -- independent metadata identities and owned values. */
#import <AVFoundation/AVFoundation.h>
#import "MineAVMetadataInternal.h"
#include <dispatch/dispatch.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

AVMetadataKeySpace const AVMetadataKeySpaceiTunes = @"itsk";
AVMetadataKeySpace const AVMetadataKeySpaceQuickTimeUserData = @"udta";
AVMetadataKeySpace const AVMetadataKeySpaceID3 = @"id3";
AVMetadataKeySpace const AVMetadataKeySpaceISOUserData = @"uiso";
AVMetadataFormat const AVMetadataFormatiTunesMetadata = @"com.apple.itunes";
AVMetadataFormat const AVMetadataFormatQuickTimeMetadata = @"com.apple.quicktime.mdta";
AVMetadataFormat const AVMetadataFormatQuickTimeUserData = @"com.apple.quicktime.udta";
AVMetadataFormat const AVMetadataFormatID3Metadata = @"org.id3";
AVMetadataFormat const AVMetadataFormatISOUserData = @"org.mp4ra";
AVMetadataFormat const AVMetadataFormatUnknown = @"public.unknown";
AVMetadataIdentifier const AVMetadataIdentifierQuickTimeMetadataCreationDate = @"mdta/com.apple.quicktime.creationdate";
AVMetadataIdentifier const AVMetadataIdentifierQuickTimeMetadataMake = @"mdta/com.apple.quicktime.make";
AVMetadataIdentifier const AVMetadataIdentifierQuickTimeMetadataModel = @"mdta/com.apple.quicktime.model";
AVMetadataIdentifier const AVMetadataIdentifierQuickTimeUserDataTaggedCharacteristic = @"udta/tagc";
AVMetadataIdentifier const AVMetadataIdentifieriTunesMetadataCoverArt = @"itsk/covr";
AVMetadataKey const AVMetadata3GPUserDataKeyLocation = @"loci";
AVMetadataKey const AVMetadataQuickTimeMetadataKeyAuthor = @"com.apple.quicktime.author";
AVMetadataKey const AVMetadataQuickTimeMetadataKeyLocationISO6709 = @"com.apple.quicktime.location.ISO6709";
AVMetadataKey const AVMetadataQuickTimeMetadataKeyMake = @"com.apple.quicktime.make";
AVMetadataKey const AVMetadataQuickTimeMetadataKeyModel = @"com.apple.quicktime.model";
AVMetadataKey const AVMetadataQuickTimeMetadataKeyContentIdentifier = @"com.apple.quicktime.content.identifier";
AVMetadataKey const AVMetadataQuickTimeUserDataKeyCreationDate = @"©day";
AVMetadataKey const AVMetadataQuickTimeUserDataKeyTaggedCharacteristic = @"tagc";
#define COMMON(name, value) AVMetadataKey const AVMetadataCommonKey##name = @value
COMMON(Title, "title");
COMMON(Creator, "creator");
COMMON(Subject, "subject");
COMMON(Publisher, "publisher");
COMMON(Contributor, "contributor");
COMMON(CreationDate, "creationDate");
COMMON(LastModifiedDate, "lastModifiedDate");
COMMON(Source, "source");
COMMON(Language, "language");
COMMON(Relation, "relation");
COMMON(Location, "location");
COMMON(Make, "make");
COMMON(Model, "model");
COMMON(Format, "format");
COMMON(Identifier, "identifier");
COMMON(AlbumName, "albumName");
COMMON(Author, "author");
COMMON(Artist, "artist");
COMMON(AlbumArtist, "albumArtist");
#undef COMMON
static void badMetadata(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}
static BOOL spaceValid(NSString *space) {
    if (![space isKindOfClass:NSString.class] || !space.length || space.length > 4)
        return NO;
    for (NSUInteger i = 0; i < space.length; ++i) {
        unichar c = [space characterAtIndex:i];
        if (c < 0x21 || c > 0x7e || c == '/' || c == '%')
            return NO;
    }
    return YES;
}
static int digit(unsigned c) {
    return c >= '0' && c <= '9'   ? c - '0'
           : c >= 'a' && c <= 'f' ? c - 'a' + 10
           : c >= 'A' && c <= 'F' ? c - 'A' + 10
                                  : -1;
}
NSData *mineAVIdentifierBytes(NSString *identifier, NSString **space) {
    if (![identifier isKindOfClass:NSString.class])
        return nil;
    NSRange slash = [identifier rangeOfString:@"/"];
    if (slash.location == NSNotFound || !slash.location || slash.location + 1 >= identifier.length)
        return nil;
    NSString *prefix = [identifier substringToIndex:slash.location];
    if (!spaceValid(prefix))
        return nil;
    NSData *tail =
        [[identifier substringFromIndex:slash.location + 1] dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *p = tail.bytes;
    NSMutableData *bytes = [NSMutableData data];
    for (NSUInteger i = 0; i < tail.length; ++i) {
        unsigned char b = p[i];
        if (b == '%') {
            if (i + 2 >= tail.length)
                return nil;
            int a = digit(p[++i]), c = digit(p[++i]);
            if (a < 0 || c < 0)
                return nil;
            b = (a << 4) | c;
        }
        [bytes appendBytes:&b length:1];
    }
    if (space)
        *space = prefix;
    return bytes;
}
static NSString *keyString(id key) {
    if ([key isKindOfClass:NSString.class])
        return key;
    if ([key isKindOfClass:NSNumber.class]) {
        uint32_t v = [key unsignedIntValue];
        unsigned char bytes[] = {v >> 24, v >> 16, v >> 8, v};
        return [[[NSString alloc] initWithBytes:bytes length:4
                                       encoding:NSISOLatin1StringEncoding] autorelease];
    }
    return nil;
}
static NSString *common(NSString *space, id key) {
    NSString *name = keyString(key);
    if (!name)
        return nil;
    if ([space isEqual:AVMetadataKeySpaceCommon])
        return name;
    if ([space isEqual:AVMetadataKeySpaceQuickTimeMetadata]) {
        NSDictionary *map = @{
            @"com.apple.quicktime.title" : AVMetadataCommonKeyTitle,
            @"com.apple.quicktime.artist" : AVMetadataCommonKeyArtist,
            @"com.apple.quicktime.author" : AVMetadataCommonKeyAuthor,
            @"com.apple.quicktime.album" : AVMetadataCommonKeyAlbumName,
            @"com.apple.quicktime.creationdate" : AVMetadataCommonKeyCreationDate,
            @"com.apple.quicktime.copyright" : AVMetadataCommonKeyCopyrights,
            @"com.apple.quicktime.description" : AVMetadataCommonKeyDescription,
            @"com.apple.quicktime.software" : AVMetadataCommonKeySoftware,
            @"com.apple.quicktime.artwork" : AVMetadataCommonKeyArtwork,
            @"com.apple.quicktime.make" : AVMetadataCommonKeyMake,
            @"com.apple.quicktime.model" : AVMetadataCommonKeyModel,
            @"com.apple.quicktime.location.ISO6709" : AVMetadataCommonKeyLocation
        };
        return map[name];
    }
    if ([space isEqual:AVMetadataKeySpaceiTunes] || [space isEqual:AVMetadataKeySpaceQuickTimeUserData]) {
        NSDictionary *map = @{
            @"©nam" : AVMetadataCommonKeyTitle,
            @"©ART" : AVMetadataCommonKeyArtist,
            @"©aut" : AVMetadataCommonKeyAuthor,
            @"©alb" : AVMetadataCommonKeyAlbumName,
            @"aART" : AVMetadataCommonKeyAlbumArtist,
            @"©cpy" : AVMetadataCommonKeyCopyrights,
            @"cprt" : AVMetadataCommonKeyCopyrights,
            @"©day" : AVMetadataCommonKeyCreationDate,
            @"desc" : AVMetadataCommonKeyDescription,
            @"©des" : AVMetadataCommonKeyDescription,
            @"©swr" : AVMetadataCommonKeySoftware,
            @"©too" : AVMetadataCommonKeySoftware,
            @"©enc" : AVMetadataCommonKeySoftware,
            @"covr" : AVMetadataCommonKeyArtwork,
            @"©mak" : AVMetadataCommonKeyMake,
            @"©mod" : AVMetadataCommonKeyModel,
            @"©xyz" : AVMetadataCommonKeyLocation
        };
        return map[name];
    }
    if ([space isEqual:AVMetadataKeySpaceID3])
        return @{
            @"TIT2" : AVMetadataCommonKeyTitle,
            @"TPE1" : AVMetadataCommonKeyArtist,
            @"TPE2" : AVMetadataCommonKeyAlbumArtist,
            @"TALB" : AVMetadataCommonKeyAlbumName,
            @"TCOP" : AVMetadataCommonKeyCopyrights,
            @"TDRC" : AVMetadataCommonKeyCreationDate,
            @"TYER" : AVMetadataCommonKeyCreationDate,
            @"APIC" : AVMetadataCommonKeyArtwork,
            @"TSSE" : AVMetadataCommonKeySoftware
        }[name];
    return nil;
}
@interface AVMetadataItem (MineStorage)
- (void)mineSetKey:(id)key space:(NSString *)space;
- (void)mineSetField:(NSString *)field value:(id)value;
- (void)mineSetTime:(CMTime)time duration:(BOOL)duration;
@end
@implementation AVMetadataItem {
    id _key, _value;
    NSString *_keySpace, *_dataType, *_language;
    NSDictionary *_extra;
    NSLocale *_locale;
    NSDate *_startDate;
    CMTime _time, _duration;
}
- (instancetype)init {
    if ((self = [super init])) {
        _time = kCMTimeInvalid;
        _duration = kCMTimeInvalid;
    }
    return self;
}
- (id)key {
    return _key;
}
- (NSString *)keySpace {
    return _keySpace;
}
- (id)value {
    return _value;
}
- (NSString *)dataType {
    return _dataType;
}
- (NSDictionary *)extraAttributes {
    return _extra;
}
- (NSLocale *)locale {
    return _locale;
}
- (NSString *)extendedLanguageTag {
    return _language;
}
- (NSDate *)startDate {
    return _startDate;
}
- (CMTime)time {
    return _time;
}
- (CMTime)duration {
    return _duration;
}
- (NSString *)identifier {
    return [AVMetadataItem identifierForKey:_key keySpace:_keySpace];
}
- (NSString *)commonKey {
    return common(_keySpace, _key);
}
- (void)mineSetKey:(id)key space:(NSString *)space {
    id k = [key copy];
    NSString *s = [space copy];
    [_key release];
    _key = k;
    [_keySpace release];
    _keySpace = s;
}
- (void)mineSetField:(NSString *)field value:(id)value {
    id copied = [value copy];
    id *slot = NULL;
    if ([field isEqual:@"value"])
        slot = &_value;
    else if ([field isEqual:@"dataType"])
        slot = (id *)&_dataType;
    else if ([field isEqual:@"extraAttributes"])
        slot = (id *)&_extra;
    else if ([field isEqual:@"locale"])
        slot = (id *)&_locale;
    else if ([field isEqual:@"extendedLanguageTag"])
        slot = (id *)&_language;
    else if ([field isEqual:@"startDate"])
        slot = (id *)&_startDate;
    if (slot) {
        [*slot release];
        *slot = copied;
    } else
        [copied release];
}
- (void)mineSetTime:(CMTime)time duration:(BOOL)duration {
    if (duration)
        _duration = time;
    else
        _time = time;
}
- (NSString *)stringValue {
    if ([_value isKindOfClass:NSString.class])
        return _value;
    if ([_value isKindOfClass:NSNumber.class])
        return [_value stringValue];
    if ([_value isKindOfClass:NSData.class] && [_dataType isEqual:@"com.apple.metadata.datatype.UTF-8"])
        return [[[NSString alloc] initWithData:_value encoding:NSUTF8StringEncoding] autorelease];
    return nil;
}
- (NSNumber *)numberValue {
    if ([_value isKindOfClass:NSNumber.class])
        return _value;
    NSString *string = self.stringValue;
    if (!string.length)
        return nil;
    const char *s = string.UTF8String;
    char *end;
    double value = strtod(s, &end);
    if (end == s)
        return nil;
    while (*end == ' ' || *end == '\t' || *end == '\n' || *end == '\r')
        ++end;
    return *end || !isfinite(value) ? nil : @(value);
}
- (NSData *)dataValue {
    if ([_value isKindOfClass:NSData.class])
        return _value;
    if ([_value isKindOfClass:NSString.class])
        return [_value dataUsingEncoding:NSUTF8StringEncoding];
    return nil;
}
- (NSDate *)dateValue {
    if ([_value isKindOfClass:NSDate.class])
        return _value;
    if (!self.stringValue)
        return nil;
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    for (NSString *format in
         @[ @"yyyy-MM-dd'T'HH:mm:ssXXXXX", @"yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", @"yyyy-MM-dd" ]) {
        f.dateFormat = format;
        NSDate *date = [f dateFromString:self.stringValue];
        if (date)
            return date;
    }
    return nil;
}
- (id)mineCopyMutable:(BOOL)mutable {
    AVMetadataItem *copy = [[(mutable ? AVMutableMetadataItem.class : AVMetadataItem.class) alloc] init];
    [copy mineSetKey:_key space:_keySpace];
    for (NSString *field in
         @[ @"value", @"dataType", @"extraAttributes", @"locale", @"extendedLanguageTag", @"startDate" ])
        [copy mineSetField:field value:[self valueForKey:field]];
    [copy mineSetTime:_time duration:NO];
    [copy mineSetTime:_duration duration:YES];
    return copy;
}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return [self isKindOfClass:AVMutableMetadataItem.class] ? [self mineCopyMutable:NO] : [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    return [self mineCopyMutable:YES];
}
+ (NSString *)identifierForKey:(id)key keySpace:(NSString *)space {
    if (!spaceValid(space))
        return nil;
    NSData *bytes = nil;
    uint8_t code[4];
    if ([key isKindOfClass:NSString.class]) {
        BOOL fourCC = [key length] == 4 && ([space isEqual:AVMetadataKeySpaceiTunes] ||
                                            [space isEqual:AVMetadataKeySpaceQuickTimeUserData]);
        if (fourCC) bytes = [key dataUsingEncoding:NSISOLatin1StringEncoding];
        if (!bytes) bytes = [key dataUsingEncoding:NSUTF8StringEncoding];
    }
    else if ([key isKindOfClass:NSData.class])
        bytes = key;
    else if ([key isKindOfClass:NSNumber.class]) {
        long long signedValue = [key longLongValue];
        if (signedValue < INT32_MIN || signedValue > UINT32_MAX) return nil;
        if (signedValue < 0 && strchr("CSILQ", [key objCType][0])) return nil;
        uint32_t v = (uint32_t)signedValue;
        code[0] = v >> 24;
        code[1] = v >> 16;
        code[2] = v >> 8;
        code[3] = v;
        bytes = [NSData dataWithBytes:code length:4];
    }
    if (!bytes.length)
        return nil;
    NSMutableString *text = [NSMutableString stringWithFormat:@"%@/", space];
    const unsigned char *p = bytes.bytes;
    for (NSUInteger i = 0; i < bytes.length; ++i) {
        unsigned c = p[i];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.' ||
            c == '_' || c == '-')
            [text appendFormat:@"%c", c];
        else
            [text appendFormat:@"%%%02X", c];
    }
    return [[text copy] autorelease];
}
+ (NSString *)keySpaceForIdentifier:(NSString *)identifier {
    NSString *space = nil;
    return mineAVIdentifierBytes(identifier, &space) ? space : nil;
}
+ (id)keyForIdentifier:(NSString *)identifier {
    NSString *space = nil;
    NSData *bytes = mineAVIdentifierBytes(identifier, &space);
    if (!bytes)
        return nil;
    NSString *string = [[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] autorelease];
    if (string)
        return string;
    if (bytes.length == 4 &&
        ([space isEqual:AVMetadataKeySpaceiTunes] || [space isEqual:AVMetadataKeySpaceQuickTimeUserData])) {
        const uint8_t *p = bytes.bytes;
        return @((uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]);
    }
    return bytes;
}
+ (NSArray *)metadataItemsFromArray:(NSArray *)items withKey:(id)key keySpace:(NSString *)space {
    NSMutableArray *result = [NSMutableArray array];
    for (AVMetadataItem *item in items) {
        if (![item isKindOfClass:AVMetadataItem.class])
            continue;
        BOOL matchingSpace =
            !space || [space isEqual:AVMetadataKeySpaceCommon] || [space isEqual:item.keySpace];
        id candidate = [space isEqual:AVMetadataKeySpaceCommon] ? item.commonKey : item.key;
        BOOL matchingKey = !key || [candidate isEqual:key];
        if (!matchingKey && space && ![space isEqual:AVMetadataKeySpaceCommon])
            matchingKey = [[self identifierForKey:candidate keySpace:space]
                isEqual:[self identifierForKey:key keySpace:space]];
        if (matchingSpace && matchingKey && (![space isEqual:AVMetadataKeySpaceCommon] || item.commonKey))
            [result addObject:item];
    }
    return [[result copy] autorelease];
}
+ (NSArray *)metadataItemsFromArray:(NSArray *)items filteredByIdentifier:(NSString *)identifier {
    NSMutableArray *result = [NSMutableArray array];
    for (AVMetadataItem *item in items)
        if ([item isKindOfClass:AVMetadataItem.class] && [item.identifier isEqual:identifier])
            [result addObject:item];
    return [[result copy] autorelease];
}
+ (NSArray *)metadataItemsFromArray:(NSArray *)items withLocale:(NSLocale *)locale {
    NSMutableArray *result = [NSMutableArray array];
    for (AVMetadataItem *item in items)
        if ([item isKindOfClass:AVMetadataItem.class] &&
            (locale ? [item.locale isEqual:locale] : !item.locale))
            [result addObject:item];
    return [[result copy] autorelease];
}
+ (NSArray *)metadataItemsFromArray:(NSArray *)items
    filteredAndSortedAccordingToPreferredLanguages:(NSArray *)languages {
    NSMutableArray *result = [NSMutableArray array];
    NSMutableSet *used = [NSMutableSet set];
    for (NSString *preferred in languages) {
        if (![preferred isKindOfClass:NSString.class])
            continue;
        NSString *language = [[preferred stringByReplacingOccurrencesOfString:@"_"
                                                                   withString:@"-"] lowercaseString];
        for (unsigned pass = 0; pass < 2; ++pass)
            for (AVMetadataItem *item in items) {
                if (![item isKindOfClass:AVMetadataItem.class] || [used containsObject:item])
                    continue;
                NSString *tag =
                    [(item.extendedLanguageTag
                          ?: item.locale.localeIdentifier) stringByReplacingOccurrencesOfString:@"_"
                                                                                     withString:@"-"];
                tag = tag.lowercaseString;
                BOOL match = pass ? ([tag hasPrefix:[language stringByAppendingString:@"-"]] ||
                                     [language hasPrefix:[tag stringByAppendingString:@"-"]])
                                  : [tag isEqual:language];
                if (tag && match) {
                    [result addObject:item];
                    [used addObject:item];
                }
            }
    }
    return [[result copy] autorelease];
}
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError **)error {
    if (error)
        *error = nil;
    if ([@[
            @"key", @"keySpace", @"identifier", @"commonKey", @"value", @"dataType", @"extraAttributes",
            @"locale", @"extendedLanguageTag", @"startDate", @"time", @"duration", @"stringValue",
            @"numberValue", @"dataValue", @"dateValue"
        ] containsObject:key])
        return AVKeyValueStatusLoaded;
    if (error)
        *error = [NSError errorWithDomain:AVFoundationErrorDomain
                                     code:-11838
                                 userInfo:@{NSLocalizedDescriptionKey : @"Unknown metadata property."}];
    return AVKeyValueStatusFailed;
}
- (void)loadValuesAsynchronouslyForKeys:(NSArray *)keys completionHandler:(void (^)(void))handler {
    (void)keys;
    if (handler)
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), handler);
}
- (void)dealloc {
    [_key release];
    [_value release];
    [_keySpace release];
    [_dataType release];
    [_language release];
    [_extra release];
    [_locale release];
    [_startDate release];
    [super dealloc];
}
@end
@implementation AVMutableMetadataItem
@dynamic key, keySpace, identifier, value, dataType, extraAttributes, locale, extendedLanguageTag,
    startDate, time, duration;
+ (instancetype)metadataItem {
    return [[[self alloc] init] autorelease];
}
- (void)setKey:(id)key {
    if (key && ![key conformsToProtocol:@protocol(NSCopying)])
        badMetadata(@"A metadata key must support copying.");
    [self mineSetKey:key space:self.keySpace];
}
- (void)setKeySpace:(NSString *)space {
    if (space && !spaceValid(space))
        badMetadata(@"A metadata key space must contain one to four printable ASCII characters.");
    [self mineSetKey:self.key space:space];
}
- (void)setIdentifier:(NSString *)identifier {
    if (!identifier) {
        [self mineSetKey:nil space:nil];
        return;
    }
    id key = [AVMetadataItem keyForIdentifier:identifier];
    NSString *space = [AVMetadataItem keySpaceForIdentifier:identifier];
    if (!key || !space)
        badMetadata(@"The metadata identifier is malformed.");
    [self mineSetKey:key space:space];
}
- (void)setValue:(id)value {
    if (value && ![value conformsToProtocol:@protocol(NSCopying)])
        badMetadata(@"A metadata value must support copying.");
    [self mineSetField:@"value" value:value];
}
- (void)setDataType:(NSString *)value {
    if (value && ![value isKindOfClass:NSString.class])
        badMetadata(@"A metadata data type must be a string.");
    [self mineSetField:@"dataType" value:value];
}
- (void)setExtraAttributes:(NSDictionary *)value {
    if (value && ![value isKindOfClass:NSDictionary.class])
        badMetadata(@"Metadata extra attributes must be a dictionary.");
    [self mineSetField:@"extraAttributes" value:value];
}
- (void)setLocale:(NSLocale *)value {
    if (value && ![value isKindOfClass:NSLocale.class])
        badMetadata(@"A metadata locale must be an NSLocale.");
    [self mineSetField:@"locale" value:value];
}
- (void)setExtendedLanguageTag:(NSString *)value {
    if (value && ![value isKindOfClass:NSString.class])
        badMetadata(@"A metadata language tag must be a string.");
    [self mineSetField:@"extendedLanguageTag" value:value];
}
- (void)setStartDate:(NSDate *)value {
    if (value && ![value isKindOfClass:NSDate.class])
        badMetadata(@"A metadata start date must be an NSDate.");
    [self mineSetField:@"startDate" value:value];
}
- (void)setTime:(CMTime)value {
    [self mineSetTime:value duration:NO];
}
- (void)setDuration:(CMTime)value {
    [self mineSetTime:value duration:YES];
}
@end
