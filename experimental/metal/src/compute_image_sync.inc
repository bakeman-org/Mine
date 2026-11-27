// Image layouts describe Vulkan subresources. Access history is local to the
// command buffer; a new command imports work already ordered on the device queue.
class ComputeImageSync {
    struct Access {
        VkImageLayout layout;
        VkAccessFlags mask;
        VkPipelineStageFlags stages;
        bool operator==(const Access &) const = default;
    };
    struct Image {
        Access access;
        std::vector<Access> subresources;
        std::shared_ptr<const std::vector<VkImageLayout>> layouts;
        bool initialized;

        static Access initial(VkImageLayout layout,bool heap) {
            if(layout==VK_IMAGE_LAYOUT_UNDEFINED)
                return {layout,0,heap ? VK_PIPELINE_STAGE_ALL_COMMANDS_BIT : VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT};
            return {layout,VK_ACCESS_MEMORY_READ_BIT|VK_ACCESS_MEMORY_WRITE_BIT,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT};
        }

        explicit Image(const Target &target)
            : access(initial(target.colorLayout,bool(target.heap))),
              initialized(target.colorLayout!=VK_IMAGE_LAYOUT_UNDEFINED) {
            // Tensor operations use a single storage view containing every layer.
            if(target.tensor||(target.arrayLength==1&&target.mipLevels==1))return;
            subresources.assign(size_t(target.arrayLength)*target.mipLevels,access);
            if(target.colorLayouts)
                for(size_t i=0;i<subresources.size();++i)
                    subresources[i]=initial((*target.colorLayouts)[i],bool(target.heap));
        }

        void prepareLayouts() {
            if(subresources.empty())return;
            const auto first=subresources.front().layout;
            access.layout=first;
            for(const auto &part:subresources) {
                if(part.layout==first)continue;
                // Keep the existing whole-image availability check for other
                // APIs. Subresource transitions use the actual layouts below.
                if(first==VK_IMAGE_LAYOUT_UNDEFINED)access.layout=part.layout;
                auto result=std::make_shared<std::vector<VkImageLayout>>();
                result->reserve(subresources.size());
                for(const auto &entry:subresources)result->push_back(entry.layout);
                layouts=std::move(result);
                break;
            }
        }
    };

public:
    explicit ComputeImageSync(Command &command) : command(command) {}

    bool initialized(Target &target) {
        return image(target).initialized;
    }

    void markWritten(Target &target) {
        image(target).initialized=true;
    }

    void use(Target &target,VkImageSubresourceRange range,VkImageLayout layout,
             VkAccessFlags mask,VkPipelineStageFlags stages) {
        auto &current=image(target);
        const Access next{layout,mask,stages};
        if(target.heap)heapMemoryBarrier(command.command,stages,mask);
        if(target.external&&externalTouched.insert(&target).second) {
            if(!command.producerSemaphore)createAvailabilitySemaphore(command);
            if(target.externalOwned) {
                acquireExternalColor(command,target,layout,mask,stages);
                current.access=next;
                return;
            }
            importConsumers(command,target,stages);
        }

        if(current.subresources.empty()) {
            barrier(target,target.colorRange(),current.access,next);
            current.access=next;
            return;
        }

        const uint32_t endMip=range.baseMipLevel+range.levelCount;
        const uint32_t endLayer=range.baseArrayLayer+range.layerCount;
        for(uint32_t mip=range.baseMipLevel;mip<endMip;++mip) {
            auto row=current.subresources.data()+size_t(mip)*target.arrayLength;
            for(uint32_t layer=range.baseArrayLayer;layer<endLayer;) {
                const auto previous=row[layer];
                uint32_t end=layer+1;
                while(end<endLayer&&row[end]==previous)++end;
                barrier(target,{VK_IMAGE_ASPECT_COLOR_BIT,mip,1,layer,end-layer},previous,next);
                std::fill(row+layer,row+end,next);
                layer=end;
            }
        }
    }

    void flush() {
        if(barriers.empty())return;
        vkCmdPipelineBarrier(command.command,sourceStages,destinationStages,0,0,nullptr,0,nullptr,
                             uint32_t(barriers.size()),barriers.data());
        barriers.clear();
        sourceStages=destinationStages=0;
    }

    void releaseExternal() {
        for(auto *target:externalTouched) {
            const auto &last=image(*target).access;
            releaseExternalColor(command,*target,last.layout,last.mask,last.stages);
        }
    }

    void prepareLayouts(QueueSubmissionBatch *submission) {
        for(auto &[target,current]:images) {
            current.prepareLayouts();
            if(submission)submission->remember(target);
        }
    }

    void publishLayouts() {
        for(auto &[target,current]:images) {
            if(target->external) target->setUniformColorLayout(VK_IMAGE_LAYOUT_GENERAL);
            else {
                target->colorLayout=current.access.layout;
                target->colorLayouts=std::move(current.layouts);
            }
        }
        for(auto *target:externalTouched)target->externalOwned=true;
    }

    void publishExternal() {
        try {
            for(auto *target:externalTouched)publishAvailability(command,*target);
        } catch (...) {
            for(auto *target:externalTouched)target->externalSyncFailed=true;
            throw;
        }
    }

private:
    Image &image(Target &target) {
        return images.try_emplace(&target,target).first->second;
    }

    void barrier(const Target &target,VkImageSubresourceRange range,const Access &previous,const Access &next) {
        constexpr VkAccessFlags readOnly=VK_ACCESS_SHADER_READ_BIT|VK_ACCESS_TRANSFER_READ_BIT;
        // The first read already established visibility for identical reads.
        if(previous==next&&(next.mask&~readOnly)==0)return;
        VkImageMemoryBarrier dependency{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
        dependency.srcAccessMask=previous.mask;
        dependency.dstAccessMask=next.mask;
        dependency.oldLayout=previous.layout;
        dependency.newLayout=next.layout;
        dependency.srcQueueFamilyIndex=dependency.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
        dependency.image=target.color.image;
        dependency.subresourceRange=range;
        sourceStages|=previous.stages;
        destinationStages|=next.stages;
        if(!barriers.empty()) {
            auto &last=barriers.back();
            auto &bounds=last.subresourceRange;
            if(last.image==dependency.image&&last.oldLayout==previous.layout&&last.newLayout==next.layout&&
               last.srcAccessMask==previous.mask&&last.dstAccessMask==next.mask&&
               bounds.baseArrayLayer==range.baseArrayLayer&&bounds.layerCount==range.layerCount&&
               bounds.baseMipLevel+bounds.levelCount==range.baseMipLevel) {
                bounds.levelCount+=range.levelCount;
                return;
            }
        }
        barriers.push_back(dependency);
    }

    Command &command;
    std::map<Target*,Image> images;
    std::set<Target*> externalTouched;
    std::vector<VkImageMemoryBarrier> barriers;
    VkPipelineStageFlags sourceStages=0,destinationStages=0;
};
