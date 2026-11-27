/* SPDX-License-Identifier: MIT */
#include <stdlib.h>

#if defined(__arm64__)
#define mine_host_random_buf mine_host_arm64_random_buf
#endif
extern void mine_host_random_buf(void *, size_t);
void arc4random_stir(void) {
    /* Every read already obtains fresh kernel randomness. */
}
void arc4random_buf(void *out, size_t count) {
    mine_host_random_buf(out, count);
}
unsigned int arc4random(void) {
    unsigned int value;
    arc4random_buf(&value, sizeof(value));
    return value;
}
unsigned int arc4random_uniform(unsigned int upper) {
    if (upper < 2)
        return 0;
    unsigned int minimum = (0U - upper) % upper;
    unsigned int value;
    do {
        value = arc4random();
    } while (value < minimum);
    return value % upper;
}
