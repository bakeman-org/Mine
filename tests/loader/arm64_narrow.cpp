// SPDX-License-Identifier: MIT
#include "../../src/arm64/cpu.hpp"
#include <algorithm>
#include <bit>
#include <cstdio>
#include <cstring>

using namespace mine::arm64;

static bool checkPackedInteger() {
    const Operation forms[] = {
        {Opcode::VectorCompare, 0x2e203400, false},         // CMHI
        {Opcode::VectorCompare, 0x2e203c00, false},         // CMHS
        {Opcode::VectorHalving, 0x0e200400, false},         // SHADD
        {Opcode::VectorHalving, 0x2e200400, false},         // UHADD
        {Opcode::VectorHalving, 0x0e201400, false},         // SRHADD
        {Opcode::VectorHalving, 0x2e201400, false},         // URHADD
        {Opcode::VectorHalving, 0x0e202400, false},         // SHSUB
        {Opcode::VectorHalving, 0x2e202400, false},         // UHSUB
        {Opcode::VectorSaturatingAdd, 0x0e200c00, false},   // SQADD
        {Opcode::VectorSaturatingAdd, 0x2e200c00, false},   // UQADD
        {Opcode::VectorSaturatingAdd, 0x0e202c00, false},   // SQSUB
        {Opcode::VectorSaturatingAdd, 0x2e202c00, false},   // UQSUB
    };
    NativeCodeCache cache;
    unsigned checks = 0;
    for (const auto &form : forms) {
        const bool compare = form.opcode == Opcode::VectorCompare;
        const bool saturating = form.opcode == Opcode::VectorSaturatingAdd;
        const bool sign = !(form.word & (1u << 29));
        for (unsigned size = 0; size < (compare ? 3u : 2u); ++size)
        for (unsigned width = 0; width < (saturating ? 3u : 2u); ++width)
        for (unsigned alias = 0; alias < 4; ++alias) {
            const unsigned left = 31, right = alias == 3 ? left : 17;
            const unsigned dest = alias == 1 ? left : alias == 2 ? right : 4;
            const unsigned bits = 8u << size;
            const uint64_t modulus = uint64_t{1} << bits, mask = modulus - 1, signBit = modulus / 2;
            const unsigned total = width == 2 ? bits : width ? 128 : 64;
            const uint32_t word = form.word | (size << 22) | (right << 16) | (left << 5) | dest |
                                  (width ? 1u << 30 : 0) | (width == 2 ? 1u << 28 : 0);
            const Operation ops[] = {{form.opcode, word, false}, {Opcode::Branch, 0x14000001, true}};
            auto native = NativeBlock::compile(cache, 0x1000, ops);
            if (!native) {
                std::fprintf(stderr, "packed integer not compiled: %08x\n", word);
                return false;
            }
            const uint64_t values[] = {0, 1, 2, signBit - 2, signBit - 1, signBit,
                                       signBit + 1, mask - 1, mask, 0x12345678 & mask};
            constexpr unsigned count = std::size(values);
            for (unsigned pair = 0; pair < count * count; ++pair) {
                State state{};
                state.pc = 0x1000;
                state.nzcv = 0xa0000000;
                state.fpsr = pair & 1 ? 0x08000010 : 0x10;
                for (unsigned at = 0; at < 128; at += bits) {
                    const unsigned lane = at / bits;
                    state.v[left][at / 64] |= values[(pair / count + lane) % count] << (at % 64);
                    if (left != right)
                        state.v[right][at / 64] |= values[(pair % count + 3 * lane) % count] << (at % 64);
                }
                State expected = state;
                expected.v[dest] = {};
                const auto element = [&](unsigned reg, unsigned at) {
                    const uint64_t raw = (state.v[reg][at / 64] >> (at % 64)) & mask;
                    return sign && (raw & signBit) ? int64_t(raw) - int64_t(modulus) : int64_t(raw);
                };
                for (unsigned at = 0; at < total; at += bits) {
                    const auto a = element(left, at), b = element(right, at);
                    int64_t result = (word & (1u << 13)) ? a - b : a + b;
                    if (compare) result = (word & (1u << 11) ? a >= b : a > b) ? mask : 0;
                    else if (saturating) {
                        const auto clipped = std::clamp(result, sign ? -int64_t(signBit) : 0,
                                                        int64_t(sign ? signBit - 1 : mask));
                        if (clipped != result) expected.fpsr |= 1u << 27;
                        result = clipped;
                    } else {
                        result = (result + bool(word & (1u << 12))) >> 1;
                    }
                    expected.v[dest][at / 64] |= (uint64_t(result) & mask) << (at % 64);
                }
                if (!native(state, DataRanges{}) || state.v != expected.v || state.x != expected.x ||
                    state.fpsr != expected.fpsr || state.nzcv != expected.nzcv || state.pc != 0x1008) {
                    std::fprintf(stderr, "packed integer mismatch word=%08x pair=%u\n", word, pair);
                    return false;
                }
                ++checks;
            }
        }
    }
    std::printf("arm64 packed integer: %u independent compare, halving and saturation checks passed\n", checks);
    return true;
}

