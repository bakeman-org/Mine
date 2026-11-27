// SPDX-License-Identifier: MIT
extern "C" int mine_gfx_heap_create(mine_gfx_device *device, uint64_t size, uint32_t flags,
                                     mine_gfx_heap **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(device && out && size && size <= SIZE_MAX &&
             !(flags & ~(MINE_GFX_HEAP_PRIVATE | MINE_GFX_HEAP_WRITE_COMBINED | MINE_GFX_HEAP_PLACEMENT)),
             "invalid Metal heap descriptor");
        auto heap = std::make_shared<Heap>();
        heap->owner = device->object;
        heap->size = size;
        heap->placement = flags & MINE_GFX_HEAP_PLACEMENT;
        heap->deviceLocal = flags & MINE_GFX_HEAP_PRIVATE;
        const auto required = heap->deviceLocal ? VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT :
            VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        auto &d = *heap->owner;
        uint32_t available = 0, preferred = 0;
        for (uint32_t i = 0; i < d.memory.memoryTypeCount; ++i) {
            const auto &type = d.memory.memoryTypes[i];
            if ((type.propertyFlags & required) != required || size > d.memory.memoryHeaps[type.heapIndex].size)
                continue;
            available |= uint32_t(1) << i;
            if (heap->deviceLocal ? !(type.propertyFlags & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) :
                (bool(type.propertyFlags & VK_MEMORY_PROPERTY_HOST_CACHED_BIT) ==
                 !(flags & MINE_GFX_HEAP_WRITE_COMBINED)))
                preferred |= uint32_t(1) << i;
        }
        heap->memoryType = d.memoryType(preferred ? preferred : available, required);
        heap->granularity = std::max<VkDeviceSize>(1, d.properties.limits.bufferImageGranularity);
        VkMemoryAllocateInfo info{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        info.allocationSize = size;
        info.memoryTypeIndex = heap->memoryType;
        vkcheck(d.allocateMemory(info, heap->memory, heap->allocated), "allocate Metal heap backing memory");
        if (!heap->deviceLocal)
            vkcheck(vkMapMemory(d.device, heap->memory, 0, VK_WHOLE_SIZE, 0, &heap->mapped),
                    "map shared Metal heap");
        if (!heap->placement) heap->freeRanges.emplace(0, size);
        *out = new mine_gfx_heap{std::move(heap)};
    });
}

extern "C" void mine_gfx_heap_destroy(mine_gfx_heap *heap) { delete heap; }

extern "C" int mine_gfx_heap_get_stats(mine_gfx_heap *handle, uint64_t alignment,
                                        mine_gfx_heap_stats *stats, char *diag, size_t cap) {
    return guarded(diag, cap, [&] {
        need(handle && stats && std::has_single_bit(alignment), "invalid Metal heap availability alignment");
        auto &heap = *handle->object;
        std::lock_guard lock(heap.mutex);
        *stats = {heap.used, heap.allocated, heap.available(std::max(alignment, heap.granularity))};
    });
}

static std::shared_ptr<Buffer> heapBuffer(const std::shared_ptr<Device> &device,
    const std::shared_ptr<Heap> &heap, uint64_t length, uint32_t usage, uint64_t offset,
    mine_gfx_heap_size &size) {
    need(length && length <= SIZE_MAX - 3, "invalid Metal heap buffer length");
    const bool isPrivate = usage & MINE_GFX_PRIVATE_BUFFER;
    need(!heap || heap->deviceLocal == isPrivate, "Metal heap buffer storage mode mismatch");
    auto buffer = std::make_shared<Buffer>();
    buffer->owner = device;
    buffer->size = length;
    buffer->capacity = (length + 3) & ~uint64_t(3);
    buffer->usage = usage;
    buffer->deviceLocal = isPrivate;
    buffer->flags = metalBufferFlags(usage);
    if (isPrivate) buffer->flags |= VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    VkBufferCreateInfo info{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
    info.size = buffer->capacity;
    info.usage = buffer->flags;
    vkcheck(vkCreateBuffer(device->device, &info, nullptr, &buffer->buffer), "create Metal heap buffer");
    VkMemoryDedicatedRequirements dedicated{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_REQUIREMENTS};
    VkMemoryRequirements2 req{VK_STRUCTURE_TYPE_MEMORY_REQUIREMENTS_2, &dedicated};
    VkBufferMemoryRequirementsInfo2 query{VK_STRUCTURE_TYPE_BUFFER_MEMORY_REQUIREMENTS_INFO_2};
    query.buffer = buffer->buffer;
    vkGetBufferMemoryRequirements2(device->device, &query, &req);
    size = heapRequirements(*device, req, dedicated);
    if (heap) {
        buffer->heap = reserveHeapRange(heap, size, req.memoryRequirements.memoryTypeBits, offset);
        vkcheck(vkBindBufferMemory(device->device, buffer->buffer, heap->memory, buffer->heap->offset),
                "bind Metal heap buffer memory");
        if (heap->mapped) buffer->mapped = static_cast<char *>(heap->mapped) + buffer->heap->offset;
    }
    return buffer;
}

extern "C" int mine_gfx_heap_buffer_size(mine_gfx_device *device, uint64_t length, uint32_t usage,
                                         mine_gfx_heap_size *out, char *diag, size_t cap) {
    if (out) *out = {};
    return guarded(diag, cap, [&] {
        need(device && out, "invalid Metal heap buffer size query");
        heapBuffer(device->object, {}, length, usage, 0, *out);
    });
}

extern "C" int mine_gfx_heap_buffer_create(mine_gfx_heap *handle, uint64_t length, uint32_t usage,
    uint64_t *offset, mine_gfx_heap_size *size, mine_gfx_buffer **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(handle && offset && size && out, "invalid Metal heap buffer creation");
        auto heap = handle->object;
        std::lock_guard lock(heap->owner->mutex);
        auto buffer = heapBuffer(heap->owner, heap, length, usage, *offset, *size);
        *offset = buffer->heap->offset;
        *out = new mine_gfx_buffer{std::move(buffer)};
        ++heap->owner->stats.buffer_creates;
    });
}

extern "C" int mine_gfx_heap_buffer_alias(mine_gfx_buffer *buffer, int enable) {
    return buffer && buffer->object->heap && buffer->object->heap->alias(enable);
}
extern "C" int mine_gfx_heap_texture_alias(mine_gfx_target *texture, int enable) {
    return texture && texture->object->heap && texture->object->heap->alias(enable);
}
