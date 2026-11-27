// SPDX-License-Identifier: MIT
#pragma once
#include <array>
#include <bit>
#include <cstdint>
#include <cstring>
#include <wmmintrin.h>

namespace mine::arm64 {
using AesVector = std::array<uint64_t, 2>;
namespace aes {
using Bytes = std::array<uint8_t, 16>;

constexpr uint8_t twice(uint8_t value) {
    return uint8_t((value << 1) ^ (0x1b & -int(value >> 7)));
}
constexpr uint8_t multiply(uint8_t a, uint8_t b) {
    uint8_t product = 0;
    for (unsigned i = 0; i < 8; ++i, b >>= 1) {
        product ^= a & -int(b & 1);
        a = twice(a);
    }
    return product;
}
inline uint8_t inverse(uint8_t value) {
    // x^254 in GF(2^8), including the S-box's zero case.
    uint8_t product = 1;
    for (unsigned i = 1; i <= 7; ++i) {
        value = multiply(value, value);
        product = multiply(product, value);
    }
    return product;
}
inline void mix(Bytes &bytes, bool inverseMix) {
    for (unsigned i = 0; i < 16; i += 4) {
        auto *p = bytes.data() + i;
        if (inverseMix) {
            uint8_t even = twice(twice(p[0] ^ p[2])), odd = twice(twice(p[1] ^ p[3]));
            p[0] ^= even; p[2] ^= even;
            p[1] ^= odd; p[3] ^= odd;
        }
        uint8_t first = p[0], sum = p[0] ^ p[1] ^ p[2] ^ p[3];
        for (unsigned j = 0; j < 3; ++j) p[j] ^= sum ^ twice(p[j] ^ p[j + 1]);
        p[3] ^= sum ^ twice(p[3] ^ first);
    }
}
inline AesVector software(unsigned op, AesVector state, AesVector operand) {
    Bytes result = std::bit_cast<Bytes>(operand);
    if (op >= 2) {
        mix(result, op == 3);
    } else {
        auto input = std::bit_cast<Bytes>(state);
        for (unsigned i = 0; i < 16; ++i) input[i] ^= result[i];
        for (unsigned i = 0; i < 16; ++i) {
            unsigned row = i & 3, col = i >> 2;
            uint8_t x = input[4 * ((op ? col - row : col + row) & 3) + row];
            if (op) result[i] = inverse(uint8_t(std::rotl(x, 1) ^ std::rotl(x, 3) ^ std::rotl(x, 6) ^ 5));
            else {
                x = inverse(x);
                result[i] = x ^ std::rotl(x, 1) ^ std::rotl(x, 2) ^ std::rotl(x, 3) ^ std::rotl(x, 4) ^ 0x63;
            }
        }
    }
    return std::bit_cast<AesVector>(result);
}

__attribute__((target("aes"))) inline AesVector hardware(unsigned op, AesVector state, AesVector operand) {
    __m128i value = std::bit_cast<__m128i>(operand);
    const auto zero = _mm_setzero_si128();
    if (op < 2) {
        value = _mm_xor_si128(value, std::bit_cast<__m128i>(state));
        value = op ? _mm_aesdeclast_si128(value, zero) : _mm_aesenclast_si128(value, zero);
    } else if (op == 2) {
        // Remove ShiftRows/SubBytes before AESENC, leaving only MixColumns.
        value = _mm_aesenc_si128(_mm_aesdeclast_si128(value, zero), zero);
    } else value = _mm_aesimc_si128(value);
    return std::bit_cast<AesVector>(value);
}
} // namespace aes
} // namespace mine::arm64
