// SPDX-License-Identifier: MIT -- same-device, read-only video image use.
struct VideoRead {
    const mine_gfx_video_frame *frame=nullptr;
    VkImageLayout layout=VK_IMAGE_LAYOUT_UNDEFINED;
    VkSemaphore semaphore{};
    uint64_t value=0;
    VkImageLayout readLayout=VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    VkAccessFlags2 access=VK_ACCESS_2_SHADER_SAMPLED_READ_BIT;
    VkPipelineStageFlags2 stages=VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT;
    ~VideoRead() { if (frame) frame->unlock(frame->opaque,value); }
};

class VideoReadSet {
    std::map<const void *,VideoRead> reads;

    static void barrier(VkCommandBuffer command,const VideoRead &read,bool restore) {
        VkImageMemoryBarrier2 transition{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2};
        transition.oldLayout=read.layout;
        transition.newLayout=read.readLayout;
        transition.dstStageMask=read.stages;
        transition.dstAccessMask=read.access;
        if (restore) {
            std::swap(transition.oldLayout,transition.newLayout);
            std::swap(transition.srcStageMask,transition.dstStageMask);
            std::swap(transition.srcAccessMask,transition.dstAccessMask);
        }
        transition.srcQueueFamilyIndex=transition.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
        transition.image=read.frame->image;
        transition.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,read.frame->layer,1};
        VkDependencyInfo dependency{VK_STRUCTURE_TYPE_DEPENDENCY_INFO};
        dependency.imageMemoryBarrierCount=1;
        dependency.pImageMemoryBarriers=&transition;
        vkCmdPipelineBarrier2(command,&dependency);
    }

public:
    void use(VkCommandBuffer command,const mine_gfx_video_frame &frame,
             VkPipelineStageFlags2 stages=VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
             VkImageLayout layout=VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
             VkAccessFlags2 access=VK_ACCESS_2_SHADER_SAMPLED_READ_BIT) {
        auto [position,inserted]=reads.try_emplace(frame.identity);
        if (!inserted) return;
        auto &read=position->second;
        read.stages=stages;read.readLayout=layout;read.access=access;
        frame.lock(frame.opaque,&read.layout,&read.semaphore,&read.value);
        read.frame=&frame;
        need((read.layout==VK_IMAGE_LAYOUT_VIDEO_DECODE_DPB_KHR ||
              read.layout==VK_IMAGE_LAYOUT_VIDEO_DECODE_DST_KHR) && read.semaphore &&
             read.value!=UINT64_MAX,"invalid video frame synchronization state");
        barrier(command,read,false);
    }

    void restore(VkCommandBuffer command) const {
        for (const auto &[key,read]:reads) barrier(command,read,true);
    }

    VkResult submit(VkQueue queue,VkCommandBuffer command,VkFence fence,
                    const std::vector<VkSemaphore> &binaryWaits={},
                    const std::vector<VkPipelineStageFlags> &binaryStages={},VkSemaphore binarySignal=VK_NULL_HANDLE) {
        if (reads.empty()) {
            VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
            submit.commandBufferCount=1;
            submit.pCommandBuffers=&command;
            submit.waitSemaphoreCount=binaryWaits.size();
            submit.pWaitSemaphores=binaryWaits.data();
            submit.pWaitDstStageMask=binaryStages.data();
            if(binarySignal){submit.signalSemaphoreCount=1;submit.pSignalSemaphores=&binarySignal;}
            return vkQueueSubmit(queue,1,&submit,fence);
        }
        std::vector<VkSemaphoreSubmitInfo> waits,signals;
        waits.reserve(reads.size()+binaryWaits.size());
        signals.reserve(reads.size()+bool(binarySignal));
        for(auto semaphore:binaryWaits) {
            VkSemaphoreSubmitInfo sync{VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO};
            sync.semaphore=semaphore;sync.stageMask=VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
            waits.push_back(sync);
        }
        if(binarySignal) {
            VkSemaphoreSubmitInfo sync{VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO};
            sync.semaphore=binarySignal;sync.stageMask=VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
            signals.push_back(sync);
        }
        for (const auto &[key,read]:reads) {
            VkSemaphoreSubmitInfo sync{VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO};
            sync.semaphore=read.semaphore;
            sync.value=read.value;
            sync.stageMask=VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
            waits.push_back(sync);
            sync.value++;
            signals.push_back(sync);
        }
        VkCommandBufferSubmitInfo commands{VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO};
        commands.commandBuffer=command;
        VkSubmitInfo2 submit{VK_STRUCTURE_TYPE_SUBMIT_INFO_2};
        submit.waitSemaphoreInfoCount=waits.size();
        submit.pWaitSemaphoreInfos=waits.data();
        submit.commandBufferInfoCount=1;
        submit.pCommandBufferInfos=&commands;
        submit.signalSemaphoreInfoCount=signals.size();
        submit.pSignalSemaphoreInfos=signals.data();
        VkResult result=vkQueueSubmit2(queue,1,&submit,fence);
        if (result==VK_SUCCESS)
            for (auto &[key,read]:reads) read.value++;
        return result;
    }
};
