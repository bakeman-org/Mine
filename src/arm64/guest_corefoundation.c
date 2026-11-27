/* SPDX-License-Identifier: MIT */
#include <CoreFoundation/CFDate.h>
#include <CoreFoundation/CFString.h>
#include <limits.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <mine/guest_identity.h>

/* CFSTR records emitted by Clang share this prefix with owned strings.
 * Keeping compiler literals in place avoids copying or registering them. */
enum { immortal = 1, asciiLiteral = 0x7c8, wideLiteral = 0x7d0 };
typedef struct {
    const void *kind;
    uint32_t flags;
    _Atomic uint32_t references;
} Header;
struct __CFString {
    Header header;
    const void *characters;
    CFIndex length;
    CFAllocatorRef allocator;
};
struct __CFAllocator {
    Header header;
    CFAllocatorRef owner;
    CFAllocatorContext context;
};
struct __CFDate {
    Header header;
    CFAllocatorRef allocator;
    CFAbsoluteTime time;
};
_Static_assert(offsetof(struct __CFString, allocator) == 32, "ARM64 CFSTR layout");

uintptr_t __CFConstantStringClassReference[1];
static char stringKind, allocatorKind, dateKind;
static const struct __CFAllocator systemAllocator = {.header = {&allocatorKind, immortal}};
static const struct __CFAllocator nullAllocator = {.header = {&allocatorKind, immortal}};
static const struct __CFAllocator mallocAllocator = {.header = {&allocatorKind, immortal}};
static const struct __CFAllocator zoneAllocator = {.header = {&allocatorKind, immortal}};
CFAllocatorRef const kCFAllocatorDefault = NULL;
CFAllocatorRef const kCFAllocatorSystemDefault = &systemAllocator;
CFAllocatorRef const kCFAllocatorNull = &nullAllocator;
CFAllocatorRef const kCFAllocatorMalloc = &mallocAllocator;
CFAllocatorRef const kCFAllocatorMallocZone = &zoneAllocator;
double kCFCoreFoundationVersionNumber;

__attribute__((constructor)) static void initializeVersion(void) {
    kCFCoreFoundationVersionNumber = mine_guest_identity_profile()->cf_version;
}

static Boolean isLiteral(const Header *header) {
    return header->kind == __CFConstantStringClassReference;
}
static Boolean isImmortal(const Header *header) {
    return (header->flags & immortal) || isLiteral(header);
}
static CFAllocatorRef allocatorOrDefault(CFAllocatorRef allocator) {
    return allocator ? allocator : kCFAllocatorSystemDefault;
}
CFAllocatorRef CFAllocatorGetDefault(void) { return kCFAllocatorSystemDefault; }
CFTypeID CFAllocatorGetTypeID(void) { return (CFTypeID)&allocatorKind; }
CFTypeID CFStringGetTypeID(void) { return (CFTypeID)&stringKind; }
CFTypeID CFDateGetTypeID(void) { return (CFTypeID)&dateKind; }

