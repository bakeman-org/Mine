// SPDX-License-Identifier: MIT
// Match the native window renderer to the selected Metal hardware without
// changing the user's loader/driver environment or allocating a Vulkan device.
#pragma once
#include "decode_devices.hpp"
#include "metal_surface_interop.hpp"
#include "drm_adapter.hpp"
#include <mine_gfx.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace mine::egl_devices {
inline bool extension(const char *list,std::string_view name) {
    if(!list)return false;
    std::string_view names(list);
    while(!names.empty()) {
        auto end=names.find(' ');
        if(names.substr(0,end)==name)return true;
        if(end==std::string_view::npos)break;
        names.remove_prefix(end+1);
    }
    return false;
}
inline std::optional<std::string> physical(EGLDeviceEXT device) {
    auto query=reinterpret_cast<PFNEGLQUERYDEVICESTRINGEXTPROC>(eglGetProcAddress("eglQueryDeviceStringEXT"));
    if(!query)return {};
    const char *extensions=query(device,EGL_EXTENSIONS),*node=nullptr;
    if(extension(extensions,"EGL_EXT_device_drm_render_node"))node=query(device,EGL_DRM_RENDER_NODE_FILE_EXT);
    if(!node&&extension(extensions,"EGL_EXT_device_drm"))node=query(device,EGL_DRM_DEVICE_FILE_EXT);
    return node?decode_devices::physical_node(node):std::nullopt;
}
inline bool matches(EGLDeviceEXT device,const mine_gfx_adapter &adapter) {
    auto string=reinterpret_cast<PFNEGLQUERYDEVICESTRINGEXTPROC>(eglGetProcAddress("eglQueryDeviceStringEXT"));
    auto binary=reinterpret_cast<PFNEGLQUERYDEVICEBINARYEXTPROC>(eglGetProcAddress("eglQueryDeviceBinaryEXT"));
    if(string&&binary&&extension(string(device,EGL_EXTENSIONS),"EGL_EXT_device_persistent_id")) {
        std::array<uint8_t,16> uuid{};EGLint length=0;
        if(binary(device,EGL_DEVICE_UUID_EXT,uuid.size(),uuid.data(),&length)&&
           length==EGLint(uuid.size())&&!std::memcmp(uuid.data(),adapter.uuid,uuid.size()))return true;
    }
    // PCI BDF comes from the actual DRM character device's sysfs identity.
    // The existing Vulkan discovery maps that exact BDF to its registry ID;
    // vendor names, render-node numbering and enumeration order never match it.
    auto node=physical(device);return node&&registryForPhysical(*node)==adapter.registry_id;
}
inline bool displayMatches(EGLDisplay display,const mine_gfx_adapter &adapter) {
    auto query=reinterpret_cast<PFNEGLQUERYDISPLAYATTRIBEXTPROC>(eglGetProcAddress("eglQueryDisplayAttribEXT"));
    EGLAttrib device=0;
    return query&&query(display,EGL_DEVICE_EXT,&device)&&device&&
        matches(reinterpret_cast<EGLDeviceEXT>(device),adapter);
}
struct Display {EGLDisplay value=EGL_NO_DISPLAY;EGLint major=0,minor=0;};
inline Display initialize(EGLenum platform,void *native) {
    Display result;
    const bool trace=std::getenv("MINE_TRACE_GPU_UI")||std::getenv("MINE_TRACE_CGL")||std::getenv("MINE_TRACE_GPU_DEVICE");
    mine_gfx_adapter adapter{};
    const bool selected=metal_default_graphics_adapter(adapter);
    const char *reason=selected?"explicit-device-extension-unavailable":"no-compatible-Metal-adapter";
    if(selected&&platform!=EGL_PLATFORM_X11_EXT&&
       extension(eglQueryString(EGL_NO_DISPLAY,EGL_EXTENSIONS),"EGL_EXT_explicit_device")) {
        auto query=reinterpret_cast<PFNEGLQUERYDEVICESEXTPROC>(eglGetProcAddress("eglQueryDevicesEXT"));
        EGLint count=0;reason="matching-EGL-device-unavailable";
        if(query&&query(0,nullptr,&count)&&count>0) {
            try {
                std::vector<EGLDeviceEXT> devices(count);
                if(query(devices.size(),devices.data(),&count))for(EGLint i=0;i<count;i++) {
                    if(!matches(devices[i],adapter))continue;
                    const EGLAttrib attributes[]={EGL_DEVICE_EXT,reinterpret_cast<EGLAttrib>(devices[i]),EGL_NONE};
                    auto display=eglGetPlatformDisplay(platform,native,attributes);
                    if(display==EGL_NO_DISPLAY){reason="device-native-display-incompatible";continue;}
                    EGLint major=0,minor=0;
                    if(!eglInitialize(display,&major,&minor)){reason="explicit-device-initialize-failed";continue;}
                    if(!displayMatches(display,adapter)){reason="initialized-device-identity-mismatch";continue;}
                    if(trace)std::fprintf(stderr,"mine: EGL renderer selected Metal physical GPU registry=%llu vendor=0x%x platform=0x%x explicit-device=verified\n",
                        (unsigned long long)adapter.registry_id,adapter.vendor,unsigned(platform));
                    return {display,major,minor};
                }
            } catch(const std::bad_alloc &) {reason="device-enumeration-allocation-failed";}
        }
    }
    // Driver restrictions or unsupported native-display/device combinations
    // retain working presentation. Imports still enforce the actual DRM GPU
    // match and choose the existing explicit CPU fallback when necessary.
    result.value=platform==EGL_PLATFORM_X11_EXT
        ? eglGetDisplay(reinterpret_cast<EGLNativeDisplayType>(native))
        : eglGetPlatformDisplay(platform,native,nullptr);
    if(result.value==EGL_NO_DISPLAY||!eglInitialize(result.value,&result.major,&result.minor))result.value=EGL_NO_DISPLAY;
    if(trace)std::fprintf(stderr,"mine: EGL renderer uses driver default platform=0x%x reason=%s Metal-physical-GPU-match=%s\n",
        unsigned(platform),reason,selected&&result.value!=EGL_NO_DISPLAY&&displayMatches(result.value,adapter)?"verified":"unavailable");
    return result;
}
} // namespace mine::egl_devices