static bool checkSaturatingPack() {
    constexpr uint32_t opcodes[] = {0x0e214800, 0x2e212800, 0x2e214800}; // SQXTN, SQXTUN, UQXTN
    constexpr uint64_t pc = 0x1000;
    NativeCodeCache cache;
    unsigned checks = 0;
    for (unsigned size = 0; size < 3; ++size) {
        const unsigned bits = 8u << size, sourceBits = bits * 2;
        const uint64_t sourceMask = sourceBits == 64 ? UINT64_MAX : (uint64_t{1} << sourceBits) - 1;
        for (unsigned kind = 0; kind < std::size(opcodes); ++kind)
        for (unsigned form = 0; form < 3; ++form)
        for (bool alias : {false, true}) {
            const bool scalar = form == 2, upper = form == 1;
            const unsigned source = 31, dest = alias ? source : 7;
            const uint32_t word = opcodes[kind] | (size << 22) | (source << 5) | dest |
                                  (form ? 1u << 30 : 0) | (scalar ? 1u << 28 : 0);
            const Operation ops[] = {{Opcode::VectorSaturatingNarrow, word, false},
                                     {Opcode::Branch, 0x14000001, true}};
            auto native = NativeBlock::compile(cache, pc, ops);
            if (!native) {
                if (!__builtin_cpu_supports("sse4.1") &&
                    ((size == 0 && kind == 2) || (size == 1 && kind != 0))) continue;
                std::fprintf(stderr, "saturating pack not compiled: %08x\n", word);
                return false;
            }
            const __int128 minimum = kind == 0 ? -(__int128{1} << (bits - 1)) : 0;
            const __int128 maximum = (__int128{1} << (kind == 0 ? bits - 1 : bits)) - 1;
            const __int128 inputs[] = {0, 1, minimum - 1, minimum, minimum + 1,
                                       maximum - 1, maximum, maximum + 1,
                                       -(__int128{1} << (sourceBits - 1)),
                                       (__int128{1} << (sourceBits - 1)) - 1,
                                       (__int128{1} << sourceBits) - 1};
            for (unsigned trial = 0; trial < std::size(inputs); ++trial) {
                State state{};
                state.pc = pc;
                state.nzcv = 0xa0000000;
                state.fpsr = trial & 1 ? 0x08000010 : 0x10;
                state.v[dest] = {0x8912a3bcde450746, 0x3a9d8db0b884a281};
                state.v[source] = {};
                // Inactive scalar lanes deliberately saturate in trial 0.
                for (unsigned i = 0; i < 128 / sourceBits; ++i) {
                    const __int128 value = scalar && trial == 0 && i ? maximum + 1
                                                                    : inputs[(trial + i) % std::size(inputs)];
                    const uint64_t input = uint64_t(value) & sourceMask;
                    state.v[source][i * sourceBits / 64] |= input << (i * sourceBits % 64);
                }
                State expected = state;
                uint64_t packed = 0;
                for (unsigned i = 0; i < (scalar ? 1u : 64 / bits); ++i) {
                    const uint64_t raw = (state.v[source][i * sourceBits / 64] >>
                                          (i * sourceBits % 64)) & sourceMask;
                    __int128 input = raw;
                    if (kind != 2 && (raw >> (sourceBits - 1))) input -= __int128{1} << sourceBits;
                    const auto clipped = std::clamp(input, minimum, maximum);
                    if (clipped != input) expected.fpsr |= 1u << 27;
                    packed |= (uint64_t(clipped) & ((uint64_t{1} << bits) - 1)) << (i * bits);
                }
                if (upper) expected.v[dest][1] = packed;
                else expected.v[dest] = {packed, 0};
                if (!native(state, DataRanges{}) || state.v != expected.v || state.x != expected.x ||
                    state.fpsr != expected.fpsr || state.nzcv != expected.nzcv || state.pc != pc + 8) {
                    std::fprintf(stderr, "saturating pack mismatch word=%08x trial=%u\n", word, trial);
                    return false;
                }
                ++checks;
            }
        }
    }
    std::printf("arm64 saturating pack: %u independent scalar/vector and sticky QC checks passed\n", checks);
    return true;
}

