// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>
namespace mine {
// Returns UTF-8 JSON byte length, or a negative Darwin errno. A short output
// buffer is left untouched so the caller can query then allocate exactly once.
long guest_markdown_parse(const char *input, size_t length, uint32_t options,
                          char *output, size_t capacity);
uintptr_t markdown_symbol(const std::string &symbol);
}
