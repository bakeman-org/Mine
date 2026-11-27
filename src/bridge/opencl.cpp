// SPDX-License-Identifier: MIT
#include "../../sdk/include/OpenCL/opencl.h"

#include <algorithm>
#include <dlfcn.h>
#include <new>
#include <string>
#include <vector>

namespace mine {
namespace {
struct ICD {
    decltype(&::clGetPlatformIDs) platformIDs = nullptr;
    decltype(&::clGetPlatformInfo) platformInfo = nullptr;
    decltype(&::clGetDeviceIDs) deviceIDs = nullptr;
    decltype(&::clGetDeviceInfo) deviceInfo = nullptr;
};

const ICD &loader() {
    static const ICD engine = [] {
        void *library = dlopen("libOpenCL.so.1", RTLD_LOCAL | RTLD_NOW);
        if (!library) return ICD{};
        ICD entries{
            reinterpret_cast<decltype(ICD::platformIDs)>(dlsym(library, "clGetPlatformIDs")),
            reinterpret_cast<decltype(ICD::platformInfo)>(dlsym(library, "clGetPlatformInfo")),
            reinterpret_cast<decltype(ICD::deviceIDs)>(dlsym(library, "clGetDeviceIDs")),
            reinterpret_cast<decltype(ICD::deviceInfo)>(dlsym(library, "clGetDeviceInfo"))
        };
        if (entries.platformIDs && entries.platformInfo && entries.deviceIDs && entries.deviceInfo)
            return entries; // Native opaque handles remain valid for the process lifetime.
        dlclose(library);
        return ICD{};
    }();
    return engine;
}

cl_int host_clGetPlatformIDs(cl_uint count, cl_platform_id *platforms, cl_uint *total) {
    if ((platforms && !count) || (!platforms && !total)) return CL_INVALID_VALUE;
    const auto &icd = loader();
    cl_int status = icd.platformIDs ? icd.platformIDs(count, platforms, total) : CL_PLATFORM_NOT_FOUND_KHR;
    if (status == CL_PLATFORM_NOT_FOUND_KHR && total) *total = 0;
    return status;
}

cl_int readPlatforms(std::vector<cl_platform_id> &platforms) {
    cl_uint count = 0;
    const auto status = host_clGetPlatformIDs(0, nullptr, &count);
    if (status != CL_SUCCESS) return status;
    if (!count) return CL_PLATFORM_NOT_FOUND_KHR;
    platforms.resize(count);
    return host_clGetPlatformIDs(count, platforms.data(), nullptr);
}

bool hasPlatform(const std::vector<cl_platform_id> &platforms, cl_platform_id platform) {
    return std::find(platforms.begin(), platforms.end(), platform) != platforms.end();
}

cl_int host_clGetPlatformInfo(cl_platform_id platform, cl_platform_info property, size_t size,
                             void *value, size_t *actual) {
    try {
        std::vector<cl_platform_id> platforms;
        const auto status = readPlatforms(platforms);
        if (status == CL_PLATFORM_NOT_FOUND_KHR) return CL_INVALID_PLATFORM;
        if (status != CL_SUCCESS) return status;
        if (!hasPlatform(platforms, platform)) return CL_INVALID_PLATFORM;
        return loader().platformInfo(platform, property, size, value, actual);
    } catch (const std::bad_alloc &) {
        return CL_OUT_OF_HOST_MEMORY;
    }
}

cl_int host_clGetDeviceIDs(cl_platform_id platform, cl_device_type type, cl_uint count,
                          cl_device_id *devices, cl_uint *total) {
    if ((devices && !count) || (!devices && !total)) return CL_INVALID_VALUE;
    constexpr cl_device_type bits = CL_DEVICE_TYPE_DEFAULT | CL_DEVICE_TYPE_CPU | CL_DEVICE_TYPE_GPU |
                                   CL_DEVICE_TYPE_ACCELERATOR | CL_DEVICE_TYPE_CUSTOM;
    if (!type || (type != CL_DEVICE_TYPE_ALL && (type & ~bits))) return CL_INVALID_DEVICE_TYPE;
    try {
        std::vector<cl_platform_id> platforms;
        const auto status = readPlatforms(platforms);
        if (status == CL_PLATFORM_NOT_FOUND_KHR) {
            if (platform) return CL_INVALID_PLATFORM;
            if (total) *total = 0;
            return CL_DEVICE_NOT_FOUND;
        }
        if (status != CL_SUCCESS) return status;
        const auto &icd = loader();
        if (platform) {
            if (!hasPlatform(platforms, platform)) return CL_INVALID_PLATFORM;
            const auto result = icd.deviceIDs(platform, type, count, devices, total);
            if (result == CL_DEVICE_NOT_FOUND && total) *total = 0;
            return result;
        }
        // NULL is implementation-defined. Choose the first real platform
        // supplying the requested type, without merging incompatible handles.
        for (cl_platform_id candidate : platforms) {
            const auto result = icd.deviceIDs(candidate, type, count, devices, total);
            if (result != CL_DEVICE_NOT_FOUND) return result;
        }
        if (total) *total = 0;
        return CL_DEVICE_NOT_FOUND;
    } catch (const std::bad_alloc &) {
        return CL_OUT_OF_HOST_MEMORY;
    }
}

cl_int host_clGetDeviceInfo(cl_device_id device, cl_device_info property, size_t size,
                           void *value, size_t *actual) {
    if (!device) return CL_INVALID_DEVICE;
    try {
        std::vector<cl_platform_id> platforms;
        const auto status = readPlatforms(platforms);
        if (status == CL_PLATFORM_NOT_FOUND_KHR) return CL_INVALID_DEVICE;
        if (status != CL_SUCCESS) return status;
        const auto &icd = loader();
        for (cl_platform_id platform : platforms) {
            cl_uint count = 0;
            auto result = icd.deviceIDs(platform, CL_DEVICE_TYPE_ALL, 0, nullptr, &count);
            if (result == CL_DEVICE_NOT_FOUND || (result == CL_SUCCESS && !count)) continue;
            if (result != CL_SUCCESS) return result;
            std::vector<cl_device_id> devices(count);
            result = icd.deviceIDs(platform, CL_DEVICE_TYPE_ALL, count, devices.data(), nullptr);
            if (result != CL_SUCCESS) return result;
            if (std::find(devices.begin(), devices.end(), device) != devices.end())
                return icd.deviceInfo(device, property, size, value, actual);
        }
        return CL_INVALID_DEVICE;
    } catch (const std::bad_alloc &) {
        return CL_OUT_OF_HOST_MEMORY;
    }
}
} // namespace

uintptr_t opencl_symbol(const std::string &name) {
#define MINE_OPENCL_EXPORT(symbol) \
    if (name == "_mine_host_opencl_" #symbol) return reinterpret_cast<uintptr_t>(&host_##symbol);
#include "../../sdk/include/mine/opencl_exports.inc"
#undef MINE_OPENCL_EXPORT
    return 0;
}
} // namespace mine
