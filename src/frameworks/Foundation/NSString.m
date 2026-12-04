/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSData.h>
#import <Foundation/NSPropertyList.h>
#import <TargetConditionals.h>
#import <objc/objc-internal.h>
#import <objc/runtime.h>
#include <string.h>
#include <unicode/ustring.h>
#include <unicode/utf8.h>

@interface NSString (MineInitialization)
- (id)mineInitializeObject;
@end
@interface MineOwnedString : NSString {
    void *_storage;
    NSUInteger _count;
    NSUInteger _cachedHash;
    BOOL _ascii;
}
- (instancetype)initWithASCIIBytes:(const unsigned char *)bytes length:(NSUInteger)length;
- (instancetype)initWithSubstringOf:(NSString *)source range:(NSRange)range;
@end
@interface NSTaggedPointerString : NSString
@end

/* This is the class of the descriptors emitted by clang in __DATA,__cfstring.
 * It cannot add any storage to that descriptor or mutate its retain count. */
@interface NSConstantString : NSString {
    uint32_t _flags;
    const void *_characters;
    NSUInteger _count;
}
@end

/* UTF8String may return storage valid until this thread's autorelease pool
 * drains. Each conversion has its own buffer; mutating the string cannot
 * invalidate a pointer already handed to native code. */
@interface MineStringBytes : NSObject {
  @public
    char *bytes;
}
@end
@implementation MineStringBytes
- (void)dealloc {
    free(bytes);
    [super dealloc];
}
@end

static unichar *snapshot(NSString *s, NSRange range) {
    mineCheckRange(range, s.length);
    unichar *buffer = mineAlloc(range.length, sizeof(*buffer));
    @try {
        [s getCharacters:buffer range:range];
    } @catch (id exception) {
        free(buffer);
        @throw;
    }
    return buffer;
}
static void requirePointer(const void *p, NSUInteger n) {
    if (n && !p)
        mineRaise(NSInvalidArgumentException, @"Missing string input");
}
static BOOL isASCII(const unsigned char *bytes, NSUInteger length) {
    for (NSUInteger i = 0; i < length; ++i)
        if (bytes[i] & 0x80)
            return NO;
    return YES;
}
static NSUInteger storedStringHash(const void *storage, NSUInteger count, BOOL oneByteUnits) {
    NSUInteger hash = count;
    if (oneByteUnits) {
        const unsigned char *bytes = storage;
        for (NSUInteger i = 0; i < count; ++i) hash = hash * 31 + bytes[i];
    } else {
        const unichar *units = storage;
        for (NSUInteger i = 0; i < count; ++i) hash = hash * 31 + units[i];
    }
    return hash;
}

/* A 60-bit objc4 payload holds eight 7-bit ASCII characters and their length.
 * The Objective-C runtime owns the tag encoding and pointer obfuscation. */
enum { TaggedStringLengthBits = 4, TaggedStringMaxLength = 8 };
static NSString *taggedASCIIString(const unsigned char *bytes, NSUInteger length) {
    if (length > TaggedStringMaxLength || !_objc_taggedPointersEnabled())
        return nil;
    uintptr_t payload = length;
    for (NSUInteger i = 0; i < length; ++i)
        payload |= (uintptr_t)bytes[i] << (TaggedStringLengthBits + i * 7);
    return (id)_objc_makeTaggedPointer(OBJC_TAG_NSString, payload);
}

@implementation NSString
+ (void)initialize {
    if (self == [NSString class] && _objc_taggedPointersEnabled())
        _objc_registerTaggedPointerClass(OBJC_TAG_NSString, [NSTaggedPointerString class]);
}
- (const char *)mineDirectUTF8Bytes { return NULL; }
- (NSUInteger)mineEncodeUTF8:(NSRange)range lossByte:(uint8_t)lossByte
                      buffer:(uint8_t *)buffer capacity:(NSUInteger)capacity used:(NSUInteger *)used {
    NSUInteger units = 0, bytes = 0;
    while (units < range.length) {
        UChar32 scalar = [self characterAtIndex:range.location + units];
        NSUInteger step = 1;
        if (U16_IS_LEAD(scalar) && units + 1 < range.length) {
            unichar next = [self characterAtIndex:range.location + units + 1];
            if (U16_IS_TRAIL(next)) {
                scalar = U16_GET_SUPPLEMENTARY(scalar, next);
                step = 2;
            }
        }
        if (U16_IS_SURROGATE(scalar)) {
            if (!lossByte || bytes == capacity) break;
            if (buffer) buffer[bytes] = lossByte;
            ++bytes;
        } else {
            NSUInteger count = U8_LENGTH(scalar);
            if (count > capacity - bytes) break;
            if (buffer) {
                U8_APPEND_UNSAFE(buffer, bytes, scalar);
            } else {
                bytes += count;
            }
        }
        units += step;
    }
    *used = bytes;
    return units;
}

