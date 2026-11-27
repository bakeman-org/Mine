/* SPDX-License-Identifier: MIT */
class ComputeBufferCopies {
    struct Range {
        uint64_t begin, end;
    };
    using Position=std::vector<ComputeOperation>::const_iterator;
    static constexpr size_t maxRegions=4096;

    VkCommandBuffer command;
    ComputeBufferSync &sync;
    std::vector<VkBufferCopy> regions;
    std::vector<Range> reads,writes;

    static bool overlap(uint64_t a,uint64_t aSize,uint64_t b,uint64_t bSize) {
        return a<b+bSize&&b<a+aSize;
    }
    static bool adjacentConflict(const VkBufferCopy &a,const VkBufferCopy &b,bool sameBuffer) {
        return overlap(a.dstOffset,a.size,b.dstOffset,b.size)||
            (sameBuffer&&(overlap(a.srcOffset,a.size,b.dstOffset,b.size)||
                          overlap(a.dstOffset,a.size,b.srcOffset,b.size)));
    }
    static void appendRange(std::vector<Range> &ranges,Range next) {
        if (!ranges.empty()&&next.begin<=ranges.back().end)
            ranges.back().end=std::max(ranges.back().end,next.end);
        else
            ranges.push_back(next);
    }

    bool prepare(Position first,Position last,bool sameBuffer) {
        regions.clear();
        for (auto position=first;position!=last;++position) regions.push_back(position->bufferCopy);
        const auto byDestination=[](const VkBufferCopy &a,const VkBufferCopy &b) { return a.dstOffset<b.dstOffset; };
        if (!std::is_sorted(regions.begin(),regions.end(),byDestination))
            std::sort(regions.begin(),regions.end(),byDestination);

        // Adjacent regions with the same source-to-destination mapping can
        // share a single copy region. Other regions keep their original mapping.
        size_t count=0;
        for (const VkBufferCopy copy : regions) {
            if (count) {
                auto &prior=regions[count-1];
                if (copy.dstOffset<prior.dstOffset+prior.size) return false;
                if (copy.dstOffset==prior.dstOffset+prior.size&&copy.srcOffset==prior.srcOffset+prior.size) {
                    prior.size+=copy.size;
                    continue;
                }
            }
            regions[count++]=copy;
        }
        regions.resize(count);

        reads.clear();
        writes.clear();
        for (const auto &copy : regions) {
            reads.push_back({copy.srcOffset,copy.srcOffset+copy.size});
            appendRange(writes,{copy.dstOffset,copy.dstOffset+copy.size});
        }
        const auto byBegin=[](Range a,Range b) { return a.begin<b.begin; };
        if (!std::is_sorted(reads.begin(),reads.end(),byBegin)) std::sort(reads.begin(),reads.end(),byBegin);
        count=0;
        for (const Range range : reads) {
            if (count&&range.begin<=reads[count-1].end) reads[count-1].end=std::max(reads[count-1].end,range.end);
            else reads[count++]=range;
        }
        reads.resize(count);

        if (sameBuffer) {
            auto writer=writes.begin();
            for (const auto &read : reads) {
                while (writer!=writes.end()&&writer->end<=read.begin) ++writer;
                if (writer!=writes.end()&&writer->begin<read.end) return false;
            }
        }
        return true;
    }

    void recordRange(Position first,Position last) {
        const auto &source=*first->sourceBuffer;
        const auto &destination=*first->buffer;
        const auto count=last-first;
        if (count==1) {
            sync.before(*first);
            vkCmdCopyBuffer(command,source.buffer,destination.buffer,1,&first->bufferCopy);
            return;
        }
        if (!prepare(first,last,source.buffer==destination.buffer)) {
            // Keep execution order for dependent copies. Recursion is bounded
            // by maxRegions, and each smaller batch is validated independently.
            const auto middle=first+count/2;
            recordRange(first,middle);
            recordRange(middle,last);
            return;
        }
        sync.before([&](auto visit) {
            for (const auto &read : reads)
                visit(ComputeBufferUse{&source,read.begin,read.end-read.begin,
                                       VK_ACCESS_TRANSFER_READ_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT});
            for (const auto &write : writes)
                visit(ComputeBufferUse{&destination,write.begin,write.end-write.begin,
                                       VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT});
        });
        vkCmdCopyBuffer(command,source.buffer,destination.buffer,static_cast<uint32_t>(regions.size()),regions.data());
    }

public:
    ComputeBufferCopies(VkCommandBuffer command,ComputeBufferSync &sync) : command(command),sync(sync) {}

    Position record(Position first,Position end) {
        auto last=first+1;
        // Heap and imported storage can alias other Vulkan buffer handles.
        // Keep those copies on the per-operation synchronization path.
        if (!first->sourceBuffer->heap&&!first->buffer->heap&&
            !first->sourceBuffer->hostMemory&&!first->buffer->hostMemory) {
            const auto limit=first+std::min<size_t>(end-first,maxRegions);
            const bool sameBuffer=first->sourceBuffer->buffer==first->buffer->buffer;
            while (last!=limit&&last->kind==ComputeOperation::BufferToBuffer&&
                   last->sourceBuffer==first->sourceBuffer&&last->buffer==first->buffer&&
                   !adjacentConflict(std::prev(last)->bufferCopy,last->bufferCopy,sameBuffer))
                ++last;
        }
        recordRange(first,last);
        return last;
    }
};