static bool checkPermutations() {
    NativeCodeCache cache;
    unsigned checks = 0;
    for (bool wide : {false, true}) for (unsigned size = 0; size < (wide ? 4u : 3u); ++size)
    for (bool transpose : {false, true}) for (unsigned variant : {0u, 1u})
    for (unsigned alias = 0; alias < 4; ++alias) {
        const unsigned left = 15, right = alias == 3 ? left : 31;
        const unsigned dest = alias == 2 ? right : alias ? left : 7;
        const uint32_t word = 0x0e000800 | (unsigned(wide) << 30) | (size << 22) |
                              (right << 16) | (variant << 14) | ((transpose ? 2u : 1u) << 12) |
                              (left << 5) | dest;
        const Operation ops[] = {{Opcode::VectorPermute, word, false},
                                 {Opcode::Branch, 0x14000001, true}};
        auto native = NativeBlock::compile(cache, 0x1000, ops);
        if (!native) {
            std::fprintf(stderr, "permutation not compiled: %08x\n", word);
            return false;
        }
        const unsigned laneBytes = 1u << size;
        const unsigned count = (wide ? 16u : 8u) / laneBytes;
        for (unsigned seed = 0; seed < 32; ++seed) {
            State state{};
            state.pc = 0x1000;
            state.nzcv = 0xa0000000;
            state.fpsr = 0x08000010;
            auto *leftBytes = reinterpret_cast<uint8_t *>(state.v[left].data());
            auto *rightBytes = reinterpret_cast<uint8_t *>(state.v[right].data());
            for (unsigned i = 0; i < 16; ++i) {
                leftBytes[i] = uint8_t(23 * i + 7 * seed);
                if (right != left) rightBytes[i] = uint8_t(19 * i + 11 * seed + 35);
            }
            State expected = state;
            expected.pc = 0x1008;
            expected.v[dest] = {};
            auto *result = reinterpret_cast<uint8_t *>(expected.v[dest].data());
            for (unsigned i = 0; i < count / 2; ++i) {
                const auto offset = (2 * i + variant) * laneBytes;
                const unsigned fromLeft = transpose ? 2 * i : i;
                const unsigned fromRight = transpose ? 2 * i + 1 : count / 2 + i;
                std::memcpy(result + fromLeft * laneBytes, leftBytes + offset, laneBytes);
                std::memcpy(result + fromRight * laneBytes, rightBytes + offset, laneBytes);
            }
            if (!native(state, DataRanges{}) || state.v != expected.v || state.x != expected.x ||
                state.fpsr != expected.fpsr || state.nzcv != expected.nzcv || state.pc != expected.pc) {
                std::fprintf(stderr, "permutation mismatch word=%08x seed=%u\n", word, seed);
                return false;
            }
            ++checks;
        }
    }
    std::printf("arm64 permutations: %u independent lane and alias checks passed\n", checks);
    return true;
}