/* Swift's NSString ABI uses optional storage fast paths. A NULL result directs
 * the caller to public character/byte conversion without inventing storage. */
- (const char *)_fastCStringContents:(signed char)requiresTerminator {
    (void)requiresTerminator;
    const char *bytes=[self mineDirectUTF8Bytes];
    if(bytes)for(NSUInteger i=0;i<self.length;++i)if((uint8_t)bytes[i]>127)return NULL;
    return bytes;
}
- (const unichar *)_fastCharacterContents { return NULL; }
+ (id)newTaggedNSStringWithASCIIBytes_:(const uint8_t *)bytes length_:(NSUInteger)length {
    requirePointer(bytes,length);
    for(NSUInteger i=0;i<length;++i)
        if(bytes[i]&0x80)mineRaise(NSInvalidArgumentException,@"Non-ASCII Swift bridge input");
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

- (BOOL)getBytes:(void *)buffer maxLength:(NSUInteger)capacity usedLength:(NSUInteger *)used
         encoding:(NSStringEncoding)encoding options:(NSStringEncodingConversionOptions)options
            range:(NSRange)range remainingRange:(NSRange *)remaining {
    NSUInteger length=self.length;
    if(range.location>length || range.length>length-range.location)
        mineRaise(NSRangeException, @"String byte conversion range exceeds length");
    if(used)*used=0;
    if(remaining)*remaining=range;
    if(options&~(NSStringEncodingConversionAllowLossy|NSStringEncodingConversionExternalRepresentation))return NO;
    BOOL utf8=encoding==NSUTF8StringEncoding;
    BOOL ascii=encoding==NSASCIIStringEncoding, latin=encoding==NSISOLatin1StringEncoding;
    BOOL utf16=encoding==NSUTF16StringEncoding || encoding==NSUTF16LittleEndianStringEncoding || encoding==NSUTF16BigEndianStringEncoding;
    if(!utf8 && !ascii && !latin && !utf16)return NO;
    uint8_t *out=buffer;
    NSUInteger limit=out?capacity:(NSUInteger)-1, bytes=0, units=0;
    if(options&NSStringEncodingConversionExternalRepresentation) {
        const uint8_t utf8BOM[]={0xef,0xbb,0xbf};
        const uint8_t littleBOM[]={0xff,0xfe},bigBOM[]={0xfe,0xff};
        NSUInteger prefix=utf8?3:(utf16?2:0);
        if(prefix>limit)return NO;
        if(out && prefix)memcpy(out,utf8?utf8BOM:(encoding==NSUTF16BigEndianStringEncoding?bigBOM:littleBOM),prefix);
        bytes=prefix;
    }
    if(utf8) {
        NSUInteger payload=0;
        units=[self mineEncodeUTF8:range lossByte:(options&NSStringEncodingConversionAllowLossy)?'?':0
                           buffer:out?out+bytes:NULL capacity:limit-bytes used:&payload];
        bytes+=payload;
    } else while(units<range.length) {
        unichar first=[self characterAtIndex:range.location+units];
        NSUInteger step=1;
        BOOL pair=NO;
        unichar second=0;
        if(first>=0xd800 && first<=0xdbff && units+1<range.length) {
            second=[self characterAtIndex:range.location+units+1];
            if(second>=0xdc00 && second<=0xdfff){step=2;pair=YES;}
        }
        if(utf16) {
            if(step*2>limit-bytes)break;
            BOOL little=encoding!=NSUTF16BigEndianStringEncoding;
            if(out)for(NSUInteger i=0;i<step;++i) {
                unichar c=i?second:first;
                out[bytes+2*i]=(uint8_t)(little?c:c>>8);
                out[bytes+2*i+1]=(uint8_t)(little?c>>8:c);
            }
            bytes+=step*2;
        } else {
            unsigned maximum=ascii?127:255;
            BOOL representable=!pair && first<=maximum;
            if(!representable && !(options&NSStringEncodingConversionAllowLossy))break;
            if(bytes==limit)break;
            if(out)out[bytes]=representable?(uint8_t)first:'?';
            ++bytes;
        }
        units+=step;
    }
    if(used)*used=bytes;
    if(remaining)*remaining=NSMakeRange(range.location+units,range.length-units);
    return range.length==0 || units!=0;
}
- (id)mineInitializeObject {
    return [super init];
}
+ (instancetype)string {
    return [[[self alloc] init] autorelease];
}
+ (instancetype)stringWithString:(NSString *)s {
    return [[[self alloc] initWithString:s] autorelease];
}
+ (instancetype)stringWithUTF8String:(const char *)s {
    if (self == [NSString class] && s) {
        NSUInteger length = strnlen(s, TaggedStringMaxLength + 1);
        if (length <= TaggedStringMaxLength && isASCII((const unsigned char *)s, length)) {
            NSString *tagged = taggedASCIIString((const unsigned char *)s, length);
            if (tagged) return (id)tagged;
        }
    }
    return [[[self alloc] initWithUTF8String:s] autorelease];
}
+ (NSStringEncoding)defaultCStringEncoding {
    return NSUTF8StringEncoding;
}
+ (instancetype)stringWithCString:(const char *)s {
    return [self stringWithCString:s encoding:self.defaultCStringEncoding];
}
+ (instancetype)stringWithCString:(const char *)s encoding:(NSStringEncoding)e {
    return [[[self alloc] initWithCString:s encoding:e] autorelease];
}
- (instancetype)initWithCString:(const char *)s {
    return [self initWithCString:s encoding:[[self class] defaultCStringEncoding]];
}
- (instancetype)initWithCString:(const char *)s encoding:(NSStringEncoding)e {
    if (!s) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing C string");
    }
    NSUInteger n = 0;
    if (e == NSUTF16StringEncoding || e == NSUTF16LittleEndianStringEncoding ||
        e == NSUTF16BigEndianStringEncoding)
        while (s[n] || s[n + 1])
            n += 2;
    else
        n = strlen(s);
    return [self initWithBytes:s length:n encoding:e];
}
- (instancetype)initWithBytesNoCopy:(void *)p
                             length:(NSUInteger)n
                           encoding:(NSStringEncoding)e
                       freeWhenDone:(BOOL)owned {
    @try {
        return [self initWithBytes:p length:n encoding:e];
    } @finally {
        if (owned)
            free(p);
    }
}
+ (instancetype)stringWithCharacters:(const unichar *)s length:(NSUInteger)n {
    return [[[self alloc] initWithCharacters:s length:n] autorelease];
}
- (instancetype)init {
    if (object_getClass(self) == [NSString class])
        return [self initWithCharacters:NULL length:0];
    return [super init];
}
- (instancetype)initWithCharacters:(const unichar *)s length:(NSUInteger)n {
    [self release];
    return (id)[[MineOwnedString alloc] initWithCharacters:s length:n];
}
- (instancetype)initWithString:(NSString *)s {
    if (!s) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing string");
    }
    NSUInteger n = s.length;
    unichar *units = snapshot(s, NSMakeRange(0, n));
    @try {
        return [self initWithCharacters:units length:n];
    } @finally {
        free(units);
    }
}
- (instancetype)initWithUTF8String:(const char *)s {
    if (!s) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing UTF-8 string");
    }
    return [self initWithBytes:s length:strlen(s) encoding:NSUTF8StringEncoding];
}
- (instancetype)initWithBytes:(const void *)buf
                       length:(NSUInteger)n
                     encoding:(NSStringEncoding)encoding {
    if (!buf && n) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing encoded bytes");
    }
    const unsigned char *bytes = buf;
    if (n <= INT32_MAX && object_getClass(self) == [NSString class] &&
        (encoding == NSUTF8StringEncoding || encoding == NSASCIIStringEncoding ||
         encoding == NSISOLatin1StringEncoding) &&
        isASCII(bytes, n)) {
        NSString *tagged = taggedASCIIString(bytes, n);
        [self release];
        if (tagged) return (id)tagged;
        return (id)[[MineOwnedString alloc] initWithASCIIBytes:bytes length:n];
    }
    NSUInteger count;
    unichar *units = NULL;
    if (encoding == NSUTF8StringEncoding) {
        if (n > INT32_MAX) {
            [self release];
            return nil;
        }
        int32_t written = 0;
        UErrorCode error = U_ZERO_ERROR;
        units = mineAlloc(n, sizeof(*units));
        u_strFromUTF8(units, (int32_t)n, &written, n ? (const char *)buf : "", (int32_t)n, &error);
        if (U_FAILURE(error)) {
            free(units);
            [self release];
            return nil;
        }
        count = (NSUInteger)written;
    } else if (encoding == NSASCIIStringEncoding || encoding == NSISOLatin1StringEncoding) {
        units = mineAlloc(n, sizeof(*units));
        for (NSUInteger i = 0; i < n; i++) {
            if (encoding == NSASCIIStringEncoding && bytes[i] > 127) {
                free(units);
                [self release];
                return nil;
            }
            units[i] = bytes[i];
        }
        count = n;
    } else if (encoding == NSUTF16StringEncoding || encoding == NSUTF16BigEndianStringEncoding ||
               encoding == NSUTF16LittleEndianStringEncoding) {
        if (n % 2) {
            [self release];
            return nil;
        }
        /* An external UTF-16 byte stream without a BOM defaults to big endian. */
        BOOL little = encoding == NSUTF16LittleEndianStringEncoding;
        if (encoding == NSUTF16StringEncoding && n >= 2) {
            if ((bytes[0] == 0xfe && bytes[1] == 0xff) || (bytes[0] == 0xff && bytes[1] == 0xfe)) {
                little = bytes[0] == 0xff;
                bytes += 2;
                n -= 2;
            }
        }
        count = n / 2;
        units = mineAlloc(count, sizeof(*units));
        for (NSUInteger i = 0; i < count; i++, bytes += 2)
            units[i] = little ? bytes[0] | (bytes[1] << 8) : (bytes[0] << 8) | bytes[1];
    } else {
        [self release];
        return nil;
    }
    @try {
        return [self initWithCharacters:units length:count];
    } @finally {
        free(units);
    }
}
- (NSUInteger)length {
    mineRaise(NSInternalInconsistencyException, @"String subclass must implement length");
}
- (unichar)characterAtIndex:(NSUInteger)i {
    mineRaise(NSInternalInconsistencyException,
              @"String subclass must implement characterAtIndex:");
}
- (void)getCharacters:(unichar *)p {
    [self getCharacters:p range:NSMakeRange(0, self.length)];
}
- (void)getCharacters:(unichar *)p range:(NSRange)r {
    mineCheckRange(r, self.length);
    requirePointer(p, r.length);
    for (NSUInteger i = 0; i < r.length; i++)
        p[i] = [self characterAtIndex:r.location + i];
}
- (NSString *)description {
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [[NSMutableString alloc] initWithString:self];
}
- (BOOL)isEqualToString:(NSString *)other {
    if (self == other)
        return YES;
    NSUInteger n = self.length;
    if (!other || n != other.length)
        return NO;
    for (NSUInteger pos = 0; pos < n;) {
        unichar l[128], r[128];
        NSRange slice = NSMakeRange(pos, n - pos < 128 ? n - pos : 128);
        [self getCharacters:l range:slice];
        [other getCharacters:r range:slice];
        if (memcmp(l, r, slice.length * sizeof(*l)))
            return NO;
        pos += slice.length;
    }
    return YES;
}
- (BOOL)isEqual:(id)other {
    return self == other ||
           ([other isKindOfClass:[NSString class]] && [self isEqualToString:other]);
}
- (NSUInteger)hash {
    NSUInteger n = self.length, h = n;
    for (NSUInteger i = 0; i < n; i++)
        h = h * 31 + [self characterAtIndex:i];
    return h;
}
- (NSString *)substringWithRange:(NSRange)r {
    mineCheckRange(r, self.length);
    if (!r.length)
        return @"";
    if (r.length <= TaggedStringMaxLength) {
        unichar units[TaggedStringMaxLength];
        unsigned char bytes[TaggedStringMaxLength];
        [self getCharacters:units range:r];
        NSUInteger i = 0;
        for (; i < r.length && units[i] <= 0x7f; ++i)
            bytes[i] = (unsigned char)units[i];
        if (i == r.length) {
            NSString *tagged = taggedASCIIString(bytes, r.length);
            if (tagged) return tagged;
        }
        return [[[MineOwnedString alloc] initWithCharacters:units length:r.length] autorelease];
    }
    return [[[MineOwnedString alloc] initWithSubstringOf:self range:r] autorelease];
}
- (NSString *)substringFromIndex:(NSUInteger)i {
    NSUInteger n = self.length;
    mineCheckRange(NSMakeRange(i, 0), n);
    return [self substringWithRange:NSMakeRange(i, n - i)];
}
- (NSString *)substringToIndex:(NSUInteger)i {
    return [self substringWithRange:NSMakeRange(0, i)];
}
- (NSString *)stringByAppendingString:(NSString *)other {
    if (!other)
        mineRaise(NSInvalidArgumentException, @"Missing string to append");
    NSUInteger n = self.length, m = other.length;
    if (m > SIZE_MAX - n)
        mineRaise(NSMallocException, @"String is too long");
    unichar *units = mineAlloc(n + m, sizeof(*units));
    @try {
        [self getCharacters:units range:NSMakeRange(0, n)];
        [other getCharacters:units + n range:NSMakeRange(0, m)];
        return [NSString stringWithCharacters:units length:n + m];
    } @finally {
        free(units);
    }
}
/* Produce exact bytes without a terminator; caller owns the returned allocation. */
- (char *)mineEncode:(NSStringEncoding)encoding count:(NSUInteger *)out {
    NSUInteger n = self.length;
    unichar *units = snapshot(self, NSMakeRange(0, n));
    char *bytes = NULL;
    @try {
        if (encoding == NSUTF8StringEncoding) {
            if (n > INT32_MAX)
                return NULL;
            int32_t count = 0;
            UErrorCode error = U_ZERO_ERROR;
            u_strToUTF8(NULL, 0, &count, units, (int32_t)n, &error);
            if (U_FAILURE(error) && error != U_BUFFER_OVERFLOW_ERROR)
                return NULL;
            bytes = mineAlloc((NSUInteger)count + 1, 1);
            error = U_ZERO_ERROR;
            u_strToUTF8(bytes, count, &count, units, (int32_t)n, &error);
            if (U_FAILURE(error)) {
                free(bytes);
                return NULL;
            }
            *out = count;
        } else if (encoding == NSASCIIStringEncoding || encoding == NSISOLatin1StringEncoding) {
            bytes = mineAlloc(n + 1, 1);
            unsigned max = encoding == NSASCIIStringEncoding ? 127 : 255;
            for (NSUInteger i = 0; i < n; i++) {
                if (units[i] > max) {
                    free(bytes);
                    return NULL;
                }
                bytes[i] = (char)units[i];
            }
            *out = n;
        } else if (encoding == NSUTF16StringEncoding ||
                   encoding == NSUTF16BigEndianStringEncoding ||
                   encoding == NSUTF16LittleEndianStringEncoding) {
            if (n > (SIZE_MAX - 4) / 2)
                return NULL;
            BOOL little = encoding != NSUTF16BigEndianStringEncoding;
            NSUInteger p = 0;
            bytes = mineAlloc(2 * n + 4, 1);
            if (encoding == NSUTF16StringEncoding) {
                bytes[p++] = (char)0xff;
                bytes[p++] = (char)0xfe;
            }
            for (NSUInteger i = 0; i < n; i++) {
                bytes[p++] = (char)(little ? units[i] : units[i] >> 8);
                bytes[p++] = (char)(little ? units[i] >> 8 : units[i]);
            }
            *out = p;
            bytes[p + 1] = 0;
        } else
            return NULL;
        bytes[*out] = 0;
        return bytes;
    } @finally {
        free(units);
    }
}
- (const char *)UTF8String {
    return [self cStringUsingEncoding:NSUTF8StringEncoding];
}
- (const char *)cStringUsingEncoding:(NSStringEncoding)e {
    NSUInteger n = 0;
    char *bytes = [self mineEncode:e count:&n];
    if (!bytes)
        return NULL;
    MineStringBytes *owner = [[MineStringBytes new] autorelease];
    owner->bytes = bytes;
    return bytes;
}
- (NSUInteger)maximumLengthOfBytesUsingEncoding:(NSStringEncoding)e {
    NSUInteger n = self.length;
    if (e == NSASCIIStringEncoding || e == NSISOLatin1StringEncoding)
        return n;
    NSUInteger scale = e == NSUTF8StringEncoding ? 3 : 2;
    if (scale == 2 && e != NSUTF16StringEncoding && e != NSUTF16LittleEndianStringEncoding &&
        e != NSUTF16BigEndianStringEncoding)
        return 0;
    NSUInteger bom = e == NSUTF16StringEncoding ? 2 : 0;
    return n > (NSUIntegerMax - bom) / scale ? NSUIntegerMax : n * scale + bom;
}
- (NSUInteger)lengthOfBytesUsingEncoding:(NSStringEncoding)encoding {
    if (encoding == NSUTF16StringEncoding)
        return self.length * sizeof(unichar);
    NSUInteger n = 0;
    free([self mineEncode:encoding count:&n]);
    return n;
}
- (BOOL)getCString:(char *)buffer maxLength:(NSUInteger)max encoding:(NSStringEncoding)encoding {
    NSUInteger n = 0;
    char *bytes = [self mineEncode:encoding count:&n];
    NSUInteger end =
        (encoding == NSUTF16StringEncoding || encoding == NSUTF16LittleEndianStringEncoding ||
         encoding == NSUTF16BigEndianStringEncoding)
            ? 2
            : 1;
    BOOL ok = buffer && bytes && max >= end && n <= max - end;
    if (ok)
        memcpy(buffer, bytes, n + end);
    free(bytes);
    return ok;
}
@end

