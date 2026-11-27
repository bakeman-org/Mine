// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <memory>

struct mine_gfx_command;
struct mine_gfx_device;
struct mine_gfx_interop_info;
struct mine_gfx_adapter;

namespace mine {
// Aliases retain the process-local command and its packed color allocation.
std::shared_ptr<mine_gfx_command> metal_surface_command(uint64_t handle,
                                                        mine_gfx_interop_info *info=nullptr);
std::shared_ptr<mine_gfx_device> metal_encode_graphics_device(const uint8_t uuid[16]);
// Uses the same physical adapter preferences and fallback order as the guest's
// system-default MTLDevice. Enumeration only; it does not create a VkDevice.
bool metal_default_graphics_adapter(mine_gfx_adapter &);
uint64_t metal_preferred_registry_id();
}