static bool checkBytePopulationCount() {
    constexpr uint64_t pc = 0x1000;
    constexpr unsigned source = 31;
    NativeCodeCache cache;
    unsigned checks = 0;
    for (bool wide : {false, true}) for (bool alias : {false, true}) {
        const unsigned destination = alias ? source : 7;
        const uint32_t word = 0x0e205800u | (unsigned(wide) << 30) | (source << 5) | destination;
        const Operation operations[] = {{Opcode::VectorCountBits, word, false},
                                        {Opcode::Branch, 0x14000001, true}};
        auto native = NativeBlock::compile(cache, pc, operations);
        if (!native) {
            std::fprintf(stderr, "byte population count not compiled: %08x\n", word);
            return false;
        }
        for (unsigned seed = 0; seed < 256; ++seed) {
            using Bytes = std::array<uint8_t, 16>;
            using Vector = std::array<uint64_t, 2>;
            Bytes input{}, counts{};
            for (unsigned lane = 0; lane < input.size(); ++lane) {
                input[lane] = uint8_t(seed + 37 * lane);
                if (wide || lane < 8)
                    for (unsigned bit = 0; bit < 8; ++bit)
                        counts[lane] += (input[lane] >> bit) & 1u;
            }
            State state{};
            state.pc = pc;
            state.x[0] = 0x12abcdefu;
            state.nzcv = 0xb0000000u;
            state.fpcr = 0x800000u;
            state.fpsr = 0x08000010u;
            state.v[destination] = {UINT64_MAX, UINT64_MAX};
            state.v[source] = std::bit_cast<Vector>(input);
            State expected = state;
            expected.v[destination] = std::bit_cast<Vector>(counts);
            if (!native(state, DataRanges{}) || state.v != expected.v || state.x != expected.x ||
                state.nzcv != expected.nzcv || state.fpcr != expected.fpcr || state.fpsr != expected.fpsr ||
                state.pc != pc + 8) {
                std::fprintf(stderr, "byte population count mismatch word=%08x seed=%u\n", word, seed);
                return false;
            }
            ++checks;
        }
    }
    std::printf("arm64 byte population count: %u independent width/alias checks passed\n", checks);
    return true;
}

template<class Bits> static Bits roundedScalarBits(Bits input, unsigned mode) {
    constexpr unsigned fraction = sizeof(Bits) == 8 ? 52 : 23;
    constexpr int bias = sizeof(Bits) == 8 ? 1023 : 127;
    constexpr Bits sign = Bits{1} << (sizeof(Bits) * 8 - 1);
    constexpr Bits infinity = Bits(2 * bias + 1) << fraction;
    const Bits magnitude = input & ~sign;
    if (magnitude >= infinity)
        return magnitude == infinity ? input : input | (Bits{1} << (fraction - 1));
    const int power = int(magnitude >> fraction) - bias;
    if (!magnitude || power >= int(fraction)) return input;
    const bool roundUp = (mode == 1 && !(input & sign)) || (mode == 2 && (input & sign));
    const Bits one = Bits(bias) << fraction;
    if (power < 0) {
        const Bits half = Bits(bias - 1) << fraction;
        return (input & sign) | ((roundUp || (mode == 0 && magnitude > half)) ? one : Bits{0});
    }
    const Bits unit = Bits{1} << (fraction - power);
    const Bits remainder = magnitude & (unit - 1);
    if (!remainder) return input;
    const bool toNearest = mode == 0 &&
        (remainder > unit / 2 || (remainder == unit / 2 && (magnitude & unit)));
    return (input - remainder) + ((roundUp || toNearest) ? unit : Bits{0});
}

