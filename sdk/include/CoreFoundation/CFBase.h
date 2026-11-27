/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

typedef unsigned char Boolean;
typedef int32_t SInt32;
typedef uint16_t UniChar;
typedef long CFIndex;
typedef uint8_t UInt8;
enum { kCFNotFound = -1 };
typedef CFIndex CFComparisonResult;
enum { kCFCompareLessThan=-1,kCFCompareEqualTo=0,kCFCompareGreaterThan=1 };
typedef CFComparisonResult (*CFComparatorFunction)(const void *, const void *, void *);
typedef struct { CFIndex location, length; } CFRange;
static inline CFRange CFRangeMake(CFIndex location, CFIndex length) {
    CFRange result = {location, length};
    return result;
}
typedef unsigned long CFOptionFlags, CFHashCode, CFTypeID;
typedef double CFTimeInterval;
typedef const void *CFTypeRef;
#ifdef __cplusplus
#define CF_EXTERN_C_BEGIN extern "C" {
#define CF_EXTERN_C_END }
#define CF_EXPORT extern "C"
#else
#define CF_EXTERN_C_BEGIN
#define CF_EXTERN_C_END
#define CF_EXPORT extern
#endif
#define CF_INLINE static inline
#define CF_REFINED_FOR_SWIFT __attribute__((swift_private))
#ifdef __OBJC__
#if __has_feature(objc_arc)
#define CFBridgingRetain(value) ((__bridge_retained CFTypeRef)(value))
#else
#define CFBridgingRetain(value) CFRetain((CFTypeRef)(value))
#endif
#endif

typedef const struct __CFAllocator *CFAllocatorRef;
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *info);
    void (*release)(const void *info);
    const struct __CFString *(*copyDescription)(const void *info);
    void *(*allocate)(CFIndex size, CFOptionFlags hint, void *info);
    void *(*reallocate)(void *pointer, CFIndex size, CFOptionFlags hint, void *info);
    void (*deallocate)(void *pointer, void *info);
    CFIndex (*preferredSize)(CFIndex size, CFOptionFlags hint, void *info);
} CFAllocatorContext;

#ifdef __cplusplus
extern "C" {
#endif
extern double kCFCoreFoundationVersionNumber;
extern CFAllocatorRef const kCFAllocatorDefault, kCFAllocatorSystemDefault, kCFAllocatorNull,
                            kCFAllocatorMalloc, kCFAllocatorMallocZone;
void CFShow(CFTypeRef object);
CFTypeID CFAllocatorGetTypeID(void);
CFAllocatorRef CFAllocatorGetDefault(void);
CFAllocatorRef CFAllocatorCreate(CFAllocatorRef allocator,CFAllocatorContext *context);
void CFAllocatorGetContext(CFAllocatorRef allocator,CFAllocatorContext *context);
void *CFAllocatorAllocate(CFAllocatorRef allocator, CFIndex size, CFOptionFlags hint);
void *CFAllocatorReallocate(CFAllocatorRef allocator, void *pointer, CFIndex size, CFOptionFlags hint);
void CFAllocatorDeallocate(CFAllocatorRef allocator, void *pointer);
CFIndex CFAllocatorGetPreferredSizeForSize(CFAllocatorRef allocator, CFIndex size, CFOptionFlags hint);
CFTypeID CFGetTypeID(CFTypeRef value);
CFAllocatorRef CFGetAllocator(CFTypeRef value);
const struct __CFString *CFCopyTypeIDDescription(CFTypeID type);
Boolean CFEqual(CFTypeRef a, CFTypeRef b);
CFTypeRef CFRetain(CFTypeRef value);
CFIndex CFGetRetainCount(CFTypeRef value);
void CFRelease(CFTypeRef value);
CFTypeRef CFMakeCollectable(CFTypeRef value);
CFTypeRef CFAutorelease(CFTypeRef value);
CFHashCode CFHash(CFTypeRef value);
CFHashCode CFHashBytes(UInt8 *bytes, CFIndex length);
#ifdef __cplusplus
}
#endif
