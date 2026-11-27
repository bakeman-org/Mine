// SPDX-License-Identifier: MIT -- Native-only Metal/video interop.
#pragma once
#include <cstddef>
#include <cstdint>
#include <memory>
#include <mine_gfx.h>
#include <mine_gfx_video.h>
#include <functional>
#include "../../sdk/include/mine/decode_abi.h"
namespace mine {
// Generic native external-video backing. Descriptor FDs remain owned by owner;
// registering a CV image and every imported texture retain that exact owner.
struct ExternalVideoFrame {
 mine_decode_image image{};
 uint32_t planeCount=0;
 mine_gfx_video_dma_buf planes[2]{};
 std::shared_ptr<void> owner;
 std::function<int(mine_decode_image *,bool)> mapCPU;
};
int decode_external_image(std::shared_ptr<ExternalVideoFrame>,mine_decode_image *);
std::shared_ptr<mine_gfx_device> metal_video_graphics_device();
int decode_metal_plane(uintptr_t frame,mine_gfx_device *,uint32_t plane,uint32_t width,uint32_t height,
                       mine_gfx_target **,char *,size_t,uint32_t *metalFormat=nullptr);
}
