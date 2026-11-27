// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <vector>

namespace mine::msl {
struct Error : std::runtime_error {
    int code;
    Error(int status, const std::string &message) : runtime_error(message), code(status) {}
};
struct Token {
    std::string text;
    size_t line = 1, column = 1;
};
std::vector<Token> preprocess(const char *source, size_t length, uint32_t languageVersion);
}
