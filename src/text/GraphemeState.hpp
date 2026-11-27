/* SPDX-License-Identifier: MIT */
#pragma once
#include "MineGraphemeProperties.hpp"
#include <algorithm>
#include <iterator>
namespace mine::text {
inline uint8_t property(uint32_t scalar) {
    if (scalar >= 0xac00 && scalar <= 0xd7a3)
        return (scalar - 0xac00) % 28 ? LVT : LV;
    auto it = std::lower_bound(std::begin(properties), std::end(properties), scalar,
                               [](const PropertyRange &r, uint32_t c) { return r.last < c; });
    return it != std::end(properties) && it->first <= scalar ? it->flags : 0;
}
struct GraphemeState {
    GraphemeClass prev = Other;
    unsigned regional = 0;
    uint8_t indic = 0;
    bool extended = false, joiningEmoji = false;
    bool boundary(uint8_t flags) const {
        auto current = GraphemeClass(flags & 15);
        if (prev == CR && current == LF)
            return false;
        if (prev == CR || prev == LF || prev == Control || current == CR || current == LF ||
            current == Control)
            return true;
        if (prev == L && (current == L || current == V || current == LV || current == LVT))
            return false;
        if ((prev == V || prev == LV) && (current == V || current == T))
            return false;
        if ((prev == T || prev == LVT) && current == T)
            return false;
        if (current == Extend || current == ZWJ || current == SpacingMark || prev == Prepend)
            return false;
        if (indic == 2 && (flags >> 5) == 1)
            return false;
        if (joiningEmoji && (flags & 16))
            return false;
        return current != Regional_Indicator || !(regional & 1);
    }
    void consume(uint8_t flags) {
        prev = GraphemeClass(flags & 15);
        regional = prev == Regional_Indicator ? regional + 1 : 0;
        joiningEmoji = prev == ZWJ && extended;
        extended = bool(flags & 16) || (prev == Extend && extended);
        switch (flags >> 5) {
        case 1:
            indic = 1;
            break;
        case 2:
            if (indic)
                indic = 2;
            break;
        case 3:
            break;
        default:
            indic = 0;
        }
    }
};
} // namespace mine::text
