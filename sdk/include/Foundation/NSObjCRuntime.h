/* SPDX-License-Identifier: MIT */
#pragma once
#include <limits.h>
#include <objc/NSObjCRuntime.h>
#if !defined(NS_ASSUME_NONNULL_BEGIN)
#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define NS_ASSUME_NONNULL_END _Pragma("clang assume_nonnull end")
#endif
#if !defined(NS_SWIFT_NAME)
#define NS_SWIFT_NAME(_name) __attribute__((swift_name(#_name)))
#endif
#if !defined(NS_SWIFT_UNAVAILABLE)
#define NS_SWIFT_UNAVAILABLE(_msg) __attribute__((unavailable(_msg)))
#endif
typedef struct _NSZone NSZone;
typedef unsigned short unichar;
typedef double NSTimeInterval;
typedef enum __attribute__((enum_extensibility(closed), swift_name("ComparisonResult"))) NSComparisonResult : NSInteger {
    NSOrderedAscending = -1,
    NSOrderedSame = 0,
    NSOrderedDescending = 1
} NSComparisonResult;
#define NSNotFound NSIntegerMax
#ifndef NS_ENUM
#define NS_ENUM(_type, _name) enum _name : _type _name; enum __attribute__((enum_extensibility(open))) _name : _type
#endif
#ifndef NS_OPTIONS
#ifdef __cplusplus
#define NS_OPTIONS(_type, _name) _type _name; enum __attribute__((flag_enum)) : _type
#else
#define NS_OPTIONS(_type, _name) enum _name : _type _name; enum __attribute__((flag_enum, enum_extensibility(open))) _name : _type
#endif
#endif
#ifdef __OBJC__
typedef NS_OPTIONS(NSUInteger, NSSortOptions) {
    NSSortConcurrent = 1UL << 0,
    NSSortStable = 1UL << 4
};
#else
// Pure C and C++ consumers also include this header through CoreVideo. Keep
// the options' NSUInteger ABI without an Objective-C enum forward typedef.
typedef NSUInteger NSSortOptions;
enum { NSSortConcurrent = 1UL << 0, NSSortStable = 1UL << 4 };
#endif
#ifdef __cplusplus
#define FOUNDATION_EXPORT extern "C"
#else
#define FOUNDATION_EXPORT extern
#endif
FOUNDATION_EXPORT NSZone *NSZoneFromPointer(id pointer);
typedef enum __attribute__((enum_extensibility(open))) NSQualityOfService : NSInteger {
    NSQualityOfServiceUserInteractive=0x21,
    NSQualityOfServiceUserInitiated=0x19,
    NSQualityOfServiceUtility=0x11,
    NSQualityOfServiceBackground=0x09,
    NSQualityOfServiceDefault=-1
} NSQualityOfService;
FOUNDATION_EXPORT double NSFoundationVersionNumber;
FOUNDATION_EXPORT NSUInteger NSPageSize(void);
FOUNDATION_EXPORT NSUInteger NSRoundDownToMultipleOfPageSize(NSUInteger);
FOUNDATION_EXPORT NSUInteger NSRoundUpToMultipleOfPageSize(NSUInteger);
FOUNDATION_EXPORT void NSCopyMemoryPages(const void *, void *, NSUInteger);
#ifdef __OBJC__
#import <objc/NSObject.h>
FOUNDATION_EXPORT id NSAllocateObject(Class objectClass,NSUInteger extraBytes,NSZone *zone) __attribute__((ns_returns_retained));
FOUNDATION_EXPORT void NSDeallocateObject(id object);
@protocol NSCopying
- (id)copyWithZone:(NSZone *)zone;
@end
@protocol NSMutableCopying
- (id)mutableCopyWithZone:(NSZone *)zone;
@end
#endif
