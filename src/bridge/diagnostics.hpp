// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <string>
namespace mine {
void log_guest_message(int level, const char *facility, const char *message, const char *program);
[[noreturn]] void abort_guest_with_reason(uint32_t space, uint64_t code, const char *message, uint64_t flags);
uintptr_t diagnostics_symbol(const std::string &name);
}
