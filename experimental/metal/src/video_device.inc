// SPDX-License-Identifier: MIT -- opt-in decode queue on the existing gfx device.
struct VideoDevice {
    struct Allocation {
        VkDeviceSize size=0;
        VkExternalMemoryHandleTypeFlags exportTypes=0;
        VkImage dedicatedImage{};
        bool imported=false;
    };
    struct Image {
        VkFormat format{};
        VkImageTiling tiling{};
        VkImageUsageFlags usage{};
        VkImageCreateFlags flags{};
        VkExtent3D extent{};
        uint32_t layers=0,mips=0;
        VkExternalMemoryHandleTypeFlags externalTypes=0;
    };
    std::mutex allocationMutex;
    std::map<VkDeviceMemory,Allocation> allocations;
    std::map<VkImage,Image> images;
    uint32_t family=VK_QUEUE_FAMILY_IGNORED;
    VkQueue queue{};
    VkQueueFlags graphicsFlags{},decodeFlags{};
    VkVideoCodecOperationFlagsKHR operations{};
    VkPhysicalDeviceVulkan11Features features11{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES};
    VkPhysicalDeviceVulkan12Features features12{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES};
    VkPhysicalDeviceVulkan13Features features13{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES};
    std::vector<const char*> instanceExtensions,deviceExtensions;
    std::mutex decodeMutex, framesMutex;
};
