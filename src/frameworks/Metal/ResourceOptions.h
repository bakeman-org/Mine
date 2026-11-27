/* SPDX-License-Identifier: MIT -- independent Metal resource-option decoding. */
#pragma once
#import <Metal/Metal.h>

static inline MTLResourceOptions mineMetalOptions(NSUInteger storage,NSUInteger cache,NSUInteger hazard) {
    return (storage<<MTLResourceStorageModeShift)|(cache<<MTLResourceCPUCacheModeShift)|
           (hazard<<MTLResourceHazardTrackingModeShift);
}
static inline BOOL mineMetalDecodeOptions(MTLResourceOptions options,NSUInteger *storage,
                                          NSUInteger *cache,NSUInteger *hazard) {
    const NSUInteger known=MTLResourceCPUCacheModeMask|MTLResourceStorageModeMask|MTLResourceHazardTrackingModeMask;
    NSUInteger s=(options&MTLResourceStorageModeMask)>>MTLResourceStorageModeShift;
    NSUInteger c=(options&MTLResourceCPUCacheModeMask)>>MTLResourceCPUCacheModeShift;
    NSUInteger h=(options&MTLResourceHazardTrackingModeMask)>>MTLResourceHazardTrackingModeShift;
    // Ordinary buffers/heaps support Shared, Managed and Private storage.
    // Other bit patterns are reserved; Memoryless is a texture-only mode.
    if ((options&~known)||s>MTLStorageModePrivate||c>MTLCPUCacheModeWriteCombined||h>MTLHazardTrackingModeTracked)
        return NO;
    if (storage) *storage=s;
    if (cache) *cache=c;
    if (hazard) *hazard=h;
    return YES;
}
static inline NSUInteger mineMetalResolvedHazard(NSUInteger hazard,BOOL heap) {
    return hazard==MTLHazardTrackingModeDefault ?
        (heap?MTLHazardTrackingModeUntracked:MTLHazardTrackingModeTracked) : hazard;
}
