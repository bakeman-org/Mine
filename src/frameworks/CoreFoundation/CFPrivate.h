/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFBase.h>
static inline Boolean mineCFSystemAllocator(CFAllocatorRef allocator) {
    return !allocator || allocator==kCFAllocatorSystemDefault ||
           allocator==kCFAllocatorMalloc || allocator==kCFAllocatorMallocZone;
}
