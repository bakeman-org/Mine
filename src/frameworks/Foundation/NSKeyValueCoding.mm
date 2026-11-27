/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineKeyValue.h"
#import "MineInvocationABI.h"
#import <Foundation/NSNull.h>
#import <Foundation/NSNumber.h>
#include <initializer_list>
#import <objc/message.h>
#include <string.h>
#include <unicode/uchar.h>

NSExceptionName const NSUndefinedKeyException = @"NSUnknownKeyException";
NSString *const NSTargetObjectUserInfoKey = @"NSTargetObjectUserInfoKey",
                *const NSUnknownUserInfoKey = @"NSUnknownUserInfoKey";
NSString *NSStringFromSelector(SEL s) {
    return s ? [NSString stringWithUTF8String:sel_getName(s)] : nil;
}
SEL NSSelectorFromString(NSString *s) {
    return s ? sel_registerName(s.UTF8String) : NULL;
}
NSString *NSStringFromClass(Class c) {
    return c ? [NSString stringWithUTF8String:class_getName(c)] : nil;
}
Class NSClassFromString(NSString *s) {
    return s ? objc_lookUpClass(s.UTF8String) : Nil;
}
id NSAllocateObject(Class objectClass,NSUInteger extraBytes,NSZone *zone) {
    (void)zone;
    if (!objectClass) return nil;
    size_t instanceSize=class_getInstanceSize(objectClass);
    if (extraBytes>SIZE_MAX-instanceSize) return nil;
    return class_createInstance(objectClass,extraBytes);
}
void NSDeallocateObject(id object) {
    if (object) object_dispose(object);
}
NSString *NSStringFromProtocol(Protocol *p) {
    return p ? [NSString stringWithUTF8String:protocol_getName(p)] : nil;
}
Protocol *NSProtocolFromString(NSString *s) {
    return s ? objc_getProtocol(s.UTF8String) : nil;
}
SEL mineKeySelector(NSString *prefix, NSString *key, NSString *suffix) {
    if (!key.length)
        mineRaise(NSInvalidArgumentException, @"Empty property key");
    unichar first = [key characterAtIndex:0];
    first = (unichar)u_toupper(first);
    NSString *name = [prefix stringByAppendingString:[NSString stringWithCharacters:&first
                                                                             length:1]];
    return NSSelectorFromString(
        [[name stringByAppendingString:[key substringFromIndex:1]] stringByAppendingString:suffix]);
}
NSArray *mineKeyPath(NSString *path) {
    if (!path.length)
        mineRaise(NSInvalidArgumentException, @"Empty property path");
    NSMutableArray *parts = [NSMutableArray array];
    NSUInteger start = 0, n = path.length;
    for (NSUInteger i = 0; i <= n; i++)
        if (i == n || [path characterAtIndex:i] == '.') {
            if (i == start)
                mineRaise(NSInvalidArgumentException, @"Empty component in key path");
            [parts addObject:[path substringWithRange:NSMakeRange(start, i - start)]];
            start = i + 1;
        }
    return parts;
}
static const char *unqualified(const char *p) {
    while (*p && strchr("rnNoORV", *p))
        p++;
    return p;
}
#define NUMERIC_TYPES(F)                                                                           \
    F('c', signed char, Char, charValue)                                                           \
    F('C', unsigned char, UnsignedChar, unsignedCharValue) F('s', short, Short, shortValue)        \
        F('S', unsigned short, UnsignedShort, unsignedShortValue) F('i', int, Int, intValue)       \
            F('I', unsigned int, UnsignedInt, unsignedIntValue) F('l', int, Int, intValue)         \
                F('L', unsigned int, UnsignedInt, unsignedIntValue)                                \
                    F('q', long long, LongLong, longLongValue)                                     \
                        F('Q', unsigned long long, UnsignedLongLong, unsignedLongLongValue)        \
                            F('f', float, Float, floatValue) F('d', double, Double, doubleValue)   \
                                F('B', bool, Bool, boolValue)

