// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <filesystem>
#include <stdexcept>
#include <string>
#include <string_view>

namespace mine {
namespace fs = std::filesystem;
class Error : public std::runtime_error {
  public:
    std::string code, category;
    Error(std::string c, std::string message, std::string kind = "unsupported")
        : std::runtime_error(std::move(message)), code(std::move(c)), category(std::move(kind)) {}
};
[[noreturn]] inline void malformed(const std::string &message) {
    throw Error("invalid_macho", message, "input");
}
inline std::string json(std::string_view s) {
    static constexpr char hex[] = "0123456789abcdef";
    std::string out = "\"";
    for (size_t i = 0; i < s.size(); ++i) {
        unsigned char c = s[i];
        if (c == '\"' || c == '\\') {
            out += '\\';
            out += c;
        } else if (c < 32 || c == 127) {
            out += "\\u00";
            out += hex[c >> 4];
            out += hex[c & 15];
        } else if (c < 128)
            out += c;
        else {
            // Keep valid UTF-8 as Unicode, rather than turning every UTF-8
            // byte into a different Latin-1 character in paths and messages.
            unsigned length = c >= 0xc2 && c <= 0xdf ? 2 :
                              c >= 0xe0 && c <= 0xef ? 3 :
                              c >= 0xf0 && c <= 0xf4 ? 4 : 0;
            bool valid = length && length <= s.size() - i;
            for (unsigned j = 1; valid && j < length; ++j)
                valid = (static_cast<unsigned char>(s[i+j]) & 0xc0) == 0x80;
            if (valid && length >= 3) {
                unsigned char second = s[i+1];
                valid = !(c == 0xe0 && second < 0xa0) &&
                        !(c == 0xed && second >= 0xa0) &&
                        !(c == 0xf0 && second < 0x90) &&
                        !(c == 0xf4 && second >= 0x90);
            }
            if (valid) {
                out.append(s.substr(i, length));
                i += length - 1;
            } else {
                // Preserve the existing diagnostic representation of bytes
                // that are not a Unicode sequence; always emit valid JSON.
                out += "\\u00";
                out += hex[c >> 4];
                out += hex[c & 15];
            }
        }
    }
    return out + "\"";
}
inline std::string version(uint32_t v) {
    return std::to_string(v >> 16) + "." + std::to_string((v >> 8) & 255) + "." +
           std::to_string(v & 255);
}
} // namespace mine
