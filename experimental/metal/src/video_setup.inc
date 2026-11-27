// SPDX-License-Identifier: MIT -- decode queue and feature discovery on the selected GPU.
void videoSetup(Device &device,std::vector<const char*> &extensions) {
    constexpr const char *required[]={VK_KHR_VIDEO_QUEUE_EXTENSION_NAME,
        VK_KHR_VIDEO_DECODE_QUEUE_EXTENSION_NAME};
    uint32_t count=0;
    vkcheck(vkEnumerateDeviceExtensionProperties(device.physical,nullptr,&count,nullptr),"enumerate video extensions");
    std::vector<VkExtensionProperties> available(count);
    vkcheck(vkEnumerateDeviceExtensionProperties(device.physical,nullptr,&count,available.data()),"read video extensions");
    auto hasExtension=[&](const char *extension) {
        return std::any_of(available.begin(),available.end(),[&](const auto &item){return !strcmp(item.extensionName,extension);});
    };
    for(const char *extension:required) {
        if(!hasExtension(extension))
            throw Error(MINE_GFX_UNSUPPORTED,std::string("Vulkan Video extension unavailable: ")+extension);
        extensions.push_back(extension);
    }
    VkVideoCodecOperationFlagsKHR supportedOperations=0;
    if(hasExtension(VK_KHR_VIDEO_DECODE_H264_EXTENSION_NAME))
        supportedOperations|=VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR;
    if(hasExtension(VK_KHR_VIDEO_DECODE_H265_EXTENSION_NAME))
        supportedOperations|=VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR;
    if(hasExtension(VK_KHR_VIDEO_DECODE_AV1_EXTENSION_NAME))
        supportedOperations|=VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR;

    vkGetPhysicalDeviceQueueFamilyProperties2(device.physical,&count,nullptr);
    std::vector<VkQueueFamilyProperties2> queues(count,{VK_STRUCTURE_TYPE_QUEUE_FAMILY_PROPERTIES_2});
    std::vector<VkQueueFamilyVideoPropertiesKHR> video(count,{VK_STRUCTURE_TYPE_QUEUE_FAMILY_VIDEO_PROPERTIES_KHR});
    for(uint32_t i=0;i<count;i++) queues[i].pNext=&video[i];
    vkGetPhysicalDeviceQueueFamilyProperties2(device.physical,&count,queues.data());
    auto &state=device.video;
    state.graphicsFlags=queues.at(device.family).queueFamilyProperties.queueFlags;
    if(!(state.graphicsFlags & VK_QUEUE_COMPUTE_BIT))
        throw Error(MINE_GFX_UNSUPPORTED,"graphics queue cannot sample decoded images in compute");
    auto score=[](VkVideoCodecOperationFlagsKHR operations) {
        return ((operations&VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR)?4:0)+
               ((operations&VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR)?2:0)+
               ((operations&VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR)?1:0);
    };
    for(uint32_t i=0;i<count;i++) {
        auto &queue=queues[i].queueFamilyProperties;
        auto operations=video[i].videoCodecOperations & supportedOperations;
        // Preserve AVC support when a device advertises different codecs on
        // different queue families. Prefer the existing AVC/HEVC coverage
        // while admitting AV1 when the selected queue can decode it.
        if(!queue.queueCount || !(queue.queueFlags&VK_QUEUE_VIDEO_DECODE_BIT_KHR) ||
           score(operations)<=score(state.operations))continue;
        state.family=i;
        state.decodeFlags=queue.queueFlags;
        state.operations=operations;
        if(operations==supportedOperations)break;
    }
    if(state.family==VK_QUEUE_FAMILY_IGNORED)
        throw Error(MINE_GFX_UNSUPPORTED,"selected GPU has no compatible Vulkan Video decode queue");
    if(state.operations&VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR)
        extensions.push_back(VK_KHR_VIDEO_DECODE_H264_EXTENSION_NAME);
    if(state.operations&VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR)
        extensions.push_back(VK_KHR_VIDEO_DECODE_H265_EXTENSION_NAME);
    if(state.operations&VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR)
        extensions.push_back(VK_KHR_VIDEO_DECODE_AV1_EXTENSION_NAME);

    VkPhysicalDeviceVulkan11Features supported11{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES};
    VkPhysicalDeviceVulkan12Features supported12{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES};
    VkPhysicalDeviceVulkan13Features supported13{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES};
    VkPhysicalDeviceFeatures2 supported{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2};
    supported.pNext=&supported11;supported11.pNext=&supported12;supported12.pNext=&supported13;
    vkGetPhysicalDeviceFeatures2(device.physical,&supported);
    if(!supported11.samplerYcbcrConversion || !supported12.timelineSemaphore || !supported13.synchronization2)
        throw Error(MINE_GFX_UNSUPPORTED,"Vulkan Video needs YCbCr conversion, timeline semaphores and synchronization2");
    state.features11.samplerYcbcrConversion=VK_TRUE;
    state.features11.pNext=&state.features12;
    state.features12.timelineSemaphore=VK_TRUE;
    state.features12.shaderFloat16=device.halfProfile.enabled;
    state.features12.storageBuffer8BitAccess=supported12.storageBuffer8BitAccess;
    device.storage8=supported12.storageBuffer8BitAccess;
    state.features12.pNext=&state.features13;
    state.features13.synchronization2=VK_TRUE;
}
