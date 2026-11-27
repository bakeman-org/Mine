// SPDX-License-Identifier: MIT -- Native only; no FD, VA or FFmpeg type crosses Guest ABI.
#pragma once
#include <memory>
#include <cstdint>
#include <va/va_drmcommon.h>
#include "../../sdk/include/mine/decode_abi.h"
namespace mine {
struct DecodeSurface {
    VADRMPRIMESurfaceDescriptor descriptor{}; // borrowed fds; lifetime pins their owner
    uint32_t width=0,height=0;
    uint64_t serial=0;
    int acquireSyncFd=-1; // borrowed from the frame; dup before use, never waited on CPU
    std::shared_ptr<void> lifetime;
};
#ifdef MINE_HAVE_CGL_VIDEO
int decode_vulkan_surface(uintptr_t,std::shared_ptr<DecodeSurface> &out);
int decode_vulkan_dmabuf(uintptr_t,std::shared_ptr<DecodeSurface> &out);
#endif
int decode_surface(uintptr_t frame,std::shared_ptr<DecodeSurface> &out);
int decode_surface_status(const std::shared_ptr<DecodeSurface> &);
int decode_surface_map(const std::shared_ptr<DecodeSurface> &,mine_decode_image *);
uint64_t decode_cpu_maps();
void decode_transfer_statistics(uint64_t *,uint64_t *,uint64_t *,uint64_t *,uint64_t *);
void decode_surface_fail(const std::shared_ptr<DecodeSurface> &);
}
