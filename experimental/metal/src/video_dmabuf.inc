// SPDX-License-Identifier: MIT -- retained, read-only external decoder planes.
extern "C" int mine_gfx_video_dma_buf_import(mine_gfx_device *handle,const mine_gfx_video_dma_buf *frame,
                                             mine_gfx_target **out,char *diag,size_t cap) {
    if(out)*out=nullptr;
    return guarded(diag,cap,[&] {
        need(handle&&frame&&out&&frame->width&&frame->height&&frame->fd>=0&&frame->object_size&&
             frame->memory_plane_count&&frame->memory_plane_count<=4&&frame->opaque&&frame->retain&&frame->release&&
             !(frame->flags&~(MINE_GFX_VIDEO_DMA_ACQUIRE_FENCE|MINE_GFX_VIDEO_DMA_ALLOW_PRIME))&&
             (!(frame->flags&MINE_GFX_VIDEO_DMA_ACQUIRE_FENCE)||frame->acquire_sync_fd>=0)&&
             (frame->format==10||frame->format==30||frame->format==70||frame->format==80),"invalid dma-buf video plane");
        auto d=handle->object;
        // Import owns a new image, memory and view until publication. A PRIME
        // import may wake the GPU in the driver while other threads display
        // frames already imported. Only the shared counter needs the lock.
        if((frame->flags&1)&&!d->importSemaphoreFd)throw Error(MINE_GFX_UNSUPPORTED,"Vulkan device has no sync_file semaphore import");
        if(!d->videoDmaBuf)throw Error(MINE_GFX_UNSUPPORTED,"Vulkan device has no foreign dma-buf image import");
        if(!(frame->flags&MINE_GFX_VIDEO_DMA_ALLOW_PRIME)&&
           (uint64_t(d->drm.renderMajor)!=frame->render_major||uint64_t(d->drm.renderMinor)!=frame->render_minor))
            throw Error(MINE_GFX_UNSUPPORTED,"producer and consumer physical GPUs differ; refusing cross-GPU copy");
        VkFormat format=frame->format==10?VK_FORMAT_R8_UNORM:frame->format==30?VK_FORMAT_R8G8_UNORM:frame->format==70?VK_FORMAT_R8G8B8A8_UNORM:VK_FORMAT_B8G8R8A8_UNORM;
        VkDrmFormatModifierPropertiesListEXT modifiers{VK_STRUCTURE_TYPE_DRM_FORMAT_MODIFIER_PROPERTIES_LIST_EXT};
        VkFormatProperties2 properties{VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_2};
        properties.pNext=&modifiers;
        vkGetPhysicalDeviceFormatProperties2(d->physical,format,&properties);
        std::vector<VkDrmFormatModifierPropertiesEXT> choices(modifiers.drmFormatModifierCount);
        modifiers.pDrmFormatModifierProperties=choices.data();
        vkGetPhysicalDeviceFormatProperties2(d->physical,format,&properties);
        auto found=std::find_if(choices.begin(),choices.end(),[&](const auto &candidate) {
            return candidate.drmFormatModifier==frame->modifier&&candidate.drmFormatModifierPlaneCount==frame->memory_plane_count&&
                (candidate.drmFormatModifierTilingFeatures&VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT);
        });
        if(found==choices.end())throw Error(MINE_GFX_UNSUPPORTED,"decoder plane modifier cannot be sampled by this GPU");
        VkPhysicalDeviceImageDrmFormatModifierInfoEXT modifierInfo{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_DRM_FORMAT_MODIFIER_INFO_EXT};
        modifierInfo.drmFormatModifier=frame->modifier;
        modifierInfo.sharingMode=VK_SHARING_MODE_EXCLUSIVE;
        VkPhysicalDeviceExternalImageFormatInfo externalInfo{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO};
        externalInfo.pNext=&modifierInfo;
        externalInfo.handleType=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
        VkPhysicalDeviceImageFormatInfo2 query{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2};
        query.pNext=&externalInfo;query.format=format;query.type=VK_IMAGE_TYPE_2D;
        query.tiling=VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT;query.usage=VK_IMAGE_USAGE_SAMPLED_BIT;query.flags=0;
        VkExternalImageFormatProperties externalProperties{VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES};
        VkImageFormatProperties2 imageProperties{VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2};
        imageProperties.pNext=&externalProperties;
        VkResult supported=vkGetPhysicalDeviceImageFormatProperties2(d->physical,&query,&imageProperties);
        if(supported!=VK_SUCCESS||
           !(externalProperties.externalMemoryProperties.externalMemoryFeatures&VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT)||
           frame->width>imageProperties.imageFormatProperties.maxExtent.width||frame->height>imageProperties.imageFormatProperties.maxExtent.height)
            throw Error(MINE_GFX_UNSUPPORTED,"decoder plane extent/modifier is not importable (status "+std::to_string(supported)+
                ", features "+std::to_string(externalProperties.externalMemoryProperties.externalMemoryFeatures)+
                ", modifier "+std::to_string(frame->modifier)+")");
        auto target=std::make_shared<Target>();
        target->owner=d;target->width=frame->width;target->height=frame->height;target->format=frame->format;target->sampleable=true;
        target->modifier=frame->modifier;
        target->importedSamplingFeatures=found->drmFormatModifierTilingFeatures;
        void *retained=frame->retain(frame->opaque);
        if(!retained)throw Error(MINE_GFX_FAILED,"cannot retain dma-buf decoder frame");
        target->importedVideo=std::shared_ptr<void>(retained,frame->release);
        if(frame->flags&1){target->importedAcquireFd=fcntl(frame->acquire_sync_fd,F_DUPFD_CLOEXEC,0);if(target->importedAcquireFd<0)throw Error(MINE_GFX_FAILED,"cannot retain producer sync_file");}
        VkSubresourceLayout layouts[4]{};
        for(unsigned i=0;i<frame->memory_plane_count;i++) {
            need(frame->strides[i]&&frame->offsets[i]<frame->object_size,"invalid decoder plane memory layout");
            layouts[i].offset=frame->offsets[i];layouts[i].rowPitch=frame->strides[i];
        }
        VkImageDrmFormatModifierExplicitCreateInfoEXT explicitModifier{VK_STRUCTURE_TYPE_IMAGE_DRM_FORMAT_MODIFIER_EXPLICIT_CREATE_INFO_EXT};
        explicitModifier.drmFormatModifier=frame->modifier;
        explicitModifier.drmFormatModifierPlaneCount=frame->memory_plane_count;
        explicitModifier.pPlaneLayouts=layouts;
        VkExternalMemoryImageCreateInfo external{VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO};
        external.pNext=&explicitModifier;external.handleTypes=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
        VkImageCreateInfo create{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
        create.pNext=&external;create.flags=query.flags;create.imageType=query.type;create.format=format;
        create.extent={frame->width,frame->height,1};create.mipLevels=create.arrayLayers=1;create.samples=VK_SAMPLE_COUNT_1_BIT;
        create.tiling=query.tiling;create.usage=query.usage;create.sharingMode=VK_SHARING_MODE_EXCLUSIVE;
        vkcheck(vkCreateImage(d->device,&create,nullptr,&target->color.image),"create imported decoder plane");
        VkMemoryRequirements requirements{};
        vkGetImageMemoryRequirements(d->device,target->color.image,&requirements);
        need(frame->object_size>=requirements.size,"decoder dma-buf is shorter than image memory requirements");
        VkMemoryFdPropertiesKHR fdProperties{VK_STRUCTURE_TYPE_MEMORY_FD_PROPERTIES_KHR};
        vkcheck(d->getMemoryFdProperties(d->device,VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT,frame->fd,&fdProperties),"query decoder dma-buf memory");
        VkMemoryDedicatedAllocateInfo dedicated{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO};
        dedicated.image=target->color.image;
        VkImportMemoryFdInfoKHR import{VK_STRUCTURE_TYPE_IMPORT_MEMORY_FD_INFO_KHR};
        import.pNext=&dedicated;import.handleType=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
        import.fd=fcntl(frame->fd,F_DUPFD_CLOEXEC,0);
        if(import.fd<0)throw Error(MINE_GFX_FAILED,"cannot duplicate decoder dma-buf");
        VkMemoryAllocateInfo allocation{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        allocation.pNext=&import;allocation.allocationSize=frame->object_size;
        try {allocation.memoryTypeIndex=d->memoryType(requirements.memoryTypeBits&fdProperties.memoryTypeBits,0);}
        catch(...) {close(import.fd);throw;}
        VkResult result=vkAllocateMemory(d->device,&allocation,nullptr,&target->color.memory);
        if(result!=VK_SUCCESS)close(import.fd); // Vulkan consumes the duplicate only on success.
        vkcheck(result,"import decoder dma-buf memory");
        vkcheck(vkBindImageMemory(d->device,target->color.image,target->color.memory,0),"bind decoder dma-buf image");
        VkImageViewCreateInfo view{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
        view.image=target->color.image;view.viewType=VK_IMAGE_VIEW_TYPE_2D;view.format=format;
        view.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};
        vkcheck(vkCreateImageView(d->device,&view,nullptr,&target->computeView),"view of imported decoder plane");
        target->colorLayout=VK_IMAGE_LAYOUT_GENERAL;
        *out=new mine_gfx_target{std::move(target)};
        std::lock_guard lock(d->mutex);
        d->stats.target_creates++;
    });
}

