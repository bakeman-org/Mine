// SPDX-License-Identifier: MIT -- Native-only FFmpeg ownership, never Guest ABI.
#pragma once
#include <cstdint>
#include <string>
#include <vector>
struct AVFrame;
struct mine_asset_video_region;
struct mine_decode_image;
namespace mine {
std::vector<std::string> decode_encoder_devices();
int decode_composite_region(void **owner,uint32_t width,uint32_t height,const mine_asset_video_region *,mine_decode_image *);
void decode_composite_close(void *owner);
uint64_t decode_composite_count();
uint64_t decode_composite_direct();
// Returns a retained VAAPI or CUDA encoder input. Full Vulkan pictures can write into
// a same-device CUDA input using vulkanConversion. The caller frees the returned AVFrame.
int decode_reference_for_encode(uintptr_t handle,AVFrame **out,void **vulkanConversion=nullptr);
}