CFTypeID CFGetTypeID(CFTypeRef value) {
    const Header *header = value;
    return !header ? 0 : isLiteral(header) ? CFStringGetTypeID() : (CFTypeID)header->kind;
}
CFAllocatorRef CFGetAllocator(CFTypeRef value) {
    CFTypeID type = CFGetTypeID(value);
    if (!type) return NULL;
    if (type == CFStringGetTypeID() && !isLiteral(value)) return ((CFStringRef)value)->allocator;
    if (type == CFDateGetTypeID()) return ((CFDateRef)value)->allocator;
    if (type == CFAllocatorGetTypeID() && !isImmortal(value)) return ((CFAllocatorRef)value)->owner;
    return CFAllocatorGetDefault();
}
CFTypeRef CFRetain(CFTypeRef value) {
    if (value && !isImmortal(value))
        atomic_fetch_add_explicit(&((Header *)value)->references, 1, memory_order_relaxed);
    return value;
}
void CFRelease(CFTypeRef value) {
    Header *header = (Header *)value;
    if (!header || isImmortal(header) ||
        atomic_fetch_sub_explicit(&header->references, 1, memory_order_acq_rel) != 1)
        return;
    CFAllocatorRef allocator = CFGetAllocator(value);
    if (header->kind == &allocatorKind) {
        const CFAllocatorContext *context = &((CFAllocatorRef)value)->context;
        if (context->release) context->release(context->info);
    }
    CFAllocatorDeallocate(allocator, header);
    CFRelease(allocator);
}
CFAllocatorRef CFAllocatorCreate(CFAllocatorRef allocator, CFAllocatorContext *context) {
    if (!context || context->version) return NULL;
    allocator = allocatorOrDefault(allocator);
    struct __CFAllocator *result = CFAllocatorAllocate(allocator, sizeof(*result), 0);
    if (!result) return NULL;
    result->header = (Header){&allocatorKind, 0, 1};
    result->owner = CFRetain(allocator);
    result->context = *context;
    if (context->retain) result->context.info = (void *)context->retain(context->info);
    return result;
}
void CFAllocatorGetContext(CFAllocatorRef allocator, CFAllocatorContext *context) {
    if (context && !context->version) *context = allocatorOrDefault(allocator)->context;
}
void *CFAllocatorAllocate(CFAllocatorRef allocator, CFIndex size, CFOptionFlags hint) {
    if (size <= 0 || allocator == kCFAllocatorNull) return NULL;
    allocator = allocatorOrDefault(allocator);
    if (isImmortal(&allocator->header)) return malloc(size);
    const CFAllocatorContext *context = &allocator->context;
    return context->allocate ? context->allocate(size, hint, context->info) : NULL;
}
void *CFAllocatorReallocate(CFAllocatorRef allocator, void *pointer, CFIndex size, CFOptionFlags hint) {
    if (size < 0 || allocator == kCFAllocatorNull) return NULL;
    if (!size) { CFAllocatorDeallocate(allocator, pointer); return NULL; }
    if (!pointer) return CFAllocatorAllocate(allocator, size, hint);
    allocator = allocatorOrDefault(allocator);
    if (isImmortal(&allocator->header)) return realloc(pointer, size);
    const CFAllocatorContext *context = &allocator->context;
    return context->reallocate ? context->reallocate(pointer, size, hint, context->info) : NULL;
}
void CFAllocatorDeallocate(CFAllocatorRef allocator, void *pointer) {
    if (!pointer || allocator == kCFAllocatorNull) return;
    allocator = allocatorOrDefault(allocator);
    if (isImmortal(&allocator->header)) free(pointer);
    else if (allocator->context.deallocate) allocator->context.deallocate(pointer, allocator->context.info);
}
CFIndex CFAllocatorGetPreferredSizeForSize(CFAllocatorRef allocator, CFIndex size, CFOptionFlags hint) {
    if (size <= 0 || allocator == kCFAllocatorNull) return 0;
    const CFAllocatorContext *context = &allocatorOrDefault(allocator)->context;
    CFIndex preferred = context->preferredSize ? context->preferredSize(size, hint, context->info) : size;
    return preferred > size ? preferred : size;
}

static struct __CFString *newString(CFAllocatorRef allocator, CFIndex count, Boolean ascii) {
    size_t unit = ascii ? 1 : sizeof(UniChar);
    if (count < 0 || (unsigned long)count > (LONG_MAX - sizeof(struct __CFString) - unit) / unit)
        return NULL;
    allocator = allocatorOrDefault(allocator);
    struct __CFString *string = CFAllocatorAllocate(allocator, sizeof(*string) + (count + 1) * unit, 0);
    if (!string) return NULL;
    string->header = (Header){&stringKind, ascii ? asciiLiteral : wideLiteral, 1};
    string->allocator = CFRetain(allocator);
    string->characters = string + 1;
    string->length = count;
    return string;
}
static Boolean isASCII(CFStringRef string) { return !(string->header.flags & 16); }
static UniChar unitAt(CFStringRef string, CFIndex index) {
    return isASCII(string) ? ((const UInt8 *)string->characters)[index]
                           : ((const UniChar *)string->characters)[index];
}
CFIndex CFStringGetLength(CFStringRef string) { return string ? string->length : 0; }
UniChar CFStringGetCharacterAtIndex(CFStringRef string, CFIndex index) {
    return index >= 0 && index < CFStringGetLength(string) ? unitAt(string, index) : 0;
}
static Boolean validRange(CFStringRef string, CFRange range) {
    return string && range.location >= 0 && range.length >= 0 &&
           range.location <= string->length && range.length <= string->length - range.location;
}
void CFStringGetCharacters(CFStringRef string, CFRange range, UniChar *buffer) {
    if (!validRange(string, range) || !buffer) return;
    if (!isASCII(string)) {
        memcpy(buffer, (const UniChar *)string->characters + range.location, range.length * sizeof(UniChar));
        return;
    }
    for (CFIndex i = 0; i < range.length; ++i) buffer[i] = unitAt(string, range.location + i);
}
const UniChar *CFStringGetCharactersPtr(CFStringRef string) {
    return string && !isASCII(string) ? string->characters : NULL;
}
CFStringRef CFStringCreateWithCharacters(CFAllocatorRef allocator, const UniChar *units, CFIndex count) {
    if (count > 0 && !units) return NULL;
    struct __CFString *string = newString(allocator, count, 0);
    if (!string) return NULL;
    UniChar *out = (void *)string->characters;
    if (count) memcpy(out, units, count * sizeof(*out));
    out[count] = 0;
    return string;
}

