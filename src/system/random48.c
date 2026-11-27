/* SPDX-License-Identifier: MIT */
#include <stdint.h>
#include <stdlib.h>

static unsigned int rand_state = 1;

void srand(unsigned int seed) {
    __atomic_store_n(&rand_state, seed, __ATOMIC_RELAXED);
}

int rand(void) {
    unsigned int last = __atomic_load_n(&rand_state, __ATOMIC_RELAXED);
    unsigned int next;
    do {
        // Darwin's Park-Miller sequence uses a substitute seed for zero.
        uint64_t seed = last ? last : 123459876;
        next = (seed * 16807) % RAND_MAX;
    } while (!__atomic_compare_exchange_n(&rand_state, &last, next, 0,
                                          __ATOMIC_RELAXED, __ATOMIC_RELAXED));
    return (int)next;
}

// The caller owns the three little-endian 16-bit limbs of the 48-bit state.
static uint64_t advance(unsigned short state[3]) {
    uint64_t value = (uint64_t)state[0] | ((uint64_t)state[1] << 16) |
                     ((uint64_t)state[2] << 32);
    value = (value * UINT64_C(0x5deece66d) + 11) & UINT64_C(0xffffffffffff);
    state[0] = (unsigned short)value;
    state[1] = (unsigned short)(value >> 16);
    state[2] = (unsigned short)(value >> 32);
    return value;
}

long nrand48(unsigned short state[3]) {
    return (long)(advance(state) >> 17);
}
long jrand48(unsigned short state[3]) {
    return (int32_t)(advance(state) >> 16);
}
double erand48(unsigned short state[3]) {
    return (double)advance(state) * 0x1p-48;
}