static id box(const char *encoding, const void *bytes) {
    switch (*unqualified(encoding)) {
    case '@':
    case '#':
        return *static_cast<id const *>(bytes);
#define BOX(code, T, factory, getter)                                                              \
    case code: {                                                                                   \
        T v;                                                                                       \
        memcpy(&v, bytes, sizeof(v));                                                              \
        return [NSNumber numberWith##factory:v];                                                   \
    }
        NUMERIC_TYPES(BOX)
#undef BOX
    default:
        return [NSValue valueWithBytes:bytes objCType:encoding];
    }
}
static void unbox(id value, const char *encoding, void *bytes) {
    const char *type = unqualified(encoding);
    switch (*type) {
    case '@':
    case '#':
        memcpy(bytes, &value, sizeof(value));
        return;
#define UNBOX(code, T, factory, getter)                                                            \
    case code: {                                                                                   \
        T v = (T)[value getter];                                                                   \
        memcpy(bytes, &v, sizeof(v));                                                              \
        return;                                                                                    \
    }
        NUMERIC_TYPES(UNBOX)
#undef UNBOX
    default: {
        if (![value isKindOfClass:[NSValue class]] || strcmp([value objCType], encoding))
            mineRaise(NSInvalidArgumentException, @"Value type does not match the property");
        NSUInteger size;
        NSGetSizeAndAlignment(encoding, &size, NULL);
        [value getValue:bytes size:size];
        return;
    }
    }
}
/* Clang emits the appropriate register or indirect-result ABI
 * for each public aggregate. Ivars of other encodings can still be boxed by size. */
static BOOL typedAccessor(const char *encoding) {
    const char *type=unqualified(encoding);
    if (*type && strchr("@#^*:cCsSiIlLqQfdB",*type)) return YES;
    return !strcmp(type,@encode(NSPoint)) || !strcmp(type,@encode(NSSize)) ||
           !strcmp(type,@encode(NSRect)) || !strcmp(type,@encode(NSRange));
}
template <class Action>
static auto withType(const char *encoding, Action action)
    -> decltype(action.template operator()<id>()) {
    const char *type = unqualified(encoding);
    switch (*type) {
    case '@':
    case '#':
        return action.template operator()<id>();
    case '^':
    case '*':
    case ':':
        return action.template operator()<void *>();
#define APPLY(code, T, factory, getter)                                                            \
    case code:                                                                                     \
        return action.template operator()<T>();
        NUMERIC_TYPES(APPLY)
#undef APPLY
    default:
        if (!strcmp(type, @encode(NSPoint)))
            return action.template operator()<NSPoint>();
        if (!strcmp(type, @encode(NSSize)))
            return action.template operator()<NSSize>();
        if (!strcmp(type, @encode(NSRect)))
            return action.template operator()<NSRect>();
        if (!strcmp(type, @encode(NSRange)))
            return action.template operator()<NSRange>();
        mineRaise(NSInvalidArgumentException, @"Unsupported accessor calling convention");
    }
}
template <class T> static void observedSet(id self, SEL cmd, T value) {
    Class base = Nil;
    NSString *key = mineObservedSetterKey(self, cmd, &base);
    IMP original = class_getMethodImplementation(base, cmd);
    if (!key) {
        ((void (*)(id, SEL, T))original)(self, cmd, value);
        return;
    }
    [self willChangeValueForKey:key];
    @try {
        ((void (*)(id, SEL, T))original)(self, cmd, value);
    } @catch (id e) {
        mineAbortChange(self, key);
        @throw;
    }
    [self didChangeValueForKey:key];
}
void mineInvokeObservedSetter(NSInvocation *invocation, Class original, NSString *key) {
    id object=invocation.target;
    IMP implementation=class_getMethodImplementation(original,invocation.selector);
    [object willChangeValueForKey:key];
    @try {
        [invocation mineInvokeImplementation:implementation];
    } @catch (id error) {
        mineAbortChange(object,key);
        @throw;
    }
    [object didChangeValueForKey:key];
}
extern "C" void mineCocoaForward(void);
#if !defined(__arm64__)
extern "C" void mineCocoaForwardStret(void);
#endif
IMP mineSetterWrapper(Method setter) {
    char *type = method_copyArgumentType(setter, 2);
    if (!type)
        return NULL;
    @try {
        NSMethodSignature *signature=[NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(setter)];
        if (!typedAccessor(type) || *unqualified(signature.methodReturnType)!='v') {
            // Use the same ABI classifier and captured forwarding frame as
            // NSInvocation. No prototype or record name is guessed here.
            (void)mineABIClassify(type);
            MineABIShape returned=mineABIClassify(signature.methodReturnType);
#if !defined(__arm64__)
            if (returned.x87) mineRaise(NSInvalidArgumentException,@"Observed x87 returns are not implemented");
            if (returned.memory) return (IMP)mineCocoaForwardStret;
#endif
            return (IMP)mineCocoaForward;
        }
        return withType(type, []<class T>() { return reinterpret_cast<IMP>(observedSet<T>); });
    } @finally {
        free(type);
    }
}
static Method method(Class cls, SEL sel, unsigned arguments) {
    if (!sel)
        return NULL;
    Method candidate = class_getInstanceMethod(cls, sel);
    return candidate && method_getNumberOfArguments(candidate) == arguments ? candidate : NULL;
}
static Ivar keyIvar(Class cls, NSString *key) {
    if (![cls accessInstanceVariablesDirectly])
        return NULL;
    NSString *isKey = NSStringFromSelector(mineKeySelector(@"is", key, @""));
    for (NSString *candidate in @[
             [@"_" stringByAppendingString:key], [@"_" stringByAppendingString:isKey], key, isKey
         ]) {
        Ivar ivar = class_getInstanceVariable(cls, candidate.UTF8String);
        if (ivar)
            return ivar;
    }
    return NULL;
}
static id getMethodValue(id object, Method m) {
    char *type = method_copyReturnType(m);
    SEL sel = method_getName(m);
    @try {
        if (!typedAccessor(type)) {
            NSMethodSignature *signature=[NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)];
            NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:signature];
            invocation.target=object;invocation.selector=sel;
            [invocation mineInvokeImplementation:method_getImplementation(m)];
            NSMutableData *result=[NSMutableData dataWithLength:signature.methodReturnLength];
            [invocation getReturnValue:result.mutableBytes];
            return box(type,result.bytes);
        }
        return withType(type, [&]<class T>() -> id {
            T value = ((T (*)(id, SEL))method_getImplementation(m))(object, sel);
            return box(type, &value);
        });
    } @finally {
        free(type);
    }
}
static void setMethodValue(id object, Method m, id value, NSString *key) {
    char *type = method_copyArgumentType(m, 2);
    @try {
        if (!value && *unqualified(type) != '@' && *unqualified(type) != '#') {
            [object setNilValueForKey:key];
            return;
        }
        if (!typedAccessor(type)) {
            NSUInteger length=0;NSGetSizeAndAlignment(type,&length,NULL);
            NSMutableData *bytes=[NSMutableData dataWithLength:length];
            unbox(value,type,bytes.mutableBytes);
            NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:
                [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)]];
            invocation.target=object;invocation.selector=method_getName(m);
            [invocation setArgument:bytes.mutableBytes atIndex:2];[invocation invoke];
            return;
        }
        withType(type, [&]<class T>() {
            T raw;
            unbox(value, type, &raw);
            ((void (*)(id, SEL, T))objc_msgSend)(object, method_getName(m), raw);
        });
    } @finally {
        free(type);
    }
}
static void unknown(id object, NSString *key) {
    NSDictionary *info = @{NSTargetObjectUserInfoKey : object, NSUnknownUserInfoKey : key ?: @""};
    @throw [NSException exceptionWithName:NSUndefinedKeyException
                                   reason:[@"Unknown key " stringByAppendingString:key ?: @"(nil)"]
                                 userInfo:info];
}
static id keyPathValue(id obj, NSArray *parts, NSUInteger start) {
    for (NSUInteger i = start; i < parts.count && obj; i++) {
        NSString *key = parts[i];
        if ([key characterAtIndex:0] != '@') {
            obj = [obj valueForKey:key];
            continue;
        }
        if ([key isEqual:@"@count"])
            return [NSNumber numberWithUnsignedInteger:[obj count]];
        BOOL sum = [key isEqual:@"@sum"], avg = [key isEqual:@"@avg"], min = [key isEqual:@"@min"],
             max = [key isEqual:@"@max"];
        BOOL distinct = [key isEqual:@"@distinctUnionOfObjects"],
             join = [key isEqual:@"@unionOfObjects"] || distinct;
        if (!sum && !avg && !min && !max && !join)
            unknown(obj, key);
        NSMutableArray *items = join ? [NSMutableArray array] : nil;
        double total = 0;
        NSUInteger count = 0;
        id best = nil;
        for (id item in obj) {
            id value = keyPathValue(item, parts, i + 1);
            if (join) {
                if (!value)
                    mineRaise(NSInvalidArgumentException, @"A collection operator received nil");
                if (!distinct || ![items containsObject:value])
                    [items addObject:value];
            } else if (min || max) {
                if (value && (!best || ((NSInteger (*)(id, SEL, id))objc_msgSend)(
                                           value, @selector(compare:), best) ==
                                           (min ? NSOrderedAscending : NSOrderedDescending)))
                    best = value;
            } else {
                total += [value doubleValue];
                count++;
            }
        }
        if (join)
            return [[items copy] autorelease];
        if (min || max)
            return best;
        return [NSNumber numberWithDouble:avg && count ? total / count : total];
    }
    return obj;
}

