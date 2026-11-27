struct ComputeBufferUse {
    const Buffer *buffer;
    uint64_t offset, size;
    VkAccessFlags access;
    VkPipelineStageFlags stages;
};

template<class Visit>
void computeBufferUses(const ComputeOperation &op, Visit visit) {
    switch (op.kind) {
    case ComputeOperation::Dispatch:
    case ComputeOperation::RangeMask:
        for (const auto &r : op.resources) {
            if (!r.buffer) continue;
            const VkAccessFlags access=(r.info.access&MINE_AIR_READ ? VK_ACCESS_SHADER_READ_BIT : 0) |
                                       (r.info.access&MINE_AIR_WRITE ? VK_ACCESS_SHADER_WRITE_BIT : 0);
            visit(ComputeBufferUse{r.buffer.get(),r.offset,r.size,access,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT});
        }
        if (op.indirectBuffer)
            visit(ComputeBufferUse{op.indirectBuffer.get(),op.indirectOffset,(1+op.tails.size())*sizeof(VkDispatchIndirectCommand),
                                   VK_ACCESS_INDIRECT_COMMAND_READ_BIT,VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT});
        break;
    case ComputeOperation::BufferToBuffer:
        visit(ComputeBufferUse{op.sourceBuffer.get(),op.bufferCopy.srcOffset,op.bufferCopy.size,
                               VK_ACCESS_TRANSFER_READ_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT});
        visit(ComputeBufferUse{op.buffer.get(),op.bufferCopy.dstOffset,op.bufferCopy.size,
                               VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT});
        break;
    case ComputeOperation::BufferToImage:
    case ComputeOperation::ImageToBuffer:
        visit(ComputeBufferUse{op.buffer.get(),op.offset,op.bufferSize,op.kind==ComputeOperation::BufferToImage
            ? VK_ACCESS_TRANSFER_READ_BIT : VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT});
        break;
    case ComputeOperation::ImageToImage:
    case ComputeOperation::GenerateMipmaps:
    case ComputeOperation::Barrier:
        break;
    }
}

class ComputeBufferSync {
    static constexpr VkAccessFlags writes=VK_ACCESS_TRANSFER_WRITE_BIT|VK_ACCESS_SHADER_WRITE_BIT;
    static constexpr VkPipelineStageFlags entryStages=VK_PIPELINE_STAGE_ALL_COMMANDS_BIT|VK_PIPELINE_STAGE_HOST_BIT;

    struct Access {
        VkPipelineStageFlags readers=0, writer=0;
        VkAccessFlags written=0, visibleReads=0;
        bool operator==(const Access &) const = default;
    };
    // Keys are byte offsets where the access history changes. Absent ranges
    // have only the dependencies established at the start of the leaf.
    using Ranges=std::pmr::map<uint64_t,Access>;
    struct TrackedUse : ComputeBufferUse {
        Ranges *ranges;
    };
    std::pmr::unsynchronized_pool_resource rangePool;
    std::map<const Buffer *,Ranges> history;
    std::vector<TrackedUse> uses;
    std::vector<VkBufferMemoryBarrier> barriers;
    VkCommandBuffer command;
    bool mappedHeapWrites=false;

