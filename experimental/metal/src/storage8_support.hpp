// SPDX-License-Identifier: MIT
#pragma once
#include <vulkan/vulkan.h>

namespace mine_storage8 {
// The caller verifies VK_KHR_8bit_storage for the Vulkan 1.1 device path.
// Enable only the storage-buffer bit used by our SPIR-V modules.
inline bool attach(VkPhysicalDevice physical, VkPhysicalDevice8BitStorageFeatures &enabled,
                   VkDeviceCreateInfo &create) {
    VkPhysicalDevice8BitStorageFeatures available{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_8BIT_STORAGE_FEATURES};
    VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &available};
    vkGetPhysicalDeviceFeatures2(physical, &features);
    if (!available.storageBuffer8BitAccess) return false;
    enabled.storageBuffer8BitAccess = VK_TRUE;
    enabled.pNext = const_cast<void *>(create.pNext);
    create.pNext = &enabled;
    return true;
}
}