template<class Bits> static bool checkScalarRounding(NativeCodeCache &cache, unsigned &checks) {
    constexpr bool wide = sizeof(Bits) == 8;
    constexpr unsigned fraction = wide ? 52 : 23;
    constexpr unsigned bias = wide ? 1023 : 127;
    constexpr Bits sign = Bits{1} << (sizeof(Bits) * 8 - 1);
    constexpr Bits half = Bits(bias - 1) << fraction, one = Bits(bias) << fraction;
    constexpr Bits infinity = Bits(2 * bias + 1) << fraction;
    constexpr Bits exact = Bits(bias + fraction) << fraction;
    const Bits boundaries[] = {0, 1, (Bits{1} << fraction) - 1, Bits{1} << fraction,
                               half - 1, half, half + 1, one - 1, one, one + 1,
                               one + (Bits{1} << (fraction - 1)),
                               one + (Bits{1} << fraction) + (Bits{1} << (fraction - 2)),
                               exact - 1, exact, exact + 1, infinity - 1, infinity,
                               infinity + 5, infinity + (Bits{1} << (fraction - 1)) + 5};
    constexpr uint64_t pc = 0x1000;
    constexpr unsigned source = 31;
    for (unsigned mode = 0; mode < 4; ++mode) for (const unsigned destination : {3u, source}) {
        const uint32_t word = 0x1e204000u | (unsigned(wide) << 22) | ((8 + mode) << 15) |
                              (source << 5) | destination;
        const Operation operations[] = {{Opcode::FloatingUnary, word, false},
                                        {Opcode::Branch, 0x14000001, true}};
        auto native = NativeBlock::compile(cache, pc, operations);
        if (!native) {
            std::fprintf(stderr, "scalar rounding not compiled: %08x\n", word);
            return false;
        }
        uint64_t random = 0x4d56e6d60ad28543ull;
        for (unsigned trial = 0; trial < 2048; ++trial) {
            random ^= random << 13;
            random ^= random >> 7;
            random ^= random << 17;
            const Bits input = trial < 2 * std::size(boundaries)
                                   ? boundaries[trial / 2] | (trial & 1 ? sign : Bits{0})
                                   : Bits(random);
            State state{};
            state.pc = pc;
            state.x[0] = 0x12abcdefu;
            state.nzcv = 0xb0000000u;
            state.fpcr = (trial & 3) << 22;
            state.fpsr = 0x08000001u;
            state.v[destination] = {UINT64_MAX, UINT64_MAX};
            state.v[source] = {uint64_t(input) | (wide ? 0 : 0x7890abcd00000000ull), UINT64_MAX};
            State expected = state;
            expected.v[destination] = {roundedScalarBits(input, mode), 0};
            if (!native(state, DataRanges{}) || state.v != expected.v || state.x != expected.x ||
                state.nzcv != expected.nzcv || state.fpcr != expected.fpcr || state.fpsr != expected.fpsr || state.pc != pc + 8) {
                std::fprintf(stderr, "scalar rounding mismatch word=%08x input=%016llx\n", word, (unsigned long long)input);
                return false;
            }
            ++checks;
        }
    }
    return true;
}

static bool checkScalarRounding() {
    if (!__builtin_cpu_supports("sse4.1")) return true;
    NativeCodeCache cache;
    unsigned checks = 0;
    if (!checkScalarRounding<uint32_t>(cache, checks) || !checkScalarRounding<uint64_t>(cache, checks)) return false;
    std::printf("arm64 scalar rounding: %u independent precision, rounding mode and alias checks passed\n", checks);
    return true;
}

