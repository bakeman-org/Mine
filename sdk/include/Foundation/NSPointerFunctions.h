/* SPDX-License-Identifier: MIT -- public pointer policy constants. */
#pragma once
#import <Foundation/NSObjCRuntime.h>

typedef NSUInteger NSPointerFunctionsOptions;
typedef void *(*NSPointerFunctionsRetainReleaseFunc)(const void *item);
typedef NSString *(*NSPointerFunctionsDescriptionFunc)(const void *item);
typedef bool (*NSPointerFunctionsEqualFunc)(const void *item1, const void *item2);
typedef NSUInteger (*NSPointerFunctionsHashFunc)(const void *item);
typedef const void *(*NSPointerFunctionsCopyFunc)(const void *item);

enum {
    NSPointerFunctionsStrongMemory = 0,
    NSPointerFunctionsZeroingWeakMemory = 1,
    NSPointerFunctionsOpaqueMemory = 2,
    NSPointerFunctionsMallocMemory = 3,
    NSPointerFunctionsMachVirtualMemory = 4,
    NSPointerFunctionsWeakMemory = 5,
    NSPointerFunctionsObjectPersonality = 0,
    NSPointerFunctionsOpaquePersonality = 1 << 8,
    NSPointerFunctionsObjectPointerPersonality = 2 << 8,
    NSPointerFunctionsCStringPersonality = 3 << 8,
    NSPointerFunctionsStructPersonality = 4 << 8,
    NSPointerFunctionsIntegerPersonality = 5 << 8,
    NSPointerFunctionsCopyIn = 1 << 16,
};