/* A collection accessor describes the relationship, not a particular array.
 * Neither an indexed relationship nor a setter-backed property has to store an
 * NSMutableArray, and a later setter call must be visible through old proxies. */
enum MineKVCArrayMutation { MineKVCArrayUndefined, MineKVCArrayIndexed,
                            MineKVCArraySetter, MineKVCArrayIvar };
static SEL arrayMethod(Class cls, SEL selector, unsigned arguments) {
    return method(cls, selector, arguments) ? selector : NULL;
}
static SEL arrayGetter(Class cls, NSString *key) {
    for (SEL selector : {mineKeySelector(@"get", key, @""), NSSelectorFromString(key),
                         mineKeySelector(@"is", key, @""),
                         NSSelectorFromString([@"_" stringByAppendingString:key])})
        if (method(cls, selector, 2)) return selector;
    return NULL;
}
@interface MineKVCArrayAccess : NSObject {
  @public
    id object;
    NSString *key;
    SEL countSelector, objectSelector, objectsSelector, rangeSelector;
    SEL insertSelector, insertManySelector, removeSelector, removeManySelector;
    SEL replaceSelector, replaceManySelector, setter;
    Ivar ivar;
    BOOL indexedRead;
    MineKVCArrayMutation mutation;
}
- (instancetype)initWithObject:(id)target key:(NSString *)property mutable:(BOOL)writable;
- (NSArray *)collection;
- (NSUInteger)count;
- (id)objectAtIndex:(NSUInteger)index;
- (void)getObjects:(id [])objects range:(NSRange)range;
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes;
- (void)change:(NSKeyValueChange)kind indexes:(NSIndexSet *)indexes
       objects:(NSArray *)objects multiple:(BOOL)multiple;