    static Ranges::iterator split(Ranges &ranges,uint64_t offset) {
        auto next=ranges.lower_bound(offset);
        if (next!=ranges.end()&&next->first==offset) return next;
        return ranges.emplace_hint(next,offset,next==ranges.begin() ? Access{} : std::prev(next)->second);
    }
    static void mergeBoundary(Ranges &ranges,Ranges::iterator boundary) {
        if (boundary!=ranges.begin()&&std::prev(boundary)->second==boundary->second) ranges.erase(boundary);
    }
    void bufferBarrier(const Buffer &buffer,uint64_t offset,uint64_t size,VkAccessFlags source,VkAccessFlags destination) {
        VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
        barrier.srcAccessMask=source;
        barrier.dstAccessMask=destination;
        barrier.srcQueueFamilyIndex=barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
        barrier.buffer=buffer.buffer;
        barrier.offset=offset;
        barrier.size=size;
        barriers.push_back(barrier);
    }
    void flush(VkPipelineStageFlags source,VkPipelineStageFlags destination) {
        if (source) vkCmdPipelineBarrier(command,source,destination,0,0,nullptr,
            static_cast<uint32_t>(barriers.size()),barriers.data(),0,nullptr);
        barriers.clear();
    }

public:
    ComputeBufferSync(VkCommandBuffer command,const std::vector<ComputeOperation> &operations) : command(command) {
        VkPipelineStageFlags stages=0;
        VkAccessFlags accesses=0;
        for (const auto &op : operations) {
            computeBufferUses(op,[&](ComputeBufferUse use) {
                if (use.buffer->heap) return;
                stages|=use.stages;
                accesses|=use.access;
                // Read-only buffers cannot acquire a dependency inside this
                // leaf. Track readers only for buffers the leaf may write.
                if (use.access&writes) history.try_emplace(use.buffer,&rangePool);
            });
        }
        // Other leaves and submits may have used these buffers in graphics,
        // transfers, or compute. Import their writes once at the boundary.
        if (stages) {
            VkMemoryBarrier entry{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
            entry.srcAccessMask=VK_ACCESS_MEMORY_WRITE_BIT|VK_ACCESS_HOST_WRITE_BIT;
            entry.dstAccessMask=accesses;
            vkCmdPipelineBarrier(command,entryStages,stages,0,1,&entry,0,nullptr,0,nullptr);
        }
    }

    template<class Enumerate>
    void before(Enumerate enumerate) {
        uses.clear();
        VkAccessFlags heapAccess=0;
        VkPipelineStageFlags heapStages=0;
        enumerate([&](ComputeBufferUse use) {
            if (use.buffer->heap) {
                heapAccess|=use.access;
                heapStages|=use.stages;
                mappedHeapWrites|=use.buffer->mapped&&(use.access&writes);
            } else if (use.access) {
                auto found=history.find(use.buffer);
                if (found!=history.end()) uses.push_back({use,&found->second});
            }
        });
        if (heapAccess) heapMemoryBarrier(command,heapStages,heapAccess);

        VkPipelineStageFlags sourceStages=0,destinationStages=0;
        for (const auto &use : uses) {
            const auto &ranges=*use.ranges;
            auto next=ranges.upper_bound(use.offset);
            auto range=next==ranges.begin() ? next : std::prev(next);
            VkAccessFlags sourceAccess=0;
            VkPipelineStageFlags sources=0;
            for (;range!=ranges.end()&&range->first<use.offset+use.size;++range) {
                const auto &prior=range->second;
                const bool writing=use.access&writes;
                if (writing) sources|=prior.readers;
                if (prior.written&&(writing||(use.access&~prior.visibleReads))) {
                    sources|=prior.writer;
                    sourceAccess|=prior.written;
                }
            }
            if (sourceAccess) bufferBarrier(*use.buffer,use.offset,use.size,sourceAccess,use.access);
            if (sources) {
                sourceStages|=sources;
                destinationStages|=use.stages;
            }
        }
        flush(sourceStages,destinationStages);
        // All bindings in a dispatch/copy describe concurrent accesses.
        // Compare them to the previous operation before recording any of them.
        for (const auto &use : uses) {
            if (use.access&writes) continue;
            auto &ranges=*use.ranges;
            auto first=split(ranges,use.offset), last=split(ranges,use.offset+use.size);
            for (auto range=first;range!=last;++range) {
                range->second.readers|=use.stages;
                range->second.visibleReads|=use.access;
            }
            mergeBoundary(ranges,first);
            mergeBoundary(ranges,last);
        }
        for (const auto &use : uses) {
            if (!(use.access&writes)) continue;
            auto &ranges=*use.ranges;
            auto first=split(ranges,use.offset), last=split(ranges,use.offset+use.size);
            ranges.erase(std::next(first),last);
            first->second={0,use.stages,use.access&writes,0};
            mergeBoundary(ranges,first);
            mergeBoundary(ranges,last);
        }
    }

    void before(const ComputeOperation &op) {
        before([&](auto visit) { computeBufferUses(op,visit); });
    }

    void publishHostReads() {
        VkPipelineStageFlags sourceStages=0;
        for (const auto &[buffer,ranges] : history) {
            if (!buffer->mapped||buffer->inlineUpload) continue;
            for (auto range=ranges.begin();range!=ranges.end();++range) {
                const auto &prior=range->second;
                if (!prior.written) continue;
                const auto end=std::next(range)->first;
                sourceStages|=prior.writer;
                bufferBarrier(*buffer,range->first,end-range->first,prior.written,VK_ACCESS_HOST_READ_BIT);
            }
        }
        flush(sourceStages,VK_PIPELINE_STAGE_HOST_BIT);
        if (mappedHeapWrites) heapMemoryBarrier(command,VK_PIPELINE_STAGE_HOST_BIT,VK_ACCESS_HOST_READ_BIT);
    }
};
