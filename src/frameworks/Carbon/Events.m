/* SPDX-License-Identifier: MIT */
#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>
#include <limits.h>
#include <stdatomic.h>
#include <string.h>

typedef struct CarbonParameter {
    struct CarbonParameter *next;
    EventParamName name;
    EventParamType type;
    ByteCount size;
    unsigned char data[];
} CarbonParameter;

struct OpaqueEventRef {
    CFAllocatorRef allocator;
    atomic_uint references;
    OSType eventClass;
    uint32_t kind;
    EventTime time;
    EventAttributes attributes;
    CarbonParameter *parameters;
};

OSStatus CreateEvent(CFAllocatorRef allocator, OSType eventClass, uint32_t kind,
                     EventTime time, EventAttributes attributes, EventRef *out) {
    if (!out) return -50;
    *out = NULL;
    if (!allocator) allocator = CFAllocatorGetDefault();
    EventRef event = CFAllocatorAllocate(allocator, sizeof(*event), 0);
    if (!event) return -108;
    event->allocator = (CFAllocatorRef)CFRetain(allocator);
    atomic_init(&event->references, 1);
    event->eventClass = eventClass;
    event->kind = kind;
    event->time = time;
    event->attributes = attributes;
    event->parameters = NULL;
    *out = event;
    return 0;
}

EventRef RetainEvent(EventRef event) {
    if (event) atomic_fetch_add_explicit(&event->references, 1, memory_order_relaxed);
    return event;
}

void ReleaseEvent(EventRef event) {
    if (!event || atomic_fetch_sub_explicit(&event->references, 1, memory_order_acq_rel) != 1)
        return;
    CFAllocatorRef allocator = event->allocator;
    CarbonParameter *parameter = event->parameters;
    while (parameter) {
        CarbonParameter *next = parameter->next;
        CFAllocatorDeallocate(allocator, parameter);
        parameter = next;
    }
    CFAllocatorDeallocate(allocator, event);
    CFRelease(allocator);
}

OSType GetEventClass(EventRef event) { return event ? event->eventClass : 0; }
uint32_t GetEventKind(EventRef event) { return event ? event->kind : 0; }
EventTime GetEventTime(EventRef event) { return event ? event->time : 0; }

static CarbonParameter **findParameter(EventRef event, EventParamName name) {
    CarbonParameter **entry = &event->parameters;
    while (*entry && (*entry)->name != name) entry = &(*entry)->next;
    return entry;
}

OSStatus SetEventParameter(EventRef event, EventParamName name, EventParamType type,
                           ByteCount size, const void *bytes) {
    if (!event || (size && !bytes) || size > LONG_MAX - sizeof(CarbonParameter)) return -50;
    CarbonParameter **entry = findParameter(event, name);
    CarbonParameter *previous = *entry;
    if (previous && previous->size == size) {
        if (size) memmove(previous->data, bytes, size);
        previous->type = type;
        return 0;
    }
    CarbonParameter *value = CFAllocatorAllocate(event->allocator, sizeof(*value) + size, 0);
    if (!value) return -108;
    value->next = previous ? previous->next : NULL;
    value->name = name;
    value->type = type;
    value->size = size;
    if (size) memcpy(value->data, bytes, size);
    *entry = value;
    if (previous) CFAllocatorDeallocate(event->allocator, previous);
    return 0;
}

static OSStatus copyParameter(EventParamType type, const void *bytes, ByteCount size,
                              EventParamType *actualType, ByteCount capacity, ByteCount *actualSize,
                              void *output) {
    if (actualType) *actualType = type;
    if (actualSize) *actualSize = size;
    if (output && capacity < size) return -1741; // errAEBufferTooSmall
    if (output && size) memcpy(output, bytes, size);
    return 0;
}

OSStatus GetEventParameter(EventRef event, EventParamName name, EventParamType desiredType,
                           EventParamType *actualType, ByteCount capacity, ByteCount *actualSize,
                           void *output) {
    if (actualType) *actualType = 0;
    if (actualSize) *actualSize = 0;
    if (!event || (!output && capacity)) return -50;
    CarbonParameter *parameter = *findParameter(event, name);
    if (!parameter) return eventParameterNotFoundErr;
    if (desiredType == typeWildCard || desiredType == parameter->type)
        return copyParameter(parameter->type, parameter->data, parameter->size,
                             actualType, capacity, actualSize, output);
    @autoreleasepool {
        NSAppleEventDescriptor *source = [NSAppleEventDescriptor descriptorWithDescriptorType:parameter->type
                                                              bytes:parameter->data length:parameter->size];
        NSData *data = [source coerceToDescriptorType:desiredType].data;
        if (!data) return -1700; // errAECoercionFail
        return copyParameter(desiredType, data.bytes, data.length, actualType, capacity, actualSize, output);
    }
}

OSStatus RemoveEventParameter(EventRef event, EventParamName name) {
    if (!event) return -50;
    CarbonParameter **entry = findParameter(event, name);
    CarbonParameter *previous = *entry;
    if (!previous) return eventParameterNotFoundErr;
    *entry = previous->next;
    CFAllocatorDeallocate(event->allocator, previous);
    return 0;
}

OSStatus CopySymbolicHotKeys(CFArrayRef *out) {
    if (!out) return -50;
    *out = NULL;
    @autoreleasepool {
        CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("AppleSymbolicHotKeys"),
                                                            CFSTR("com.apple.symbolichotkeys"));
        NSDictionary *settings = [(id)value isKindOfClass:NSDictionary.class] ? (id)value : nil;
        NSMutableArray *result = [NSMutableArray array];
        for (id key in settings) {
            NSDictionary *item = settings[key];
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *binding = item[@"value"];
            if (![binding isKindOfClass:NSDictionary.class] || ![binding[@"type"] isEqual:@"standard"])
                continue;
            NSArray *parameters = binding[@"parameters"];
            if (![parameters isKindOfClass:NSArray.class] || parameters.count < 3) continue;
            NSNumber *code = parameters[1], *modifiers = parameters[2], *enabled = item[@"enabled"];
            if (![code isKindOfClass:NSNumber.class] || ![modifiers isKindOfClass:NSNumber.class] ||
                ![enabled isKindOfClass:NSNumber.class] || code.unsignedLongLongValue > UINT16_MAX)
                continue;
            [result addObject:@{ (id)kHISymbolicHotKeyCode: code,
                (id)kHISymbolicHotKeyModifiers: @((modifiers.unsignedIntValue & 0x200000U ? 1U << 16 : 0) |
                    (modifiers.unsignedIntValue & 0x800000U ? 1U << 17 : 0) |
                    (modifiers.unsignedIntValue & 0x100000U ? 1U << 8 : 0) |
                    (modifiers.unsignedIntValue & 0x020000U ? 1U << 9 : 0) |
                    (modifiers.unsignedIntValue & 0x010000U ? 1U << 10 : 0) |
                    (modifiers.unsignedIntValue & 0x080000U ? 1U << 11 : 0) |
                    (modifiers.unsignedIntValue & 0x040000U ? 1U << 12 : 0)),
                (id)kHISymbolicHotKeyEnabled: enabled.boolValue ? (id)kCFBooleanTrue : (id)kCFBooleanFalse }];
        }
        if (value) CFRelease(value);
        *out = (CFArrayRef)[result copy];
        return *out ? 0 : -108;
    }
}
