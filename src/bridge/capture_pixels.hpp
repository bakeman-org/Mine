// SPDX-License-Identifier: MIT
#pragma once

#include <bit>
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace mine {
inline void copyOpaqueBgraRow(uint8_t *__restrict output, const uint8_t *__restrict input, size_t bytes) {
    constexpr uint32_t alpha = std::endian::native==std::endian::little ? 0xff000000u : 0xffu;
    for (size_t x=0; x<bytes; x+=sizeof(uint32_t)) {
        uint32_t pixel;
        std::memcpy(&pixel,input+x,sizeof(pixel));
        pixel|=alpha;
        std::memcpy(output+x,&pixel,sizeof(pixel));
    }
}

}
