/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSArchiver.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSURL.h>
#import <objc/runtime.h>
#include <charconv>
#include <cstdarg>
#include <cstring>
#include <string>
#include <string_view>

namespace {
constexpr int8_t wordTag = -127, integerTag = -126, realTag = -125, literalTag = -124;
constexpr int8_t nullTag = -123, endTag = -122, firstReference = -110;
constexpr unsigned nestingLimit = 128;

[[noreturn]] void invalidArchive(NSString *reason) { mineRaise(NSInvalidUnarchiveOperationException, reason); }

std::string_view coreType(std::string_view type) {
    while (!type.empty() && std::strchr("rnNoORV",type.front())) type.remove_prefix(1);
    return type;
}

std::string_view takeType(std::string_view &types) {
    const char *start = types.data();
    std::string_view type = coreType(types);
    if (type.empty()) invalidArchive(@"Missing typedstream value encoding");
    size_t length = 1;
    if (type.front() == '[' || type.front() == '{') {
        unsigned depth = 1;
        while (length < type.size() && depth) {
            char ch = type[length++];
            if (ch == '[' || ch == '{') ++depth;
            if (ch == ']' || ch == '}') --depth;
            if (depth > nestingLimit) invalidArchive(@"Typedstream value encoding nesting is too deep");
        }
        if (depth) invalidArchive(@"Incomplete compound typedstream value encoding");
    }
    length += type.data() - start;
    std::string_view result = types.substr(0,length);
    types.remove_prefix(length);
    return result;
}

struct ArrayType { size_t count; std::string_view element; };
ArrayType arrayType(std::string_view type) {
    if (type.size() < 4 || type.front() != '[' || type.back() != ']') invalidArchive(@"Malformed typedstream array type");
    const char *end = type.data() + type.size() - 1;
    size_t count;
    auto result = std::from_chars(type.data()+1,end,count);
    if (result.ec != std::errc{} || result.ptr == end) invalidArchive(@"Malformed typedstream array count");
    std::string_view remaining(result.ptr,end-result.ptr);
    auto element = takeType(remaining);
    if (!remaining.empty()) invalidArchive(@"Invalid typedstream array element type");
    return {count,element};
}

std::string_view membersOf(std::string_view type) {
    size_t separator = type.find('=');
    if (separator == type.npos || type.back() != '}') invalidArchive(@"Malformed typedstream structure type");
    return type.substr(separator+1,type.size()-separator-2);
}

size_t localSize(std::string_view type, NSUInteger *alignment = nullptr) {
    std::string encoding(type);
    NSUInteger size = 0;
    NSGetSizeAndAlignment(encoding.c_str(),&size,alignment);
    return size;
}

template<typename T> void storeValue(void *destination, T value) {
    std::memcpy(destination,&value,sizeof(value));
}
}

@interface MineArchivedClass : NSObject {
  @public NSString *name;
    NSInteger version;
}
@end
@implementation MineArchivedClass
- (void)dealloc { [name release]; [super dealloc]; }
@end

typedef enum { ReferenceObject, ReferenceClass, ReferenceCString } ArchiveReferenceKind;
@interface MineArchiveReference : NSObject {
  @public ArchiveReferenceKind kind;
    id value;
}
@end
@implementation MineArchiveReference
- (void)dealloc { [value release]; [super dealloc]; }
@end

@interface NSUnarchiver ()
- (int8_t)mineHead;
- (int64_t)mineInteger:(int8_t)head signedValue:(BOOL)signedValue;
- (id)mineObject;
@end

static NSMutableDictionary *archiveClassNames;