@implementation NSString (NSStringData)
- (instancetype)initWithData:(NSData *)data encoding:(NSStringEncoding)encoding {
    return [self initWithBytes:data.bytes length:data.length encoding:encoding];
}
- (id)propertyList {
    NSData *data = [self dataUsingEncoding:NSUTF8StringEncoding];
    NSError *error = nil;
    id value = data ? [NSPropertyListSerialization propertyListWithData:data
                    options:NSPropertyListImmutable format:NULL error:&error] : nil;
    if (!value)
        mineRaise(NSParseErrorException, error.localizedDescription ?: @"Cannot parse property list");
    return value;
}
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding {
    return [self dataUsingEncoding:encoding allowLossyConversion:NO];
}
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding allowLossyConversion:(BOOL)lossy {
    NSUInteger length = 0;
    char *bytes = [self mineEncode:encoding count:&length];
    if (bytes)
        return [NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES];
    if (lossy && (encoding == NSASCIIStringEncoding || encoding == NSISOLatin1StringEncoding)) {
        /* Reuse the public conversion walk so a surrogate pair consumes one
         * replacement byte, exactly as getBytes: reports for the same input. */
        NSRange range = NSMakeRange(0, self.length), remaining;
        NSUInteger used = 0;
        if (![self getBytes:NULL maxLength:0 usedLength:&length encoding:encoding
                    options:NSStringEncodingConversionAllowLossy range:range remainingRange:&remaining] || remaining.length)
            return nil;
        unsigned char *out = mineAlloc(length, 1);
        if (![self getBytes:out maxLength:length usedLength:&used encoding:encoding
                    options:NSStringEncodingConversionAllowLossy range:range remainingRange:&remaining] || remaining.length) {
            free(out);
            return nil;
        }
        return [NSData dataWithBytesNoCopy:out length:used freeWhenDone:YES];
    }
    return nil;
}
@end
@implementation MineOwnedString
- (BOOL)canBeConvertedToEncoding:(NSStringEncoding)encoding { return [self dataUsingEncoding:encoding allowLossyConversion:NO] != nil; }
- (NSUInteger)hash {
    NSUInteger value = __atomic_load_n(&_cachedHash, __ATOMIC_RELAXED);
    if (!value) {
        value = storedStringHash(_storage, _count, _ascii);
        __atomic_store_n(&_cachedHash, value, __ATOMIC_RELAXED);
    }
    return value;
}
- (const unichar *)_fastCharacterContents { return _ascii ? NULL : _storage; }
- (const char *)mineDirectUTF8Bytes { return _ascii ? _storage : NULL; }
- (const char *)_fastCStringContents:(signed char)requiresTerminator {
    (void)requiresTerminator;
    return [self mineDirectUTF8Bytes];
}
- (instancetype)initWithASCIIBytes:(const unsigned char *)bytes length:(NSUInteger)length {
    if ((self = [super mineInitializeObject])) {
        unsigned char *storage = mineAlloc(length + 1, 1);
        if (length)
            memcpy(storage, bytes, length);
        storage[length] = 0;
        _storage = storage;
        _count = length;
        _ascii = YES;
    }
    return self;
}
- (instancetype)initWithCharacters:(const unichar *)s length:(NSUInteger)n {
    if ((self = [super mineInitializeObject])) {
        if (!s && n) {
            [self release];
            mineRaise(NSInvalidArgumentException, @"Missing UTF-16 input");
        }
        _storage = mineAlloc(n, sizeof(*s));
        _count = n;
        if (n)
            memcpy(_storage, s, n * sizeof(*s));
    }
    return self;
}
- (instancetype)initWithSubstringOf:(NSString *)source range:(NSRange)range {
    if ((self = [super mineInitializeObject])) {
        @try {
            _storage = mineAlloc(range.length, sizeof(unichar));
            [source getCharacters:_storage range:range];
            _count = range.length;
        } @catch (id exception) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (NSUInteger)length {
    return _count;
}
- (unichar)characterAtIndex:(NSUInteger)i {
    mineCheckRange(NSMakeRange(i, 1), _count);
    return _ascii ? ((const unsigned char *)_storage)[i] : ((const unichar *)_storage)[i];
}
- (void)getCharacters:(unichar *)p range:(NSRange)r {
    mineCheckRange(r, _count);
    requirePointer(p, r.length);
    if (_ascii) {
        const unsigned char *bytes = _storage;
        for (NSUInteger i = 0; i < r.length; ++i)
            p[i] = bytes[r.location + i];
    } else if (r.length)
        memcpy(p, (const unichar *)_storage + r.location, r.length * sizeof(*p));
}
- (const char *)cStringUsingEncoding:(NSStringEncoding)encoding {
    if (_ascii && (encoding == NSUTF8StringEncoding || encoding == NSASCIIStringEncoding ||
                   encoding == NSISOLatin1StringEncoding))
        return _storage;
    return [super cStringUsingEncoding:encoding];
}
- (void)dealloc {
    free(_storage);
    [super dealloc];
}
@end

@implementation NSTaggedPointerString
- (BOOL)canBeConvertedToEncoding:(NSStringEncoding)encoding { return [self dataUsingEncoding:encoding allowLossyConversion:NO] != nil; }
- (long long)longLongValue {
    const char *s = self.UTF8String;
    return s ? strtoll(s, NULL, 10) : 0;
}
- (NSInteger)integerValue { return (NSInteger)self.longLongValue; }
- (unsigned long long)unsignedLongLongValue {
    const char *s = self.UTF8String;
    return s ? strtoull(s, NULL, 10) : 0;
}
- (NSUInteger)unsignedIntegerValue { return (NSUInteger)self.unsignedLongLongValue; }
- (unsigned int)unsignedIntValue { return (unsigned int)self.unsignedLongLongValue; }
- (int)intValue { return (int)self.longLongValue; }
- (double)doubleValue {
    const char *s = self.UTF8String;
    return s ? strtod(s, NULL) : 0;
}
- (float)floatValue { return (float)self.doubleValue; }
- (BOOL)boolValue { return self.unsignedIntegerValue != 0 || [self.uppercaseString isEqualToString:@"TRUE"]; }
- (NSUInteger)hash {
    uintptr_t payload = _objc_getTaggedPointerValue(self);
    NSUInteger count = payload & ((1u << TaggedStringLengthBits) - 1);
    NSUInteger hash = count;
    payload >>= TaggedStringLengthBits;
    for (NSUInteger i = 0; i < count; ++i, payload >>= 7)
        hash = hash * 31 + (payload & 0x7f);
    return hash;
}
- (NSUInteger)length {
    return _objc_getTaggedPointerValue(self) & ((1u << TaggedStringLengthBits) - 1);
}
- (unichar)characterAtIndex:(NSUInteger)index {
    mineCheckRange(NSMakeRange(index, 1), self.length);
    return (_objc_getTaggedPointerValue(self) >> (TaggedStringLengthBits + index * 7)) & 0x7f;
}
- (void)getCharacters:(unichar *)characters range:(NSRange)range {
    mineCheckRange(range, self.length);
    requirePointer(characters, range.length);
    uintptr_t payload = _objc_getTaggedPointerValue(self) >> (TaggedStringLengthBits + range.location * 7);
    for (NSUInteger i = 0; i < range.length; ++i, payload >>= 7)
        characters[i] = payload & 0x7f;
}
- (const char *)cStringUsingEncoding:(NSStringEncoding)encoding {
    if (encoding != NSUTF8StringEncoding && encoding != NSASCIIStringEncoding &&
        encoding != NSISOLatin1StringEncoding)
        return [super cStringUsingEncoding:encoding];
    uintptr_t payload = _objc_getTaggedPointerValue(self);
    NSUInteger length = payload & ((1u << TaggedStringLengthBits) - 1);
    MineStringBytes *owner = [[MineStringBytes new] autorelease];
    owner->bytes = mineAlloc(length + 1, 1);
    payload >>= TaggedStringLengthBits;
    for (NSUInteger i = 0; i < length; ++i, payload >>= 7)
        owner->bytes[i] = payload & 0x7f;
    owner->bytes[length] = 0;
    return owner->bytes;
}
- (NSUInteger)lengthOfBytesUsingEncoding:(NSStringEncoding)encoding {
    if (encoding == NSUTF8StringEncoding || encoding == NSASCIIStringEncoding ||
        encoding == NSISOLatin1StringEncoding)
        return self.length;
    return [super lengthOfBytesUsingEncoding:encoding];
}
@end

@implementation NSConstantString
- (NSUInteger)hash {
    return storedStringHash(_characters, _count, !(_flags & 0x10));
}
- (void)getCharacters:(unichar *)output range:(NSRange)range {
    mineCheckRange(range, _count);
    requirePointer(output, range.length);
    if (!range.length) return;
    if (_flags & 0x10) {
        memcpy(output, (const unichar *)_characters + range.location,
               range.length * sizeof(*output));
    } else {
        const unsigned char *bytes = (const unsigned char *)_characters + range.location;
        for (NSUInteger i = 0; i < range.length; ++i) output[i] = bytes[i];
    }
}
- (const char *)mineDirectUTF8Bytes {
    return (_flags & 0x10) ? NULL : (const char *)_characters;
}
- (NSUInteger)length {
    return _count;
}
- (unichar)characterAtIndex:(NSUInteger)i {
    mineCheckRange(NSMakeRange(i, 1), _count);
    return (_flags & 0x10) ? ((const unichar *)_characters)[i]
                           : ((const unsigned char *)_characters)[i];
}
- (const char *)UTF8String {
    return (_flags & 0x10) ? [super UTF8String] : (const char *)_characters;
}
- (instancetype)retain {
    return self;
}
- (oneway void)release {
}
- (instancetype)autorelease {
    return self;
}
- (NSUInteger)retainCount {
    return NSUIntegerMax;
}
- (BOOL)allowsWeakReference {
    return YES;
}
- (BOOL)retainWeakReference {
    return YES;
}
@end

@implementation NSMutableString {
    unichar *_units;
    NSUInteger _count, _capacity;
}
+ (instancetype)stringWithCapacity:(NSUInteger)n {
    return [[[self alloc] initWithCapacity:n] autorelease];
}
- (instancetype)init {
    return [self initWithCapacity:0];
}
- (instancetype)initWithCapacity:(NSUInteger)n {
    if ((self = [super mineInitializeObject])) {
        _units = mineAlloc(n, sizeof(*_units));
        _capacity = n;
    }
    return self;
}
- (instancetype)initWithCharacters:(const unichar *)s length:(NSUInteger)n {
    if (!s && n) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing UTF-16 input");
    }
    if ((self = [self initWithCapacity:n])) {
        if (n)
            memcpy(_units, s, n * sizeof(*s));
        _count = n;
    }
    return self;
}
- (NSUInteger)length {
    return _count;
}
- (unichar)characterAtIndex:(NSUInteger)i {
    mineCheckRange(NSMakeRange(i, 1), _count);
    return _units[i];
}
- (void)getCharacters:(unichar *)p range:(NSRange)r {
    mineCheckRange(r, _count);
    requirePointer(p, r.length);
    if (r.length)
        memcpy(p, _units + r.location, r.length * sizeof(*p));
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NSString alloc] initWithString:self];
}
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)s {
    if (!s)
        mineRaise(NSInvalidArgumentException, @"Missing replacement string");
    mineCheckRange(r, _count);
    NSUInteger m = s.length, base = _count - r.length;
    if (m > SIZE_MAX / sizeof(*_units) - base)
        mineRaise(NSMallocException, @"String is too long");
    /* Capture the replacement before moving storage: s may be self. */
    unichar *replacement = snapshot(s, NSMakeRange(0, m));
    @try {
        NSUInteger total = base + m;
        if (total > _capacity) {
            NSUInteger capacity =
                _capacity <= SIZE_MAX / sizeof(*_units) / 2 ? _capacity * 2 : _capacity;
            if (capacity < total)
                capacity = total;
            unichar *space = mineAlloc(capacity, sizeof(*space));
            memcpy(space, _units, _count * sizeof(*space));
            free(_units);
            _units = space;
            _capacity = capacity;
        }
        memmove(_units + r.location + m, _units + NSMaxRange(r),
                (_count - NSMaxRange(r)) * sizeof(*_units));
        if (m)
            memcpy(_units + r.location, replacement, m * sizeof(*_units));
        _count = total;
    } @finally {
        free(replacement);
    }
}
- (void)appendString:(NSString *)s {
    [self replaceCharactersInRange:NSMakeRange(self.length, 0) withString:s];
}
- (void)setString:(NSString *)s {
    [self replaceCharactersInRange:NSMakeRange(0, self.length) withString:s];
}
- (void)deleteCharactersInRange:(NSRange)r {
    [self replaceCharactersInRange:r withString:@""];
}
- (void)insertString:(NSString *)s atIndex:(NSUInteger)i {
    [self replaceCharactersInRange:NSMakeRange(i, 0) withString:s];
}
- (void)dealloc {
    free(_units);
    [super dealloc];
}
@end

@implementation NSString (MineEncodingCompat)
- (BOOL)canBeConvertedToEncoding:(NSStringEncoding)encoding {
    return [self dataUsingEncoding:encoding allowLossyConversion:NO] != nil;
}
@end