@end
@implementation MineKVCArrayAccess
- (instancetype)initWithObject:(id)target key:(NSString *)property mutable:(BOOL)writable {
    if (![property isKindOfClass:NSString.class] || !property.length) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"A collection property requires a nonempty key");
    }
    if ((self = [super init])) {
        object = [target retain];
        key = [property copy];
        Class cls = object_getClass(target);
        countSelector = arrayMethod(cls, mineKeySelector(@"countOf", key, @""), 2);
        objectSelector = arrayMethod(cls, mineKeySelector(@"objectIn", key, @"AtIndex:"), 3);
        objectsSelector = arrayMethod(cls, NSSelectorFromString([key stringByAppendingString:@"AtIndexes:"]), 3);
        rangeSelector = arrayMethod(cls, mineKeySelector(@"get", key, @":range:"), 4);
        indexedRead = !arrayGetter(cls, key) && countSelector && (objectSelector || objectsSelector);
        if (writable) {
            insertSelector = arrayMethod(cls, mineKeySelector(@"insertObject:in", key, @"AtIndex:"), 4);
            insertManySelector = arrayMethod(cls, mineKeySelector(@"insert", key, @":atIndexes:"), 4);
            removeSelector = arrayMethod(cls, mineKeySelector(@"removeObjectFrom", key, @"AtIndex:"), 3);
            removeManySelector = arrayMethod(cls, mineKeySelector(@"remove", key, @"AtIndexes:"), 3);
            replaceSelector = arrayMethod(cls, mineKeySelector(@"replaceObjectIn", key, @"AtIndex:withObject:"), 4);
            NSString *withKey = NSStringFromSelector(mineKeySelector(@"with", key, @":"));
            replaceManySelector = arrayMethod(cls, mineKeySelector(@"replace", key,
                [@"AtIndexes:" stringByAppendingString:withKey]), 4);
            if ((insertSelector || insertManySelector) && (removeSelector || removeManySelector)) {
                mutation = MineKVCArrayIndexed;
            } else if ((setter = arrayMethod(cls, mineKeySelector(@"set", key, @":"), 3))) {
                mutation = MineKVCArraySetter;
            } else if ([cls accessInstanceVariablesDirectly]) {
                // Mutable-collection fallback uses _key/key, not the scalar isKey variants.
                for (NSString *name in @[[ @"_" stringByAppendingString:key], key]) {
                    Ivar candidate = class_getInstanceVariable(cls, name.UTF8String);
                    if (candidate && *unqualified(ivar_getTypeEncoding(candidate)) == '@') {
                        ivar = candidate;
                        mutation = MineKVCArrayIvar;
                        break;
                    }
                }
            }
        }
    }
    return self;
}
- (void)dealloc {
    [object release];
    [key release];
    [super dealloc];
}
- (NSArray *)collection {
    id value = mutation == MineKVCArrayIvar ? object_getIvar(object, ivar) : [object valueForKey:key];
    if (value && ![value isKindOfClass:NSArray.class])
        mineRaise(NSInvalidArgumentException, @"The property is not an array relationship");
    return value;
}
- (NSUInteger)count {
    if (indexedRead && mutation != MineKVCArrayIvar)
        return ((NSUInteger (*)(id, SEL))objc_msgSend)(object, countSelector);
    return self.collection.count;
}
- (id)objectAtIndex:(NSUInteger)index {
    mineCheckRange(NSMakeRange(index, 1), self.count);
    id value;
    if (indexedRead && mutation != MineKVCArrayIvar) {
        if (objectSelector)
            value = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(object, objectSelector, index);
        else {
            NSArray *values = ((id (*)(id, SEL, id))objc_msgSend)(object, objectsSelector,
                [NSIndexSet indexSetWithIndex:index]);
            value = [values objectAtIndex:0];
        }
    } else value = [self.collection objectAtIndex:index];
    if (!value) mineRaise(NSInvalidArgumentException, @"An array accessor returned a nil element");
    return value;
}
- (void)getObjects:(id [])buffer range:(NSRange)range {
    mineCheckRange(range, self.count);
    if (!range.length) return;
    if (!buffer) mineRaise(NSInvalidArgumentException, @"Missing array destination");
    if (indexedRead && mutation != MineKVCArrayIvar && rangeSelector)
        ((void (*)(id, SEL, id *, NSRange))objc_msgSend)(object, rangeSelector, buffer, range);
    else if (!indexedRead || mutation == MineKVCArrayIvar)
        [self.collection getObjects:buffer range:range];
    else {
        NSArray *values = [self objectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:range]];
        [values getObjects:buffer range:NSMakeRange(0, range.length)];
    }
}
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes {
    if (!indexes) mineRaise(NSInvalidArgumentException, @"Missing array indexes");
    if (!indexes.count) return @[];
    if (indexes.lastIndex >= self.count) mineRaise(NSRangeException, @"Array index is out of bounds");
    if (indexedRead && mutation != MineKVCArrayIvar && objectsSelector)
        return ((id (*)(id, SEL, id))objc_msgSend)(object, objectsSelector, indexes);
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:indexes.count];
    for (NSUInteger index = indexes.firstIndex; index != NSNotFound; index = [indexes indexGreaterThanIndex:index])
        [values addObject:[self objectAtIndex:index]];
    return [[values copy] autorelease];
}
- (void)insert:(NSArray *)values indexes:(NSIndexSet *)indexes multiple:(BOOL)multiple {
    if (insertManySelector && (multiple || !insertSelector)) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(object, insertManySelector, values, indexes);
        return;
    }
    NSUInteger item = 0;
    for (NSUInteger index = indexes.firstIndex; index != NSNotFound; index = [indexes indexGreaterThanIndex:index])
        ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(object, insertSelector, values[item++], index);
}
- (void)remove:(NSIndexSet *)indexes multiple:(BOOL)multiple {
    if (removeManySelector && (multiple || !removeSelector)) {
        ((void (*)(id, SEL, id))objc_msgSend)(object, removeManySelector, indexes);
        return;
    }
    for (NSUInteger index = indexes.lastIndex; index != NSNotFound; index = [indexes indexLessThanIndex:index])
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(object, removeSelector, index);
}
- (void)change:(NSKeyValueChange)kind indexes:(NSIndexSet *)indexes
       objects:(NSArray *)values multiple:(BOOL)multiple {
    if (!indexes || (kind != NSKeyValueChangeRemoval &&
        (![values isKindOfClass:NSArray.class] || values.count != indexes.count)))
        mineRaise(NSInvalidArgumentException, @"Array mutation objects and indexes do not match");
    NSUInteger n = indexes.count, oldCount = self.count;
    if (!n) return;
    if (kind == NSKeyValueChangeInsertion) {
        if (n > NSUIntegerMax - oldCount || indexes.lastIndex >= oldCount + n)
            mineRaise(NSRangeException, @"Array insertion index is out of bounds");
    } else if (indexes.lastIndex >= oldCount)
        mineRaise(NSRangeException, @"Array mutation index is out of bounds");
    // Snapshot aliases before dispatching an accessor or sending a prior notification.
    NSArray *source = values ? [[NSArray alloc] initWithArray:values] : nil;
    NSIndexSet *positions = [indexes copy];
    NSMutableArray *array = nil;
    BOOL notify = NO;
    @try {
        if (mutation != MineKVCArrayIndexed) {
            NSArray *current = self.collection;
            if (mutation == MineKVCArrayIvar) {
                if (![current isKindOfClass:NSMutableArray.class])
                    mineRaise(NSInvalidArgumentException, @"The array instance variable is nil or immutable");
                array = (NSMutableArray *)[current retain];
            } else array = [[NSMutableArray alloc] initWithArray:current];
        }
        notify = [[object class] automaticallyNotifiesObserversForKey:key];
        if (notify) [object willChange:kind valuesAtIndexes:positions forKey:key];
        @try {
            if (mutation == MineKVCArrayIndexed) {
                if (kind == NSKeyValueChangeInsertion) [self insert:source indexes:positions multiple:multiple];
                else if (kind == NSKeyValueChangeRemoval) [self remove:positions multiple:multiple];
                else if (replaceManySelector && (multiple || !replaceSelector))
                    ((void (*)(id, SEL, id, id))objc_msgSend)(object, replaceManySelector, positions, source);
                else if (replaceSelector) {
                    NSUInteger item = 0;
                    for (NSUInteger index = positions.firstIndex; index != NSNotFound; index = [positions indexGreaterThanIndex:index])
                        ((void (*)(id, SEL, NSUInteger, id))objc_msgSend)(object, replaceSelector, index, source[item++]);
                } else {
                    [self remove:positions multiple:multiple];
                    [self insert:source indexes:positions multiple:multiple];
                }
            } else {
                if (kind == NSKeyValueChangeInsertion) [array insertObjects:source atIndexes:positions];
                else if (kind == NSKeyValueChangeRemoval) [array removeObjectsAtIndexes:positions];
                else [array replaceObjectsAtIndexes:positions withObjects:source];
                if (mutation == MineKVCArraySetter)
                    ((void (*)(id, SEL, id))objc_msgSend)(object, setter, array);
                else if (mutation == MineKVCArrayUndefined)
                    [object setValue:array forUndefinedKey:key];
            }
        } @catch (id error) {
            if (notify) mineAbortChange(object, key);
            @throw;
        }
        if (notify) [object didChange:kind valuesAtIndexes:positions forKey:key];
    } @finally {
        [array release];
        [positions release];
        [source release];
    }
}
@end
@interface MineKVCArray : NSArray {
    MineKVCArrayAccess *_access;
}
- (instancetype)initWithAccess:(MineKVCArrayAccess *)access;
@end
@implementation MineKVCArray
- (instancetype)initWithAccess:(MineKVCArrayAccess *)access {
    if ((self = [super init])) _access = [access retain];
    return self;
}
- (void)dealloc { [_access release]; [super dealloc]; }
- (NSUInteger)count { return _access.count; }
- (id)objectAtIndex:(NSUInteger)index { return [_access objectAtIndex:index]; }
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes { return [_access objectsAtIndexes:indexes]; }
- (void)getObjects:(id [])objects range:(NSRange)range { [_access getObjects:objects range:range]; }
- (id)copyWithZone:(NSZone *)zone { return [[NSArray allocWithZone:zone] initWithArray:self]; }
@end
@interface MineKVCMutableArray : NSMutableArray {
    MineKVCArrayAccess *_access;
    unsigned long _generation;
}
- (instancetype)initWithAccess:(MineKVCArrayAccess *)access;
@end
@implementation MineKVCMutableArray
- (instancetype)initWithAccess:(MineKVCArrayAccess *)access {
    if ((self = [super init])) _access = [access retain];
    return self;
}
- (void)dealloc { [_access release]; [super dealloc]; }
- (NSUInteger)count { return _access.count; }
- (id)objectAtIndex:(NSUInteger)index { return [_access objectAtIndex:index]; }
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes { return [_access objectsAtIndexes:indexes]; }
- (void)getObjects:(id [])objects range:(NSRange)range { [_access getObjects:objects range:range]; }
- (unsigned long *)mineArrayMutationCounter { return &_generation; }
- (void)insertObject:(id)value atIndex:(NSUInteger)index {
    if (!value) mineRaise(NSInvalidArgumentException, @"Cannot insert a nil array element");
    [_access change:NSKeyValueChangeInsertion indexes:[NSIndexSet indexSetWithIndex:index]
            objects:@[value] multiple:NO];
    ++_generation;
}
- (void)removeObjectAtIndex:(NSUInteger)index {
    [_access change:NSKeyValueChangeRemoval indexes:[NSIndexSet indexSetWithIndex:index]
            objects:nil multiple:NO];
    ++_generation;
}
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)value {
    if (!value) mineRaise(NSInvalidArgumentException, @"Cannot replace with a nil array element");
    [_access change:NSKeyValueChangeReplacement indexes:[NSIndexSet indexSetWithIndex:index]
            objects:@[value] multiple:NO];
    ++_generation;
}
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)indexes {
    [_access change:NSKeyValueChangeInsertion indexes:indexes objects:objects multiple:YES];
    if (indexes.count) ++_generation;
}
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes {
    [_access change:NSKeyValueChangeRemoval indexes:indexes objects:nil multiple:YES];
    if (indexes.count) ++_generation;
}
- (void)replaceObjectsAtIndexes:(NSIndexSet *)indexes withObjects:(NSArray *)objects {
    [_access change:NSKeyValueChangeReplacement indexes:indexes objects:objects multiple:YES];
    if (indexes.count) ++_generation;
}
- (void)removeAllObjects {
    [self removeObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.count)]];
}
- (void)addObjectsFromArray:(NSArray *)objects {
    if (!objects) mineRaise(NSInvalidArgumentException, @"Missing insertion array");
    [self insertObjects:objects atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(self.count, objects.count)]];
}
- (void)removeObjectsInRange:(NSRange)range {
    mineCheckRange(range, self.count);
    [self removeObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:range]];
}
- (void)replaceObjectsInRange:(NSRange)range withObjectsFromArray:(NSArray *)objects range:(NSRange)source {
    if (!objects) mineRaise(NSInvalidArgumentException, @"Missing replacement array");
    NSUInteger count = self.count;
    mineCheckRange(range, count);
    mineCheckRange(source, objects.count);
    if (source.length > NSUIntegerMax - (count - range.length))
        mineRaise(NSRangeException, @"Replacement array is too large");
    NSArray *values = [objects subarrayWithRange:source];
    NSUInteger common = source.length < range.length ? source.length : range.length;
    if (common) [self replaceObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(range.location, common)]
                                withObjects:[values subarrayWithRange:NSMakeRange(0, common)]];
    if (range.length > common)
        [self removeObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(range.location + common, range.length - common)]];
    if (source.length > common)
        [self insertObjects:[values subarrayWithRange:NSMakeRange(common, source.length - common)]
                  atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(range.location + common, source.length - common)]];
}
- (void)setArray:(NSArray *)objects {
    if (objects != self) [self replaceObjectsInRange:NSMakeRange(0, self.count) withObjectsFromArray:objects];
}
@end

