// SPDX-License-Identifier: MIT -- read ownership for external decoder images.
class ForeignVideoReadSet {
    std::set<Target *> images;
    static void barrier(VkCommandBuffer command,Target &image,VkPipelineStageFlags stage,bool release) {
        VkImageMemoryBarrier transition{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
        transition.oldLayout=VK_IMAGE_LAYOUT_GENERAL;
        transition.newLayout=VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
        transition.dstAccessMask=VK_ACCESS_SHADER_READ_BIT;
        transition.srcQueueFamilyIndex=VK_QUEUE_FAMILY_FOREIGN_EXT;
        transition.dstQueueFamilyIndex=image.owner->family;
        if(release) {
            std::swap(transition.oldLayout,transition.newLayout);
            std::swap(transition.srcAccessMask,transition.dstAccessMask);
            std::swap(transition.srcQueueFamilyIndex,transition.dstQueueFamilyIndex);
        }
        transition.image=image.color.image;
        transition.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};
        vkCmdPipelineBarrier(command,release?stage:VkPipelineStageFlags(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT),
            release?VkPipelineStageFlags(VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT):stage,0,0,nullptr,0,nullptr,1,&transition);
    }
public:
    void use(Command &command,Target &image,VkPipelineStageFlags stage) {
        if(!images.insert(&image).second)return;
        if(image.importedAcquireFd>=0){
            VkSemaphore semaphore{};VkSemaphoreCreateInfo create{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
            vkcheck(vkCreateSemaphore(image.owner->device,&create,nullptr,&semaphore),"external-video acquire semaphore");
            command.consumerSemaphores.push_back(semaphore);command.consumerStages.push_back(stage);
            int fd=fcntl(image.importedAcquireFd,F_DUPFD_CLOEXEC,0);if(fd<0)throw Error(MINE_GFX_FAILED,"external-video acquire fence duplication failed");
            VkImportSemaphoreFdInfoKHR import{VK_STRUCTURE_TYPE_IMPORT_SEMAPHORE_FD_INFO_KHR};import.semaphore=semaphore;import.flags=VK_SEMAPHORE_IMPORT_TEMPORARY_BIT;import.handleType=VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT;import.fd=fd;
            auto result=image.owner->importSemaphoreFd(image.owner->device,&import);if(result!=VK_SUCCESS)close(fd);vkcheck(result,"external-video producer sync_file import");
        }
        barrier(command.command,image,stage,false);
    }
    void restore(VkCommandBuffer command,VkPipelineStageFlags stage) const {
        for(auto *image:images)barrier(command,*image,stage,true);
    }
};