int main() {
    // An independent wide-integer oracle covers rounding overflow, saturation,
    // sticky QC, both destination halves, and source/destination aliasing.
    const uint32_t encodings[] = {0x0f008400, 0x0f008c00, 0x0f009400, 0x0f009c00,
                                  0x2f009400, 0x2f009c00, 0x2f008400, 0x2f008c00};
    NativeCodeCache cache;
    unsigned checks = 0;
    uint64_t random = 0x9162a49fc7de305b;
    auto next = [&] {
        random ^= random << 13; random ^= random >> 7; random ^= random << 17;
        return random;
    };
    for (unsigned bits : {8u, 16u, 32u}) for (unsigned shift = 1; shift <= bits; ++shift)
    for (unsigned kind = 0; kind < std::size(encodings); ++kind)
    for (bool upper : {false, true}) for (bool alias : {false, true}) {
        const bool saturating = kind >= 2, signedSource = kind == 2 || kind == 3 || kind >= 6;
        const bool signedResult = kind == 2 || kind == 3, round = kind & 1;
        const unsigned source = 31, dest = alias ? source : 7, sourceBits = bits * 2;
        const uint32_t word = encodings[kind] | ((2 * bits - shift) << 16) |
                              (unsigned(upper) << 30) | (source << 5) | dest;
        const Operation ops[] = {{saturating ? Opcode::VectorSaturatingNarrowShift : Opcode::VectorNarrowShift, word, false},
                                 {Opcode::Hint, 0xd503201f, false},
                                 {Opcode::Branch, 0x14000001, true}};
        auto native = NativeBlock::compile(cache, 0x1000, ops);
        if (!native) {
            if (!__builtin_cpu_supports("sse4.1") &&
                (!signedSource || (bits == 16 && !signedResult))) continue;
            std::fprintf(stderr, "not compiled: %08x\n", word); return 1;
        }
        for (unsigned trial = 0; trial < 80; ++trial) {
            State state{};
            for (auto &r : state.x) r = next();
            for (auto &v : state.v) v = {next(), next()};
            // Include all-zero, all-one, sign-boundary and exact clamp edges.
            if (trial < 8) {
                const uint64_t boundary[] = {0, ~uint64_t{0}, uint64_t{1} << (sourceBits - 1),
                    (uint64_t{1} << (sourceBits - 1)) - 1,
                    ((uint64_t{1} << (signedResult ? bits - 1 : bits)) - 1) << shift,
                    uint64_t{1} << (bits + shift - 1), uint64_t{1} << (shift - 1),
                    uint64_t{1} << shift};
                const uint64_t lane = boundary[trial] & (sourceBits == 64 ? ~uint64_t{0} : (uint64_t{1} << sourceBits) - 1);
                uint64_t repeated = 0;
                for (unsigned offset = 0; offset < 64; offset += sourceBits) repeated |= lane << offset;
                state.v[source] = {repeated, repeated};
            }
            state.pc = 0x1000; state.nzcv = 0xa0000000;
            state.fpsr = trial & 1 ? 0x08000010 : 0x10;
            State expected = state;
            uint64_t result = 0;
            const auto *input = reinterpret_cast<const unsigned char *>(state.v[source].data());
            for (unsigned lane = 0; lane < 64 / bits; ++lane) {
                uint64_t raw = 0;
                std::memcpy(&raw, input + lane * sourceBits / 8, sourceBits / 8);
                __int128 value = raw;
                if (signedSource && (raw & (uint64_t{1} << (sourceBits - 1))))
                    value -= __int128{1} << sourceBits;
                if (round) value += __int128{1} << (shift - 1);
                value >>= shift;
                if (saturating) {
                    const __int128 minimum = signedResult ? -(__int128{1} << (bits - 1)) : 0;
                    const __int128 maximum = (__int128{1} << (signedResult ? bits - 1 : bits)) - 1;
                    const auto clipped = std::clamp(value, minimum, maximum);
                    if (clipped != value) expected.fpsr |= 1u << 27;
                    value = clipped;
                }
                result |= (uint64_t(value) & ((uint64_t{1} << bits) - 1)) << (lane * bits);
            }
            if (upper) expected.v[dest][1] = result;
            else expected.v[dest] = {result, 0};
            expected.pc = 0x100c;
            if (!native(state, DataRanges{}) || state.v != expected.v || state.x != expected.x ||
                state.fpsr != expected.fpsr || state.nzcv != expected.nzcv || state.pc != expected.pc) {
                std::fprintf(stderr, "narrow mismatch word=%08x trial=%u v=%016lx/%016lx expected=%016lx/%016lx fpsr=%x/%x\n",
                    word, trial, state.v[dest][0], state.v[dest][1], expected.v[dest][0], expected.v[dest][1],
                    state.fpsr, expected.fpsr);
                return 1;
            }
            ++checks;
        }
    }
    std::printf("arm64 narrow: %u independent vector/QC/alias checks passed\n", checks);
    return checkSaturatingPack() && checkPermutations() && checkPackedInteger() && checkBytePopulationCount() &&
           checkScalarRounding() ? 0 : 1;
}