@implementation NSObject (NSKeyValueCoding)
+ (BOOL)accessInstanceVariablesDirectly {
    return YES;
}
- (id)valueForKey:(NSString *)key {
    Class cls = object_getClass(self);
    SEL selectors[] = {mineKeySelector(@"get", key, @""), NSSelectorFromString(key),
                       mineKeySelector(@"is", key, @""),
                       NSSelectorFromString([@"_" stringByAppendingString:key])};
    for (SEL sel : selectors)
        if (Method m = method(cls, sel, 2))
            return getMethodValue(self, m);
    SEL count = arrayMethod(cls, mineKeySelector(@"countOf", key, @""), 2);
    if (count && (arrayMethod(cls, mineKeySelector(@"objectIn", key, @"AtIndex:"), 3) ||
                  arrayMethod(cls, NSSelectorFromString([key stringByAppendingString:@"AtIndexes:"]), 3))) {
        MineKVCArrayAccess *access = [[MineKVCArrayAccess alloc] initWithObject:self key:key mutable:NO];
        @try { return [[[MineKVCArray alloc] initWithAccess:access] autorelease]; }
        @finally { [access release]; }
    }
    Ivar ivar = keyIvar(cls, key);
    if (!ivar)
        return [self valueForUndefinedKey:key];
    const char *encoding = ivar_getTypeEncoding(ivar);
    if (*unqualified(encoding) == '@' || *unqualified(encoding) == '#')
        return object_getIvar(self, ivar);
    return box(encoding, (const uint8_t *)(void *)self + ivar_getOffset(ivar));
}
- (void)setValue:(id)value forKey:(NSString *)key {
    Class cls = object_getClass(self);
    for (SEL sel : {mineKeySelector(@"set", key, @":"), mineKeySelector(@"_set", key, @":")})
        if (Method m = method(cls, sel, 3)) {
            setMethodValue(self, m, value, key);
            return;
        }
    Ivar ivar = keyIvar(cls, key);
    if (!ivar) {
        [self setValue:value forUndefinedKey:key];
        return;
    }
    const char *encoding = ivar_getTypeEncoding(ivar);
    char type = *unqualified(encoding);
    if (!value && type != '@' && type != '#') {
        [self setNilValueForKey:key];
        return;
    }
    BOOL notify = [cls automaticallyNotifiesObserversForKey:key];
    if (notify)
        [self willChangeValueForKey:key];
    @try {
        if (type == '@' || type == '#')
            object_setIvarWithStrongDefault(self, ivar, value);
        else
            unbox(value, encoding, (uint8_t *)(void *)self + ivar_getOffset(ivar));
    } @catch (id e) {
        if (notify)
            mineAbortChange(self, key);
        @throw;
    }
    if (notify)
        [self didChangeValueForKey:key];
}
- (id)valueForKeyPath:(NSString *)path {
    return keyPathValue(self, mineKeyPath(path), 0);
}
- (NSMutableArray *)mutableArrayValueForKey:(NSString *)key {
    MineKVCArrayAccess *access = [[MineKVCArrayAccess alloc] initWithObject:self key:key mutable:YES];
    @try { return [[[MineKVCMutableArray alloc] initWithAccess:access] autorelease]; }
    @finally { [access release]; }
}
- (NSMutableArray *)mutableArrayValueForKeyPath:(NSString *)path {
    NSArray *parts = mineKeyPath(path);
    id parent = self;
    for (NSUInteger i = 0; i + 1 < parts.count; i++) parent = [parent valueForKey:parts[i]];
    return [parent mutableArrayValueForKey:parts.lastObject];
}
- (void)setValue:(id)value forKeyPath:(NSString *)path {
    NSArray *parts = mineKeyPath(path);
    id parent = self;
    for (NSUInteger i = 0; i + 1 < parts.count; i++)
        parent = [parent valueForKey:parts[i]];
    [parent setValue:value forKey:parts.lastObject];
}
- (id)valueForUndefinedKey:(NSString *)key {
    unknown(self, key);
    return nil;
}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {
    unknown(self, key);
}
- (void)setNilValueForKey:(NSString *)key {
    mineRaise(NSInvalidArgumentException, [@"Cannot assign nil to " stringByAppendingString:key]);
}
- (NSDictionary *)dictionaryWithValuesForKeys:(NSArray *)keys {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *key in keys)
        d[key] = [self valueForKey:key] ?: NSNull.null;
    return [[d copy] autorelease];
}
- (void)setValuesForKeysWithDictionary:(NSDictionary *)d {
    for (NSString *key in d)
        [self setValue:d[key] == NSNull.null ? nil : d[key] forKey:key];
}
@end
@implementation NSDictionary (MineDictionaryKVC)
- (id)valueForKey:(NSString *)key {
    if (key.length && [key characterAtIndex:0] == '@')
        return [super valueForKey:[key substringFromIndex:1]];
    return self[key];
}
@end
@implementation NSMutableDictionary (MineMutableDictionaryKVC)
- (void)setValue:(id)value forKey:(NSString *)key {
    self[key] = value;
}
@end
@implementation NSArray (MineArrayKVC)
- (id)valueForKey:(NSString *)key {
    if ([key isEqual:@"@count"])
        return @(self.count);
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:self.count];
    for (id o in self)
        [out addObject:[o valueForKey:key] ?: NSNull.null];
    return [[out copy] autorelease];
}
- (void)setValue:(id)value forKey:(NSString *)key {
    for (id o in self)
        [o setValue:value forKey:key];
}
@end
@implementation NSSet (MineSetKVC)
- (id)valueForKey:(NSString *)key {
    if ([key isEqual:@"@count"])
        return @(self.count);
    return [NSSet setWithArray:[self.allObjects valueForKey:key]];
}
- (void)setValue:(id)value forKey:(NSString *)key {
    for (id o in self)
        [o setValue:value forKey:key];
}
@end
