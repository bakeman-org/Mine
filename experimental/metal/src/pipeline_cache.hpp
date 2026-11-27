// SPDX-License-Identifier: MIT
#pragma once

#include <vulkan/vulkan.h>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <span>
#include <string>
#include <vector>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace mine_pipeline_cache {
using Bytes = std::vector<unsigned char>;
constexpr size_t maxBytes = 16 * 1024 * 1024;

inline std::string path(const VkPhysicalDeviceProperties &device, const char *kind) {
    const char *enabled = std::getenv("MINE_VULKAN_PIPELINE_CACHE");
    if (enabled && !std::strcmp(enabled, "0")) return {};
    const char *xdg = std::getenv("XDG_CACHE_HOME");
    const char *home = std::getenv("HOME");
    std::string root;
    if (xdg && *xdg) root = xdg;
    else if (home && *home) root = std::string(home) + "/.cache";
    else return {};

    char deviceName[64];
    std::snprintf(deviceName, sizeof(deviceName), "%08x-%08x-%08x-", device.vendorID,
                  device.deviceID, device.driverVersion);
    std::string file = root + "/mine/vulkan-pipelines/" + kind + "-" + deviceName;
    constexpr char hex[] = "0123456789abcdef";
    for (unsigned char c : device.pipelineCacheUUID) {
        file += hex[c >> 4];
        file += hex[c & 15];
    }
    return file + ".bin";
}

inline bool compatible(std::span<const unsigned char> data, const VkPhysicalDeviceProperties &device) {
    if (data.size() < sizeof(VkPipelineCacheHeaderVersionOne)) return false;
    VkPipelineCacheHeaderVersionOne header{};
    std::memcpy(&header, data.data(), sizeof(header));
    return header.headerSize >= sizeof(header) && header.headerSize <= data.size() &&
           header.headerVersion == VK_PIPELINE_CACHE_HEADER_VERSION_ONE &&
           header.vendorID == device.vendorID && header.deviceID == device.deviceID &&
           !std::memcmp(header.pipelineCacheUUID, device.pipelineCacheUUID, VK_UUID_SIZE);
}

inline Bytes load(const std::string &file, const VkPhysicalDeviceProperties &device) {
    if (file.empty()) return {};
    int fd = ::open(file.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return {};
    struct stat info{};
    if (::fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_uid != ::geteuid() ||
        info.st_size <= 0 || uint64_t(info.st_size) > maxBytes) {
        ::close(fd);
        return {};
    }
    Bytes data;
    try { data.resize(size_t(info.st_size)); }
    catch (...) { ::close(fd); return {}; }
    size_t offset = 0;
    while (offset < data.size()) {
        ssize_t count = ::read(fd, data.data() + offset, data.size() - offset);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        offset += size_t(count);
    }
    ::close(fd);
    if (offset != data.size() || !compatible(data, device)) return {};
    return data;
}

inline VkResult create(VkDevice device, const VkPhysicalDeviceProperties &properties,
                       const std::string &file, VkPipelineCache *cache) {
    auto data = load(file, properties);
    VkPipelineCacheCreateInfo info{VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO};
    info.initialDataSize = data.size();
    info.pInitialData = data.empty() ? nullptr : data.data();
    VkResult status = vkCreatePipelineCache(device, &info, nullptr, cache);
    if (status != VK_SUCCESS && !data.empty()) {
        info.initialDataSize = 0;
        info.pInitialData = nullptr;
        return vkCreatePipelineCache(device, &info, nullptr, cache);
    }
    if (status == VK_SUCCESS && !data.empty() && std::getenv("MINE_TRACE_GPU_UI"))
        std::fprintf(stderr, "mine: loaded %zu bytes of Vulkan pipeline cache for %s\n", data.size(), properties.deviceName);
    return status;
}

inline Bytes snapshot(VkDevice device, VkPipelineCache cache, bool allowHeader = false) {
    size_t count = 0;
    if (vkGetPipelineCacheData(device, cache, &count, nullptr) != VK_SUCCESS ||
        count < sizeof(VkPipelineCacheHeaderVersionOne) ||
        (!allowHeader && count == sizeof(VkPipelineCacheHeaderVersionOne)) || count > maxBytes) return {};
    try {
        Bytes data(count);
        if (vkGetPipelineCacheData(device, cache, &count, data.data()) != VK_SUCCESS) return {};
        data.resize(count);
        return data;
    } catch (...) { return {}; }
}

inline void save(const std::string &file, const VkPhysicalDeviceProperties &properties, const Bytes &data) noexcept {
    if (file.empty() || !compatible(data, properties)) return;
    try {
        std::error_code error;
        std::filesystem::create_directories(std::filesystem::path(file).parent_path(), error);
        if (error) return;
        std::string temporary = file + ".XXXXXX";
        int fd = ::mkostemp(temporary.data(), O_CLOEXEC);
        if (fd < 0) return;
        size_t offset = 0;
        while (offset < data.size()) {
            ssize_t count = ::write(fd, data.data() + offset, data.size() - offset);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) break;
            offset += size_t(count);
        }
        bool okay = ::close(fd) == 0 && offset == data.size();
        if (!okay || ::rename(temporary.c_str(), file.c_str()) != 0) ::unlink(temporary.c_str());
        else if (std::getenv("MINE_TRACE_GPU_UI"))
            std::fprintf(stderr, "mine: stored %zu bytes of Vulkan pipeline cache for %s\n", data.size(), properties.deviceName);
    } catch (...) {
        // A cache I/O failure must never affect rendering or device teardown.
    }
}
} // namespace mine_pipeline_cache
