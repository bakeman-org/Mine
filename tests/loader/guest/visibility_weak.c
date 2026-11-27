/* SPDX-License-Identifier: MIT */
__attribute__((weak)) int visibility_coalesced = VALUE;
__attribute__((weak)) int visibility_private = VALUE;
int visibility_weak(void) {
    return visibility_coalesced * 100 + visibility_private;
}
