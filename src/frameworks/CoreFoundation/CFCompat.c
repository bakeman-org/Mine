/* SPDX-License-Identifier: MIT */
#include <CoreFoundation/CoreFoundation.h>
#include <strings.h>

CFStringRef const kCFBundleExecutableKey = CFSTR("CFBundleExecutable");

CFStringRef CFURLCopyScheme(CFURLRef url)
{
    if (!url) return NULL;
    CFStringRef string = CFURLGetString(url);
    if (!string) return NULL;
    CFRange colon = CFStringFind(string, CFSTR(":"), 0);
    if (colon.location == kCFNotFound) return NULL;
    return CFStringCreateWithSubstring(NULL, string, (CFRange){0, colon.location});
}

void CFArrayApplyFunction(CFArrayRef array, CFRange range, CFArrayApplierFunction applier, void *context)
{
    if (!array || !applier || range.length <= 0) return;
    CFIndex count = CFArrayGetCount(array);
    CFIndex start = range.location < 0 ? 0 : range.location;
    for (CFIndex i = start; i < count && i < start + range.length; ++i)
        applier(CFArrayGetValueAtIndex(array, i), context);
}

void CFStringAppendCharacters(CFMutableStringRef string, const UniChar *characters, CFIndex length)
{
    if (!string || !characters || length <= 0) return;
    CFStringRef addition = CFStringCreateWithCharacters(NULL, characters, length);
    if (!addition) return;
    CFStringAppend(string, addition);
    CFRelease(addition);
}

CFMutableStringRef CFStringCreateMutableWithExternalCharactersNoCopy(CFAllocatorRef allocator,
    UniChar *characters, CFIndex length, CFIndex capacity, CFAllocatorRef deallocator)
{
    (void)characters;
    (void)capacity;
    (void)deallocator;
    return CFStringCreateMutable(allocator, length);
}

void CFStringSetExternalCharactersNoCopy(CFMutableStringRef string, UniChar *characters,
    CFIndex length, CFIndex capacity)
{
    (void)capacity;
    if (!string) return;
    if (!characters || length <= 0) {
        CFStringReplaceAll(string, CFSTR(""));
        return;
    }
    CFStringRef replacement = CFStringCreateWithCharacters(NULL, characters, length);
    if (!replacement) return;
    CFStringReplaceAll(string, replacement);
    CFRelease(replacement);
}

CFRange CFStringGetRangeOfComposedCharactersAtIndex(CFStringRef string, CFIndex index)
{
    CFIndex length = CFStringGetLength(string);
    if (index < 0 || index >= length) return (CFRange){index, 0};
    UniChar unit = CFStringGetCharacterAtIndex(string, index);
    CFIndex count = 1;
    if (unit >= 0xD800 && unit <= 0xDBFF && index + 1 < length) {
        UniChar next = CFStringGetCharacterAtIndex(string, index + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) count = 2;
    }
    return (CFRange){index, count};
}

CFStringRef CFStringConvertEncodingToIANACharSetName(CFStringEncoding encoding)
{
    switch (encoding) {
        case kCFStringEncodingASCII: return CFSTR("US-ASCII");
        case kCFStringEncodingISOLatin1: return CFSTR("ISO-8859-1");
        case 0x0b01: return CFSTR("ISO-8859-1");
        case 0x0920: return CFSTR("Windows-1252");
        case 0x0021: return CFSTR("EUC-JP");
        case 0x0bff: return CFSTR("Windows-1252");
        case 0x0420: return CFSTR("KOI8-R");
        case 0x0202: return CFSTR("ISO-8859-2");
        case 0x0502: return CFSTR("UTF-16BE");
        case 0x0500: return CFSTR("UTF-16");
        case 0x0503: return CFSTR("UTF-16LE");
        case 0x0504: return CFSTR("UTF-32");
        case 0x0501: return CFSTR("UTF-32BE");
        case 0x0820: return CFSTR("Big5");
        case kCFStringEncodingMacRoman: return CFSTR("macintosh");
        case kCFStringEncodingUTF8:
        case kCFStringEncodingUTF16:
        case kCFStringEncodingUTF16BE:
        case kCFStringEncodingUTF16LE:
        case kCFStringEncodingUTF32:
        case kCFStringEncodingUTF32BE:
        case kCFStringEncodingUTF32LE:
        default: return CFSTR("UTF-8");
    }
}

CFStringEncoding CFStringConvertIANACharSetNameToEncoding(CFStringRef name)
{
    char bytes[64];
    if (!name || !CFStringGetCString(name, bytes, sizeof(bytes), kCFStringEncodingUTF8))
        return kCFStringEncodingInvalidId;
    static const struct {
        const char *name;
        CFStringEncoding encoding;
    } encodings[] = {
        {"macintosh", kCFStringEncodingMacRoman},
        {"Windows-1252", 0x0500},
        {"ISO-8859-1", kCFStringEncodingISOLatin1},
        {"ISO-8859-2", 0x0202},
        {"US-ASCII", kCFStringEncodingASCII},
        {"UTF-8", kCFStringEncodingUTF8},
        {"UTF-16", kCFStringEncodingUTF16},
        {"UTF-16BE", kCFStringEncodingUTF16BE},
        {"UTF-16LE", kCFStringEncodingUTF16LE},
        {"UTF-32", kCFStringEncodingUTF32},
        {"UTF-32BE", kCFStringEncodingUTF32BE},
        {"UTF-32LE", kCFStringEncodingUTF32LE},
        {"ISO-2022-JP", 0x0820},
        {"EUC-JP", 0x0920},
        {"EUC-KR", 0x0940},
        {"Shift_JIS", 0x0a01},
        {"KOI8-R", 0x0a02},
        {"Big5", 0x0a03},
    };
    for (size_t i = 0; i < sizeof(encodings) / sizeof(encodings[0]); ++i)
        if (!strcasecmp(bytes, encodings[i].name)) return encodings[i].encoding;
    return kCFStringEncodingInvalidId;
}
