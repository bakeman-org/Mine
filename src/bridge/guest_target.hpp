// SPDX-License-Identifier: MIT
#pragma once
#include <string>
#include <cstdint>
struct mine_guest_identity;
namespace mine {
void select_guest_target(const std::string&, uint32_t cpu = 0);
void select_guest_target_for_image(uint32_t minimum_os, const std::string &bundle_minimum = {},
                                   uint32_t cpu = 0);
const char *selected_guest_target();
int copy_guest_identity(mine_guest_identity *, uint32_t bytes);
uintptr_t guest_target_symbol(const std::string&);
}
