/* SPDX-License-Identifier: MIT */
#pragma once
#import <Metal/Metal.h>
#import <objc/runtime.h>

@interface MTLRenderPassColorAttachmentDescriptorArray (MinePassStorage)
- (MTLRenderPassColorAttachmentDescriptor *)mineExistingColorAtIndex:(NSUInteger)index;
@end

static inline MTLRenderPassColorAttachmentDescriptor *
minePassColor(MTLRenderPassColorAttachmentDescriptorArray *colors, NSUInteger index) {
    if (object_getClass(colors) == MTLRenderPassColorAttachmentDescriptorArray.class)
        return [colors mineExistingColorAtIndex:index];
    return [colors objectAtIndexedSubscript:index];
}
