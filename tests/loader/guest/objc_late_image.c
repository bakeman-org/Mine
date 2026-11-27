/* SPDX-License-Identifier: MIT */
#include <stdint.h>
#include <stdlib.h>
__attribute__((section("__DATA,__objc_imageinfo"), used)) static const uint32_t image_info[2] = {0,
                                                                                                 0};
__attribute__((section("__DATA,__mine_phase"), used)) static unsigned phase;
__attribute__((constructor)) static void initialize(void) {
    if (phase != 2)
        abort();
    phase = 3;
}
unsigned objc_late_value(void) {
    return phase;
}
