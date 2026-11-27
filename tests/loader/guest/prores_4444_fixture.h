// SPDX-License-Identifier: MIT
#pragma once
#import <CoreVideo/CoreVideo.h>

static unsigned packedColor(unsigned plane, unsigned frame, unsigned x, unsigned y) {
    const unsigned base[] = {1400, 1600, 2800};
    if (frame == 0)
        return base[plane] + ((x / 8 + 3 * (y / 8) + plane) & 3);
    if (frame == 1) {
        unsigned residue = ((plane == 1 ? y : x) & 7) >= 4 ? 3 : 0;
        return base[plane] + (plane == 2 ? 3 - residue : residue);
    }
    if (frame == 2) {
        const unsigned high[] = {3760, 3840, 3840};
        return ((x / 8 + y / 8 + plane) & 1) ? high[plane] : 256;
    }
    const unsigned offset[] = {356, 480, 520};
    const unsigned period[] = {3100, 2960, 2860};
    return offset[plane] + ((31 + 12 * plane) * x + (47 - 7 * plane) * y + 13) % period[plane];
}

static void fillProRes4444Source(CVPixelBufferRef image, unsigned frame, BOOL packed, unsigned width, unsigned height) {
    uint8_t *base = CVPixelBufferGetBaseAddress(image);
    size_t stride = CVPixelBufferGetBytesPerRow(image);
    for (unsigned y = 0; y < height; ++y) {
        uint8_t *row = base + y * stride;
        for (unsigned x = 0; x < width; ++x) {
            if (packed) {
                uint16_t *pixel = (uint16_t *)row + 4 * x;
                unsigned alphaX = frame == 3 ? x : x / 8;
                unsigned alphaY = frame == 3 ? y : y / 8;
                pixel[0] = (uint16_t)(257 * alphaX + 997 * alphaY + 4999 * frame);
                for (unsigned plane = 0; plane < 3; ++plane)
                    pixel[plane + 1] = packedColor(plane, frame, x, y) << 4;
            } else {
                uint8_t *pixel = row + 4 * x;
                pixel[0] = (uint8_t)(2 * x + 3 * y);
                pixel[1] = (uint8_t)(x + 5 * y + frame);
                pixel[2] = (uint8_t)(7 * x + y + 2 * frame);
                pixel[3] = (uint8_t)(7 * x + 11 * y + 29 * frame);
            }
        }
    }
}
