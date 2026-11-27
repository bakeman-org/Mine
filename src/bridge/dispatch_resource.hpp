// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <string>
namespace mine {
int dispatch_resource_open(unsigned, uintptr_t);
uint32_t dispatch_resource_read(int);
int dispatch_resource_close(int);
uintptr_t dispatch_resource_symbol(const std::string &);
}
