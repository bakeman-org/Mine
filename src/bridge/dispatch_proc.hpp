// SPDX-License-Identifier: MIT
#pragma once
#include <string>
#include <cstdint>
namespace mine {
int dispatch_proc_open(uintptr_t, uint64_t);
int dispatch_proc_close(int);
uintptr_t dispatch_proc_symbol(const std::string &);
}
