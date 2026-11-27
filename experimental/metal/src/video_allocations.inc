// SPDX-License-Identifier: MIT -- actual decoder allocation/export contracts.
// Only procedures supplied through the retained video-device context are
// observed. Unchanged Vulkan arguments still go to the real loader.
static std::mutex videoDevicesMutex;
static std::map<VkDevice,std::weak_ptr<Device>> videoDevices;
static void trackVideoDevice(const std::shared_ptr<Device> &device) {
    std::lock_guard guard(videoDevicesMutex);
    videoDevices.insert_or_assign(device->device,device);
}
static void untrackVideoDevice(VkDevice device) {
    std::lock_guard guard(videoDevicesMutex);
    videoDevices.erase(device);
}
static std::shared_ptr<Device> trackedVideoDevice(VkDevice device) {
    std::lock_guard guard(videoDevicesMutex);
    auto found=videoDevices.find(device);
    return found==videoDevices.end()?nullptr:found->second.lock();
}
static VideoDevice::Allocation videoAllocationInfo(const VkMemoryAllocateInfo &info) {
    VideoDevice::Allocation value;value.size=info.allocationSize;
    for(auto *next=static_cast<const VkBaseInStructure *>(info.pNext);next;next=next->pNext) {
        if(next->sType==VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO)
            value.exportTypes=reinterpret_cast<const VkExportMemoryAllocateInfo *>(next)->handleTypes;
        else if(next->sType==VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO)
            value.dedicatedImage=reinterpret_cast<const VkMemoryDedicatedAllocateInfo *>(next)->image;
        else if(next->sType==VK_STRUCTURE_TYPE_IMPORT_MEMORY_FD_INFO_KHR)
            value.imported |= reinterpret_cast<const VkImportMemoryFdInfoKHR *>(next)->handleType != 0;
        else if(next->sType==VK_STRUCTURE_TYPE_IMPORT_MEMORY_HOST_POINTER_INFO_EXT)
            value.imported |= reinterpret_cast<const VkImportMemoryHostPointerInfoEXT *>(next)->handleType != 0;
    }
    return value;
}
static VKAPI_ATTR VkResult VKAPI_CALL videoAllocateMemory(VkDevice device,const VkMemoryAllocateInfo *info,
                                                         const VkAllocationCallbacks *allocator,VkDeviceMemory *out) {
    VkResult result=vkAllocateMemory(device,info,allocator,out);
    if(result!=VK_SUCCESS)return result;
    if(auto owner=trackedVideoDevice(device)) {
        try {
            auto record=videoAllocationInfo(*info);
            std::lock_guard guard(owner->video.allocationMutex);
            owner->video.allocations.insert_or_assign(*out,record);
            if (!record.imported)
                owner->allocatedBytes.fetch_add(record.size, std::memory_order_relaxed);
        }catch(const std::bad_alloc &) {
            vkFreeMemory(device,*out,allocator);*out=VK_NULL_HANDLE;
            return VK_ERROR_OUT_OF_HOST_MEMORY;
        }
    }
    return result;
}
static VKAPI_ATTR void VKAPI_CALL videoFreeMemory(VkDevice device,VkDeviceMemory memory,
                                                 const VkAllocationCallbacks *allocator) {
    auto owner=trackedVideoDevice(device);
    uint64_t bytes=0;
    if(owner) {
        std::lock_guard guard(owner->video.allocationMutex);
        auto allocation=owner->video.allocations.find(memory);
        if(allocation!=owner->video.allocations.end()) {
            if (!allocation->second.imported) bytes=allocation->second.size;
            owner->video.allocations.erase(allocation);
        }
    }
    vkFreeMemory(device,memory,allocator);
    if (bytes) owner->allocatedBytes.fetch_sub(bytes, std::memory_order_relaxed);
}
static VKAPI_ATTR VkResult VKAPI_CALL videoCreateImage(VkDevice device,const VkImageCreateInfo *info,
                                                      const VkAllocationCallbacks *allocator,VkImage *out) {
    VkResult result=vkCreateImage(device,info,allocator,out);
    if(result!=VK_SUCCESS)return result;
    if(auto owner=trackedVideoDevice(device)) {
        try {
            VideoDevice::Image record;
            record.format=info->format;record.tiling=info->tiling;record.usage=info->usage;record.flags=info->flags;
            record.extent=info->extent;record.layers=info->arrayLayers;record.mips=info->mipLevels;
            for(auto *next=static_cast<const VkBaseInStructure *>(info->pNext);next;next=next->pNext)
                if(next->sType==VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO)
                    record.externalTypes=reinterpret_cast<const VkExternalMemoryImageCreateInfo *>(next)->handleTypes;
            std::lock_guard guard(owner->video.allocationMutex);
            owner->video.images.insert_or_assign(*out,record);
        }catch(const std::bad_alloc &) {
            vkDestroyImage(device,*out,allocator);*out=VK_NULL_HANDLE;
            return VK_ERROR_OUT_OF_HOST_MEMORY;
        }
    }
    return result;
}
static VKAPI_ATTR void VKAPI_CALL videoDestroyImage(VkDevice device,VkImage image,
                                                   const VkAllocationCallbacks *allocator) {
    if(auto owner=trackedVideoDevice(device)) {
        std::lock_guard guard(owner->video.allocationMutex);
        owner->video.images.erase(image);
    }
    vkDestroyImage(device,image,allocator);
}
static PFN_vkVoidFunction videoAllocationProc(const char *name) {
    if(!std::strcmp(name,"vkAllocateMemory"))return reinterpret_cast<PFN_vkVoidFunction>(videoAllocateMemory);
    if(!std::strcmp(name,"vkFreeMemory"))return reinterpret_cast<PFN_vkVoidFunction>(videoFreeMemory);
    if(!std::strcmp(name,"vkCreateImage"))return reinterpret_cast<PFN_vkVoidFunction>(videoCreateImage);
    if(!std::strcmp(name,"vkDestroyImage"))return reinterpret_cast<PFN_vkVoidFunction>(videoDestroyImage);
    return nullptr;
}
static VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL videoDeviceProcAddr(VkDevice device,const char *name) {
    if(auto function=videoAllocationProc(name))return function;
    return vkGetDeviceProcAddr(device,name);
}
static VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL videoInstanceProcAddr(VkInstance instance,const char *name) {
    if(auto function=videoAllocationProc(name))return function;
    if(!std::strcmp(name,"vkGetDeviceProcAddr"))return reinterpret_cast<PFN_vkVoidFunction>(videoDeviceProcAddr);
    if(!std::strcmp(name,"vkGetInstanceProcAddr"))return reinterpret_cast<PFN_vkVoidFunction>(videoInstanceProcAddr);
    return vkGetInstanceProcAddr(instance,name);
}
