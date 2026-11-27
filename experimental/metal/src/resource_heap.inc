// SPDX-License-Identifier: MIT
using HeapRanges = std::map<uint64_t, uint64_t>;

uint64_t heapAlign(uint64_t value, uint64_t alignment) {
    if (value > UINT64_MAX - (alignment - 1)) return UINT64_MAX;
    return (value + alignment - 1) & ~(alignment - 1);
}

struct Heap {
    std::shared_ptr<Device> owner;
    VkDeviceMemory memory{};
    void *mapped{};
    uint64_t size = 0, allocated = 0, used = 0, granularity = 1;
    uint32_t memoryType = 0;
    bool placement = false, deviceLocal = false;
    std::mutex mutex;
    HeapRanges freeRanges;
    std::multimap<uint64_t, uint64_t> placements;

    ~Heap() {
        if (mapped) vkUnmapMemory(owner->device, memory);
        owner->freeMemory(memory, allocated);
    }

    uint64_t available(uint64_t alignment) const {
        uint64_t maximum = 0;
        auto gap = [&](uint64_t begin, uint64_t end) {
            const auto aligned = heapAlign(begin, alignment);
            if (aligned < end) maximum = std::max(maximum, (end - aligned) & ~(granularity - 1));
        };
        if (placement) {
            uint64_t claimedEnd = 0;
            for (const auto &[offset, length] : placements) {
                if (offset > claimedEnd) gap(claimedEnd, offset);
                claimedEnd = std::max(claimedEnd, offset + length);
            }
            gap(claimedEnd, size);
        } else {
            for (const auto &[offset, length] : freeRanges) gap(offset, offset + length);
        }
        return maximum;
    }
};

struct HeapAllocation {
    std::shared_ptr<Heap> heap;
    uint64_t offset = 0, size = 0;
    HeapRanges::node_type returned;
    std::multimap<uint64_t, uint64_t>::iterator placement;
    bool active = false, aliasable = false;

    void releaseLocked() {
        if (!active) return;
        if (heap->placement) {
            heap->placements.erase(placement);
        } else {
            auto &freeRanges = heap->freeRanges;
            auto next = freeRanges.lower_bound(offset);
            auto prev = next == freeRanges.begin() ? freeRanges.end() : std::prev(next);
            const bool joinsNext = next != freeRanges.end() && next->first == offset + size;
            if (prev != freeRanges.end() && prev->first + prev->second == offset) {
                prev->second += size;
                if (joinsNext) {
                    prev->second += next->second;
                    freeRanges.erase(next);
                }
            } else {
                if (joinsNext) {
                    returned.mapped() += next->second;
                    freeRanges.erase(next);
                }
                freeRanges.insert(std::move(returned));
            }
        }
        heap->used -= size;
        active = false;
    }

    ~HeapAllocation() {
        if (active) {
            std::lock_guard lock(heap->mutex);
            releaseLocked();
        }
    }

    bool alias(bool enable) {
        std::lock_guard lock(heap->mutex);
        if (enable && !heap->placement && !aliasable) {
            releaseLocked();
            aliasable = true;
        }
        return aliasable;
    }
};

mine_gfx_heap_size heapRequirements(const Device &device, const VkMemoryRequirements2 &requirements,
                                   const VkMemoryDedicatedRequirements &dedicated) {
    if (dedicated.requiresDedicatedAllocation)
        throw Error(MINE_GFX_UNSUPPORTED, "Vulkan resource requires a dedicated allocation");
    const auto granularity = std::max<VkDeviceSize>(1, device.properties.limits.bufferImageGranularity);
    const auto &raw = requirements.memoryRequirements;
    const auto padded = heapAlign(raw.size, granularity);
    need(padded && padded != UINT64_MAX, "Metal heap resource size overflow");
    // Align both linear buffers and optimal images to the driver's separation
    // granularity. Adjacent ranges can then hold either kind independently.
    return {padded, std::max(raw.alignment, granularity)};
}

std::unique_ptr<HeapAllocation> reserveHeapRange(const std::shared_ptr<Heap> &heap,
    mine_gfx_heap_size requirements, uint32_t memoryTypes, uint64_t requested) {
    need(memoryTypes & (uint32_t(1) << heap->memoryType), "Metal heap memory type is incompatible with the resource");
    need(heap->placement == (requested != UINT64_MAX), "Metal heap allocation method does not match its type");
    auto lease = std::make_unique<HeapAllocation>();
    lease->heap = heap;
    lease->size = requirements.size;
    std::lock_guard lock(heap->mutex);
    need(lease->size <= UINT64_MAX - heap->used, "Metal heap usage overflow");
    if (heap->placement) {
        need(!(requested % requirements.alignment) && requested <= heap->size &&
             lease->size <= heap->size - requested, "Metal heap placement exceeds bounds or alignment");
        lease->offset = requested;
        lease->placement = heap->placements.emplace(requested, lease->size);
    } else {
        auto &ranges = heap->freeRanges;
        auto range = ranges.begin();
        uint64_t start = 0;
        for (; range != ranges.end(); ++range) {
            start = heapAlign(range->first, requirements.alignment);
            const auto end = range->first + range->second;
            if (start <= end && lease->size <= end - start) break;
        }
        need(range != ranges.end(), "Metal heap has no fitting free range");
        lease->offset = start;
        // Preallocate the node while failure is recoverable; destruction and
        // makeAliasable can always return this range without allocating.
        HeapRanges node;
        lease->returned = node.extract(node.emplace(start, lease->size).first);
        const auto oldEnd = range->first + range->second;
        const auto end = start + lease->size;
        if (range->first < start) {
            if (end < oldEnd) ranges.emplace(end, oldEnd - end);
            range->second = start - range->first;
        } else if (end < oldEnd) {
            auto remainder = ranges.extract(range);
            remainder.key() = end;
            remainder.mapped() = oldEnd - end;
            ranges.insert(std::move(remainder));
        } else {
            ranges.erase(range);
        }
    }
    lease->active = true;
    heap->used += lease->size;
    return lease;
}

struct HeapImageBinding {
    std::shared_ptr<Heap> heap;
    std::unique_ptr<HeapAllocation> *lease;
    uint64_t offset;
    mine_gfx_heap_size *requirements;
};

bool overlappingHeapRanges(const HeapAllocation *a, uint64_t aOffset, uint64_t aSize,
                           const HeapAllocation *b, uint64_t bOffset, uint64_t bSize) {
    if (!a || !b || a->heap != b->heap) return false;
    const auto aStart = a->offset + aOffset;
    const auto bStart = b->offset + bOffset;
    return aStart < bStart + bSize && bStart < aStart + aSize;
}

void heapMemoryBarrier(VkCommandBuffer command, VkPipelineStageFlags stage, VkAccessFlags access) {
    VkMemoryBarrier barrier{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
    barrier.srcAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_HOST_WRITE_BIT;
    barrier.dstAccessMask = access;
    vkCmdPipelineBarrier(command, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT | VK_PIPELINE_STAGE_HOST_BIT,
                         stage, 0, 1, &barrier, 0, nullptr, 0, nullptr);
}