static uint32_t decodeUTF8(const UInt8 **next, const UInt8 *end) {
    const UInt8 *bytes = *next;
    uint32_t first = *bytes++;
    if (first < 128) { *next = bytes; return first; }
    unsigned tail;
    uint32_t value, minimum;
    if (first >= 0xc2 && first <= 0xdf) { tail = 1; value = first & 31; minimum = 0x80; }
    else if (first >= 0xe0 && first <= 0xef) { tail = 2; value = first & 15; minimum = 0x800; }
    else if (first >= 0xf0 && first <= 0xf4) { tail = 3; value = first & 7; minimum = 0x10000; }
    else return UINT32_MAX;
    if (end - bytes < tail) return UINT32_MAX;
    while (tail--) {
        unsigned byte = *bytes++;
        if ((byte & 0xc0) != 0x80) return UINT32_MAX;
        value = (value << 6) | (byte & 63);
    }
    *next = bytes;
    if (value < minimum || value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff)) return UINT32_MAX;
    return value;
}
static unsigned encodingWidth(CFStringEncoding encoding) {
    switch (encoding) {
    case kCFStringEncodingASCII: case kCFStringEncodingISOLatin1: case kCFStringEncodingUTF8: return 1;
    case kCFStringEncodingUTF16: case kCFStringEncodingUTF16BE: case kCFStringEncodingUTF16LE: return 2;
    case kCFStringEncodingUTF32: case kCFStringEncodingUTF32BE: case kCFStringEncodingUTF32LE: return 4;
    default: return 0;
    }
}
CFStringRef CFStringCreateWithBytes(CFAllocatorRef allocator, const UInt8 *bytes, CFIndex count,
                                   CFStringEncoding encoding, Boolean external) {
    unsigned width = encodingWidth(encoding);
    if (!width || count < 0 || (count && !bytes) || count % width) return NULL;
    if (!bytes) bytes = (const UInt8 *)"";
    Boolean big = encoding == kCFStringEncodingUTF16BE || encoding == kCFStringEncodingUTF32BE;
    if (external && count >= (CFIndex)width) {
        if (encoding == kCFStringEncodingUTF8 && count >= 3 && !memcmp(bytes, "\xef\xbb\xbf", 3)) {
            bytes += 3;
            count -= 3;
        } else if (encoding == kCFStringEncodingUTF16 || encoding == kCFStringEncodingUTF32) {
            const char *littleBOM = width == 2 ? "\xff\xfe" : "\xff\xfe\0\0";
            const char *bigBOM = width == 2 ? "\xfe\xff" : "\0\0\xfe\xff";
            big = memcmp(bytes, littleBOM, width) != 0;
            if (!big || !memcmp(bytes, bigBOM, width)) { bytes += width; count -= width; }
        }
    }
    const UInt8 *end = bytes + count;
    if (width == 1) {
        const UInt8 *firstWide = bytes;
        while (firstWide < end && *firstWide < 128) ++firstWide;
        if (firstWide == end) {
            struct __CFString *string = newString(allocator, count, 1);
            if (string) {
                UInt8 *out = (void *)string->characters;
                memcpy(out, bytes, count);
                out[count] = 0;
            }
            return string;
        }
        if (encoding == kCFStringEncodingASCII) return NULL;
    }
    struct __CFString *string = newString(allocator, width == 1 ? count : count / 2, 0);
    if (!string) return NULL;
    UniChar *out = (void *)string->characters;
    CFIndex used = 0;
    while (bytes < end) {
        uint32_t scalar = 0;
        if (width == 1) scalar = encoding == kCFStringEncodingUTF8 ? decodeUTF8(&bytes, end) : *bytes++;
        else {
            for (unsigned i = 0; i < width; ++i)
                scalar |= (uint32_t)bytes[i] << (8 * (big ? width - 1 - i : i));
            bytes += width;
            if (width == 4 && scalar >= 0xd800 && scalar <= 0xdfff) scalar = UINT32_MAX;
        }
        if (scalar > 0x10ffff) { CFRelease(string); return NULL; }
        if (scalar > 0xffff) {
            scalar -= 0x10000;
            out[used++] = 0xd800 | (scalar >> 10);
            scalar = 0xdc00 | (scalar & 1023);
        }
        out[used++] = (UniChar)scalar;
    }
    out[used] = 0;
    string->length = used;
    return string;
}
CFStringRef CFStringCreateWithCString(CFAllocatorRef allocator, const char *bytes, CFStringEncoding encoding) {
    if (!bytes || encodingWidth(encoding) != 1) return NULL;
    size_t length = strlen(bytes);
    return length <= LONG_MAX ? CFStringCreateWithBytes(allocator, (const UInt8 *)bytes, length, encoding, 0) : NULL;
}
CFStringRef CFStringCreateWithFileSystemRepresentation(CFAllocatorRef allocator, const char *path) {
    return CFStringCreateWithCString(allocator, path, kCFStringEncodingUTF8);
}
const char *CFStringGetCStringPtr(CFStringRef string, CFStringEncoding encoding) {
    return string && isASCII(string) && encodingWidth(encoding) == 1 ? string->characters : NULL;
}
CFIndex CFStringGetMaximumSizeForEncoding(CFIndex length, CFStringEncoding encoding) {
    unsigned width = encoding == kCFStringEncodingUTF8 ? 3 : encodingWidth(encoding);
    return !width || length < 0 || length > LONG_MAX / width ? kCFNotFound : length * width;
}
CFIndex CFStringGetBytes(CFStringRef string, CFRange range, CFStringEncoding encoding, UInt8 lossByte,
                         Boolean external, UInt8 *buffer, CFIndex capacity, CFIndex *used) {
    if (used) *used = 0;
    unsigned width = encodingWidth(encoding);
    if (!width || capacity < 0 || !validRange(string, range)) return 0;
    if (!buffer) capacity = LONG_MAX;
    CFIndex written = 0;
    const Boolean utf8 = encoding == kCFStringEncodingUTF8;
    const Boolean big = encoding == kCFStringEncodingUTF16BE || encoding == kCFStringEncodingUTF32BE;
    if (external) {
        const char *bom = NULL;
        if (utf8) { bom = "\xef\xbb\xbf"; written = 3; }
        else if (encoding == kCFStringEncodingUTF16) { bom = "\xff\xfe"; written = 2; }
        else if (encoding == kCFStringEncodingUTF32) { bom = "\xff\xfe\0\0"; written = 4; }
        if (written > capacity) return 0;
        if (buffer && bom) memcpy(buffer, bom, written);
    }
    if (isASCII(string) && width == 1) {
        CFIndex count = range.length < capacity - written ? range.length : capacity - written;
        if (buffer && count) memcpy(buffer + written, (const UInt8 *)string->characters + range.location, count);
        if (used) *used = written + count;
        return count;
    }
    CFIndex consumed = 0;
    while (consumed < range.length) {
        uint32_t value = unitAt(string, range.location + consumed);
        unsigned units = 1, bytes = width;
        UInt8 encoded[4];
        if (width != 2 && value >= 0xd800 && value <= 0xdbff && consumed + 1 < range.length) {
            uint32_t low = unitAt(string, range.location + consumed + 1);
            if (low >= 0xdc00 && low <= 0xdfff) {
                value = 0x10000 + ((value - 0xd800) << 10) + (low - 0xdc00);
                units = 2;
            }
        }
        if ((width != 2 && value >= 0xd800 && value <= 0xdfff) ||
            (width == 1 && !utf8 && value > (encoding == kCFStringEncodingASCII ? 127u : 255u))) {
            if (!lossByte) break;
            value = lossByte;
        }
        if (utf8 && value >= 128) {
            bytes = value < 0x800 ? 2 : value < 0x10000 ? 3 : 4;
            for (unsigned i = bytes - 1; i; --i) { encoded[i] = 0x80 | (value & 63); value >>= 6; }
            encoded[0] = (UInt8)((0xffu << (8 - bytes)) | value);
        } else {
            for (unsigned i = 0; i < width; ++i) encoded[i] = (UInt8)(value >> (8 * (big ? width - 1 - i : i)));
        }
        if (bytes > capacity - written) break;
        if (buffer)
            for (unsigned i = 0; i < bytes; ++i) buffer[written + i] = encoded[i];
        written += bytes;
        consumed += units;
    }
    if (used) *used = written;
    return consumed;
}
Boolean CFStringGetCString(CFStringRef string, char *buffer, CFIndex capacity, CFStringEncoding encoding) {
    if (!string || !buffer || capacity <= 0 || encodingWidth(encoding) != 1) return 0;
    CFIndex length = string->length, bytes = 0;
    if (CFStringGetBytes(string, CFRangeMake(0, length), encoding, 0, 0, (UInt8 *)buffer, capacity - 1, &bytes)
        != length) return 0;
    buffer[bytes] = 0;
    return 1;
}
CFStringRef CFStringCreateWithSubstring(CFAllocatorRef allocator, CFStringRef string, CFRange range) {
    if (!validRange(string, range)) return NULL;
    struct __CFString *result = newString(allocator, range.length, isASCII(string));
    if (!result) return NULL;
    size_t unit = isASCII(string) ? 1 : sizeof(UniChar);
    void *out = (void *)result->characters;
    memcpy(out, (const UInt8 *)string->characters + range.location * unit, range.length * unit);
    memset((UInt8 *)out + range.length * unit, 0, unit);
    return result;
}
CFStringRef CFStringCreateCopy(CFAllocatorRef allocator, CFStringRef string) {
    if (!string) return NULL;
    return CFStringCreateWithSubstring(allocator, string, CFRangeMake(0, string->length));
}
Boolean CFEqual(CFTypeRef a, CFTypeRef b) {
    if (a == b) return 1;
    CFTypeID type = CFGetTypeID(a);
    if (!type || type != CFGetTypeID(b)) return 0;
    if (type == CFDateGetTypeID()) return ((CFDateRef)a)->time == ((CFDateRef)b)->time;
    if (type != CFStringGetTypeID()) return 0;
    CFStringRef left = a, right = b;
    if (left->length != right->length) return 0;
    for (CFIndex i = 0; i < left->length; ++i)
        if (unitAt(left, i) != unitAt(right, i)) return 0;
    return 1;
}
CFHashCode CFHash(CFTypeRef value) {
    CFTypeID type = CFGetTypeID(value);
    if (type == CFStringGetTypeID()) {
        CFStringRef string = value;
        CFHashCode hash = 5381;
        for (CFIndex i = 0; i < string->length; ++i) hash = hash * 33 + unitAt(string, i);
        return hash;
    }
    if (type == CFDateGetTypeID()) {
        double time = ((CFDateRef)value)->time;
        uint64_t bits = 0;
        if (time != 0) memcpy(&bits, &time, sizeof(bits));
        return bits ^ (bits >> 32);
    }
    return (CFHashCode)value;
}
CFStringRef CFCopyTypeIDDescription(CFTypeID type) {
    if (type == CFStringGetTypeID()) return CFSTR("CFString");
    if (type == CFDateGetTypeID()) return CFSTR("CFDate");
    if (type == CFAllocatorGetTypeID()) return CFSTR("CFAllocator");
    return NULL;
}
CFAbsoluteTime CFAbsoluteTimeGetCurrent(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_REALTIME, &now)) return 0;
    return (double)now.tv_sec - kCFAbsoluteTimeIntervalSince1970 + (double)now.tv_nsec / 1000000000.0;
}
CFDateRef CFDateCreate(CFAllocatorRef allocator, CFAbsoluteTime time) {
    allocator = allocatorOrDefault(allocator);
    struct __CFDate *date = CFAllocatorAllocate(allocator, sizeof(*date), 0);
    if (!date) return NULL;
    date->header = (Header){&dateKind, 0, 1};
    date->allocator = CFRetain(allocator);
    date->time = time;
    return date;
}
CFAbsoluteTime CFDateGetAbsoluteTime(CFDateRef date) { return date ? date->time : 0; }