@implementation NSUnarchiver {
    NSData *_data;
    const uint8_t *_cursor, *_end;
    NSMutableArray<NSData *> *_strings;
    NSMutableArray<NSData *> *_decodedData;
    NSMutableArray<MineArchiveReference *> *_references;
    NSMutableDictionary *_localNames, *_versions;
    unsigned int _systemVersion;
    unsigned _depth;
    BOOL _littleEndian;
}
- (instancetype)initForReadingWithData:(NSData *)data {
    if (![data isKindOfClass:NSData.class] || data.length < 14) { [self release]; return nil; }
    const uint8_t *bytes = static_cast<const uint8_t *>(data.bytes);
    BOOL little = !memcmp(bytes+2,"streamtyped",11);
    if (bytes[0] != 4 || bytes[1] != 11 || (!little && memcmp(bytes+2,"typedstream",11))) {
        [self release]; return nil;
    }
    if ((self = [super init])) {
        _data = [data copy]; _cursor = static_cast<const uint8_t *>(_data.bytes)+13; _end = _cursor+_data.length-13;
        _littleEndian = little;
        @try { _systemVersion = (unsigned int)[self mineInteger:[self mineHead] signedValue:NO]; }
        @catch (NSException *exception) { [self release]; return nil; }
        _strings = [NSMutableArray new]; _decodedData = [NSMutableArray new]; _references = [NSMutableArray new];
        _localNames = [NSMutableDictionary new]; _versions = [NSMutableDictionary new];
    }
    return self;
}
+ (id)unarchiveObjectWithData:(NSData *)data {
    NSUnarchiver *reader = [[[self alloc] initForReadingWithData:data] autorelease];
    return [reader decodeObject];
}
+ (id)unarchiveObjectWithFile:(NSString *)path { return [self unarchiveObjectWithData:[NSData dataWithContentsOfFile:path]]; }
+ (void)decodeClassName:(NSString *)archiveName asClassName:(NSString *)className {
    if (!archiveName.length) return;
    @synchronized (NSUnarchiver.class) {
        if (!archiveClassNames) archiveClassNames = [NSMutableDictionary new];
        if (className) archiveClassNames[archiveName] = [[className copy] autorelease];
        else [archiveClassNames removeObjectForKey:archiveName];
    }
}
+ (NSString *)classNameDecodedForArchiveClassName:(NSString *)archiveName {
    if (!archiveName.length) return nil;
    @synchronized (NSUnarchiver.class) { return [[archiveClassNames[archiveName] retain] autorelease]; }
}
- (void)decodeClassName:(NSString *)archiveName asClassName:(NSString *)className {
    if (!archiveName.length) return;
    if (className) _localNames[archiveName] = [[className copy] autorelease];
    else [_localNames removeObjectForKey:archiveName];
}
- (NSString *)classNameDecodedForArchiveClassName:(NSString *)archiveName {
    return _localNames[archiveName] ?: [NSUnarchiver classNameDecodedForArchiveClassName:archiveName];
}
- (unsigned int)systemVersion { return _systemVersion; }
- (BOOL)isAtEnd { return _cursor == _end; }
- (NSInteger)versionForClassName:(NSString *)name { return _versions[name] ? [_versions[name] integerValue] : NSNotFound; }
- (const uint8_t *)mineRead:(NSUInteger)length {
    if (length > (NSUInteger)(_end-_cursor)) invalidArchive(@"Truncated typedstream data");
    const uint8_t *result = _cursor;
    _cursor += length;
    return result;
}
- (int8_t)mineHead { return (int8_t)*[self mineRead:1]; }
- (uint64_t)mineBits:(unsigned)width {
    const uint8_t *bytes = [self mineRead:width];
    uint64_t result = 0;
    for (unsigned index=0; index<width; ++index)
        result = (result << 8) | bytes[_littleEndian ? width-index-1 : index];
    return result;
}
- (int64_t)mineInteger:(int8_t)head signedValue:(BOOL)signedValue {
    if (head == wordTag) {
        uint16_t value = (uint16_t)[self mineBits:2];
        return signedValue ? (int16_t)value : value;
    }
    if (head == integerTag) {
        uint32_t value = (uint32_t)[self mineBits:4];
        return signedValue ? (int64_t)(int32_t)value : value;
    }
    if (head < firstReference) invalidArchive(@"Invalid typedstream integer marker");
    return signedValue ? head : (uint8_t)head;
}
- (NSUInteger)mineIndex:(int8_t)head count:(NSUInteger)count {
    int64_t index = [self mineInteger:head signedValue:YES]-firstReference;
    if (index < 0 || (uint64_t)index >= count) invalidArchive(@"Invalid typedstream backreference");
    return (NSUInteger)index;
}
- (NSData *)mineLiteralBytes:(int8_t)head {
    if (head == nullTag) return nil;
    NSUInteger length = (NSUInteger)[self mineInteger:head signedValue:NO];
    const uint8_t *bytes = [self mineRead:length];
    return [NSData dataWithBytesNoCopy:(void *)bytes length:length freeWhenDone:NO];
}
- (NSData *)mineSharedBytes:(int8_t)head {
    if (head == nullTag) return nil;
    if (head != literalTag) return _strings[[self mineIndex:head count:_strings.count]];
    NSData *bytes = [self mineLiteralBytes:[self mineHead]];
    if (!bytes) invalidArchive(@"Missing typedstream shared value");
    [_strings addObject:bytes];
    return bytes;
}
- (MineArchiveReference *)mineReference:(ArchiveReferenceKind)kind value:(id)value {
    MineArchiveReference *entry = [MineArchiveReference new];
    entry->kind = kind; entry->value = [value retain];
    [_references addObject:entry]; [entry release];
    return entry;
}
- (id)mineReadReference:(int8_t)head kind:(ArchiveReferenceKind)kind {
    MineArchiveReference *entry = _references[[self mineIndex:head count:_references.count]];
    if (entry->kind != kind || !entry->value) invalidArchive(@"Unexpected typedstream backreference type");
    return entry->value;
}
- (NSString *)mineString:(NSData *)bytes {
    return bytes ? [[[NSString alloc] initWithBytes:bytes.bytes length:bytes.length encoding:NSUTF8StringEncoding] autorelease] : nil;
}
- (const char *)mineCString {
    int8_t head = [self mineHead];
    if (head == nullTag) return NULL;
    if (head != literalTag) return static_cast<const char *>([(NSData *)[self mineReadReference:head kind:ReferenceCString] bytes]);
    NSData *bytes = [self mineSharedBytes:[self mineHead]];
    if (!bytes || (bytes.length && memchr(bytes.bytes,0,bytes.length))) invalidArchive(@"Invalid typedstream C string");
    NSMutableData *terminated = [NSMutableData dataWithData:bytes];
    const char end = '\0'; [terminated appendBytes:&end length:1];
    [self mineReference:ReferenceCString value:terminated];
    return static_cast<const char *>(terminated.bytes);
}
- (MineArchivedClass *)mineClass {
    MineArchivedClass *first = nil;
    int8_t head = [self mineHead];
    for (unsigned depth=0; head == literalTag; ++depth, head=[self mineHead]) {
        if (depth >= nestingLimit) invalidArchive(@"Typedstream class inheritance is too deep");
        NSData *nameBytes = [self mineSharedBytes:[self mineHead]];
        NSString *name = [self mineString:nameBytes];
        if (!name.length || memchr(nameBytes.bytes,0,nameBytes.length))
            invalidArchive(@"Invalid typedstream class name");
        MineArchivedClass *entry = [MineArchivedClass new];
        entry->name = [name copy]; entry->version = (NSInteger)[self mineInteger:[self mineHead] signedValue:YES];
        _versions[name] = @(entry->version);
        [self mineReference:ReferenceClass value:entry];
        if (!first) first = entry;
        [entry release];
    }
    MineArchivedClass *last = head == nullTag ? nil : [self mineReadReference:head kind:ReferenceClass];
    return first ?: last;
}
- (NSNumber *)mineNumber:(char)type {
    if (type == 'c') return @([self mineHead]);
    if (type == 'C') return @((uint8_t)[self mineHead]);
    if (type == 'B') {
        unsigned value = (uint8_t)[self mineHead];
        if (value > 1) invalidArchive(@"Invalid typedstream boolean value");
        return @((BOOL)value);
    }
    int8_t head = [self mineHead];
    if (type == 'f' || type == 'd') {
        if (head != realTag) {
            int64_t integer = [self mineInteger:head signedValue:YES];
            return type == 'f' ? @((float)integer) : @((double)integer);
        }
        if (type == 'f') {
            uint32_t bits = (uint32_t)[self mineBits:4];
            float value; std::memcpy(&value,&bits,sizeof(value));
            return @(value);
        }
        uint64_t bits = [self mineBits:8];
        double value; std::memcpy(&value,&bits,sizeof(value));
        return @(value);
    }
    int64_t value = [self mineInteger:head signedValue:std::strchr("silq",type)!=nullptr];
    switch (type) {
        case 's': return @((short)value);
        case 'S': return @((unsigned short)value);
        case 'i': return @((int)value);
        case 'I': return @((unsigned)value);
        case 'l': return @((long)value);
        case 'L': return @((unsigned long)value);
        case 'q': return @((long long)value);
        case 'Q': return @((unsigned long long)value);
        default: invalidArchive(@"Unsupported typedstream number encoding");
    }
}
- (std::string_view)mineTypes {
    NSData *bytes = [self mineSharedBytes:[self mineHead]];
    if (!bytes.length || memchr(bytes.bytes,0,bytes.length)) invalidArchive(@"Missing typedstream type encoding");
    return {static_cast<const char *>(bytes.bytes),bytes.length};
}
- (void)mineDecode:(std::string_view)actual expected:(std::string_view)expected destination:(void *)destination depth:(unsigned)depth {
    actual=coreType(actual); expected=coreType(expected);
    if (depth >= nestingLimit || actual.empty() || expected.empty()) invalidArchive(@"Invalid compound typedstream value");
    char tag = actual.front(), type = expected.front();
    if (tag == '[' && type == '[') {
        auto from = arrayType(actual), to = arrayType(expected);
        if (from.count != to.count) invalidArchive(@"Unexpected typedstream array length");
        if ((from.element == "c" || from.element == "C") && (to.element == "c" || to.element == "C")) {
            const uint8_t *bytes = [self mineRead:from.count];
            if (from.count) std::memcpy(destination,bytes,from.count);
            return;
        }
        size_t width = localSize(to.element);
        if (!width || to.count > SIZE_MAX/width || to.count > (NSUInteger)(_end-_cursor))
            invalidArchive(@"Invalid typedstream array width");
        for (NSUInteger index=0; index<to.count; ++index)
            [self mineDecode:from.element expected:to.element destination:(char *)destination+index*width depth:depth+1];
        return;
    }
    if (tag == '{' && type == '{') {
        auto from = membersOf(actual), to = membersOf(expected);
        NSUInteger offset = 0;
        while (!from.empty() && !to.empty()) {
            auto source = takeType(from), target = takeType(to);
            NSUInteger alignment = 0, size = localSize(target,&alignment);
            if (!size || !alignment) invalidArchive(@"Invalid typedstream structure field");
            offset = (offset+alignment-1)/alignment*alignment;
            [self mineDecode:source expected:target destination:(char *)destination+offset depth:depth+1];
            offset += size;
        }
        if (!from.empty() || !to.empty()) invalidArchive(@"Unexpected typedstream structure layout");
        return;
    }
    BOOL numeric = std::strchr("cCBsSiIlLqQfd",tag) && std::strchr("cCBsSiIlLqQfd",type);
    if (numeric) {
        NSNumber *value = [self mineNumber:tag];
        switch (type) {
            case 'c': storeValue(destination,value.charValue); break;
            case 'C': storeValue(destination,value.unsignedCharValue); break;
            case 'B': storeValue(destination,(bool)value.boolValue); break;
            case 's': storeValue(destination,value.shortValue); break;
            case 'S': storeValue(destination,value.unsignedShortValue); break;
            case 'i': storeValue(destination,value.intValue); break;
            case 'I': storeValue(destination,value.unsignedIntValue); break;
            case 'l': storeValue(destination,value.longValue); break;
            case 'L': storeValue(destination,value.unsignedLongValue); break;
            case 'q': storeValue(destination,value.longLongValue); break;
            case 'Q': storeValue(destination,value.unsignedLongLongValue); break;
            case 'f': storeValue(destination,value.floatValue); break;
            case 'd': storeValue(destination,value.doubleValue); break;
        }
        return;
    }
    if (tag != type) invalidArchive(@"Unexpected typedstream value type");
    switch (type) {
        case '@': storeValue(destination,[self mineObject]); return;
        case '#': {
            MineArchivedClass *entry = [self mineClass];
            NSString *name = entry ? [self classNameDecodedForArchiveClassName:entry->name] ?: entry->name : nil;
            storeValue(destination,name ? NSClassFromString(name) : Nil);
            return;
        }
        case '*': {
            const char *string = [self mineCString];
            char *result = string ? strdup(string) : nullptr;
            if (string && !result) mineRaise(NSMallocException,@"Could not allocate an unarchived C string");
            storeValue(destination,result); return;
        }
        case ':': {
            NSString *selector = [self mineString:[self mineSharedBytes:[self mineHead]]];
            storeValue(destination,selector.length ? NSSelectorFromString(selector) : (SEL)nullptr); return;
        }
        default: invalidArchive(@"Unsupported typedstream value type");
    }
}
- (void)decodeValueOfObjCType:(const char *)type at:(void *)destination {
    [self decodeValueOfObjCType:type at:destination size:type ? localSize(type) : 0];
}
- (void)decodeValueOfObjCType:(const char *)type at:(void *)destination size:(NSUInteger)size {
    if (!type || !destination || size < localSize(type)) invalidArchive(@"Insufficient typedstream destination storage");
    auto remaining = [self mineTypes];
    auto actual = takeType(remaining);
    if (!remaining.empty()) invalidArchive(@"Expected one typedstream value");
    [self mineDecode:actual expected:type destination:destination depth:0];
}
- (void)decodeValuesOfObjCTypes:(const char *)types, ... {
    if (!types || !*types) invalidArchive(@"Missing expected typedstream encoding");
    auto actual = [self mineTypes];
    std::string_view expected(types);
    va_list destinations; va_start(destinations,types);
    @try {
        while (!actual.empty() && !expected.empty()) {
            void *destination = va_arg(destinations,void *);
            if (!destination) invalidArchive(@"Missing typedstream destination");
            [self mineDecode:takeType(actual) expected:takeType(expected) destination:destination depth:0];
        }
        if (!actual.empty() || !expected.empty()) invalidArchive(@"Unexpected typedstream value count");
    } @finally { va_end(destinations); }
}
- (void)decodeArrayOfObjCType:(const char *)type count:(NSUInteger)count at:(void *)array {
    if (!type || (!array && count)) invalidArchive(@"Missing typedstream array destination");
    std::string expected = "[" + std::to_string(count) + type + "]";
    char unused;
    [self decodeValueOfObjCType:expected.c_str() at:array ?: &unused];
}
- (id)decodeObject { id value = nil; [self decodeValueOfObjCType:"@" at:&value]; return value; }
- (NSData *)decodeDataObject {
    int length = 0; [self decodeValueOfObjCType:"i" at:&length];
    if (length < 0 || (NSUInteger)length > (NSUInteger)(_end-_cursor)) invalidArchive(@"Invalid typedstream data length");
    auto encoding = [self mineTypes];
    auto array = arrayType(encoding);
    if (array.count != (NSUInteger)length || (array.element != "c" && array.element != "C"))
        invalidArchive(@"Unexpected typedstream data encoding");
    return [NSData dataWithBytes:[self mineRead:array.count] length:array.count];
}
- (void *)decodeBytesWithReturnedLength:(NSUInteger *)length {
    NSData *data = [self decodeDataObject];
    [_decodedData addObject:data];
    if (length) *length = data.length;
    return (void *)data.bytes;
}
- (void)replaceObject:(id)object withObject:(id)replacement {
    if (!object || !replacement || object == replacement) return;
    for (MineArchiveReference *entry in _references) {
        if (entry->kind == ReferenceObject && entry->value == object) {
            [replacement retain]; [entry->value release]; entry->value = replacement;
        }
    }
}
- (NSUInteger)mineCollectionCount:(BOOL)unsignedCount {
    unsigned count = 0;
    if (unsignedCount) [self decodeValueOfObjCType:"I" at:&count];
    else {
        int signedCount = 0; [self decodeValueOfObjCType:"i" at:&signedCount];
        if (signedCount < 0) invalidArchive(@"Negative typedstream collection length");
        count = (unsigned)signedCount;
    }
    if (count > (NSUInteger)(_end-_cursor)) invalidArchive(@"Invalid typedstream collection length");
    return count;
}
- (id)mineCollection:(Class)type reference:(MineArchiveReference *)reference {
    BOOL dictionary = type == NSDictionary.class || type == NSMutableDictionary.class;
    BOOL set = type == NSSet.class || type == NSMutableSet.class;
    NSUInteger count = [self mineCollectionCount:set];
    id collection = dictionary ? (id)[NSMutableDictionary dictionaryWithCapacity:count] :
                    set ? (id)[NSMutableSet setWithCapacity:count] : (id)[NSMutableArray arrayWithCapacity:count];
    reference->value = [collection retain];
    for (NSUInteger index=0; index<count; ++index) {
        id item = [self decodeObject];
        if (!item) invalidArchive(@"Nil value in typedstream collection");
        if (dictionary) {
            id value = [self decodeObject];
            if (!value || ![item respondsToSelector:@selector(copyWithZone:)]) invalidArchive(@"Invalid typedstream dictionary entry");
            [(NSMutableDictionary *)collection setObject:value forKey:item];
        } else [collection addObject:item];
    }
    if (type == NSDictionary.class || type == NSSet.class || type == NSArray.class) return [[collection copy] autorelease];
    return collection;
}
- (id)mineBuiltin:(Class)type reference:(MineArchiveReference *)reference {
    if (type == NSString.class || type == NSMutableString.class) {
        if ([self mineTypes] != "+") invalidArchive(@"Invalid typedstream string encoding");
        NSString *string = [self mineString:[self mineLiteralBytes:[self mineHead]]];
        if (!string) invalidArchive(@"Invalid typedstream string characters");
        return type == NSString.class ? string : [[string mutableCopy] autorelease];
    }
    if (type == NSData.class || type == NSMutableData.class) {
        NSData *data = [self decodeDataObject];
        return type == NSData.class ? data : [[data mutableCopy] autorelease];
    }
    if (type == NSArray.class || type == NSMutableArray.class || type == NSDictionary.class || type == NSMutableDictionary.class ||
        type == NSSet.class || type == NSMutableSet.class) return [self mineCollection:type reference:reference];
    if (type == NSNumber.class || type == NSValue.class) {
        if ([self mineTypes] != "*") invalidArchive(@"Missing typedstream numeric type");
        const char *encoding = [self mineCString];
        if (!encoding || !*encoding) invalidArchive(@"Missing typedstream value type");
        auto actual = [self mineTypes];
        if (type == NSNumber.class) {
            if (actual.size() != 1 || !std::strchr("cCBsSiIlLqQfd",actual.front())) invalidArchive(@"Unsupported typedstream NSNumber encoding");
            return [self mineNumber:actual.front()];
        }
        size_t size = localSize(encoding);
        if (!size || size > 1024 * 1024) invalidArchive(@"Invalid typedstream NSValue width");
        NSMutableData *bytes = [NSMutableData dataWithLength:size];
        [self mineDecode:actual expected:encoding destination:bytes.mutableBytes depth:0];
        return [NSValue valueWithBytes:bytes.bytes objCType:encoding];
    }
    if (type == NSDate.class) {
        double interval; [self decodeValueOfObjCType:"d" at:&interval];
        return [NSDate dateWithTimeIntervalSinceReferenceDate:interval];
    }
    if (type == NSURL.class) {
        char relative; [self decodeValueOfObjCType:"c" at:&relative];
        if (relative != 0 && relative != 1) invalidArchive(@"Invalid typedstream URL mode");
        NSURL *base = relative ? [self decodeObject] : nil;
        NSString *string = [self decodeObject];
        if (![string isKindOfClass:NSString.class] || (relative && ![base isKindOfClass:NSURL.class]))
            invalidArchive(@"Invalid typedstream URL fields");
        return [NSURL URLWithString:string relativeToURL:base];
    }
    if (type == NSNull.class) return NSNull.null;
    if (type == NSObject.class) return [[[NSObject alloc] init] autorelease];
    return nil;
}
- (id)mineObject {
    int8_t head = [self mineHead];
    if (head == nullTag) return nil;
    if (head != literalTag) return [self mineReadReference:head kind:ReferenceObject];
    if (_depth >= nestingLimit) invalidArchive(@"Typedstream object nesting is too deep");
    ++_depth;
    @try {
        MineArchiveReference *reference = [self mineReference:ReferenceObject value:nil];
        MineArchivedClass *record = [self mineClass];
        if (!record) invalidArchive(@"Missing typedstream object class");
        NSString *name = [self classNameDecodedForArchiveClassName:record->name] ?: record->name;
        _versions[name] = @(record->version);
        Class type = NSClassFromString(name);
        if (!type) invalidArchive([NSString stringWithFormat:@"Unknown typedstream class %@",name]);
        id decoded = [self mineBuiltin:type reference:reference];
        if (!decoded && [type instancesRespondToSelector:@selector(initWithCoder:)]) {
            id object = [type allocWithZone:self.objectZone];
            reference->value = [object retain];
            decoded = [[object initWithCoder:self] autorelease];
        }
        if (!decoded || [self mineHead] != endTag) invalidArchive(@"Incomplete typedstream object decoding");
        decoded = [decoded awakeAfterUsingCoder:self] ?: decoded;
        [decoded retain]; [reference->value release]; reference->value = decoded;
        return [[decoded retain] autorelease];
    } @finally { --_depth; }
}
- (void)dealloc {
    [_data release]; [_strings release]; [_decodedData release]; [_references release]; [_localNames release]; [_versions release];
    [super dealloc];
}
@end
