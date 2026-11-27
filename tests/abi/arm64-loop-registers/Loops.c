// SPDX-License-Identifier: MIT
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

extern uint64_t loop_registers(uint64_t count, uint64_t seed);
extern uint64_t loop_stack_flags(uint64_t count, uint64_t seed);
extern uint64_t loop_test_bit(uint64_t seed, uint64_t sum);
extern uint64_t loop_resident_ops(uint64_t count, uint64_t seed);
extern uint64_t loop_conditional_compare(uint64_t count, uint64_t seed);
extern uint64_t loop_ccmp_branch(uint64_t count);
extern uint64_t test_ccmn_branch(uint32_t enable, uint32_t operand);
extern void shift_lanes(uint64_t result[6]);
struct Node { struct Node *next; uint64_t value, result; };
extern uint64_t loop_memory(struct Node *start, uint64_t count);

int main(int argc, char **argv) {
    if (argc > 1) {
        uint64_t count = strtoull(argv[1], NULL, 10);
        if (!count) return 2;
        uint64_t begin = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        uint64_t result = loop_registers(count, UINT64_C(0x9abcdef012345678));
        uint64_t duration = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - begin;
        printf("result=%016llx kernel_ns=%llu\n", (unsigned long long)result,
               (unsigned long long)duration);
        return 0;
    }
    for (unsigned warmup = 0; warmup < 8; ++warmup) {
        uint64_t lanes[6];
        shift_lanes(lanes);
        if (lanes[0] != UINT64_C(0x0808080808080808) || lanes[1] != 0 ||
            lanes[2] != UINT64_C(0x4242424242424242) || lanes[3] != lanes[2] ||
            lanes[4] != UINT64_C(0x8484848484848484) || lanes[5] != 0) return 5;
    }
    const uint64_t counts[] = {1, 2, 3, 4, 5, 127, 128, 129, 255, 256, 257, 4097};
    const uint64_t seed = UINT64_C(0x9abcdef012345678);
    for (unsigned i = 0; i < sizeof(counts) / sizeof(counts[0]); ++i)
        printf("count=%llu registers=%016llx stack=%016llx\n",
               (unsigned long long)counts[i],
               (unsigned long long)loop_registers(counts[i], seed),
               (unsigned long long)loop_stack_flags(counts[i], seed));
    struct Node *nodes[19];
    for (unsigned i = 0; i < 19; ++i) {
        // Separate mappings exercise exact allocation boundaries and checked
        // memory fallbacks after the loop's registers have changed.
        nodes[i] = calloc(1, 4096);
        if (!nodes[i]) return 3;
        nodes[i]->value = i * 17 + 29;
    }
    for (unsigned i = 0; i < 19; ++i) nodes[i]->next = nodes[(i + 1) % 19];
    uint64_t sum = loop_memory(nodes[0], 4097), expected = 0;
    for (unsigned i = 0; i < 4097; ++i) expected += nodes[(i + 1) % 19]->value;
    if (sum != expected) return 4;
    printf("memory=%016llx", (unsigned long long)sum);
    for (unsigned i = 0; i < 19; ++i) {
        printf(" %016llx", (unsigned long long)nodes[i]->result);
        free(nodes[i]);
    }
    printf("\n");
    printf("test-bit=%016llx\n", (unsigned long long)loop_test_bit(1, seed));
    const uint64_t seeds[] = {0, 1, UINT64_MAX, UINT64_C(0x8000000000000000),
                              UINT64_C(0x7fffffffffffffff), seed};
    for (unsigned i = 0; i < sizeof(seeds) / sizeof(seeds[0]); ++i)
        for (unsigned j = 0; j < sizeof(counts) / sizeof(counts[0]); ++j)
            printf("resident seed=%016llx count=%llu result=%016llx\n",
                   (unsigned long long)seeds[i], (unsigned long long)counts[j],
                   (unsigned long long)loop_resident_ops(counts[j], seeds[i]));
    for (unsigned i = 0; i < sizeof(seeds) / sizeof(seeds[0]); ++i)
        for (unsigned j = 0; j < sizeof(counts) / sizeof(counts[0]); ++j)
            printf("conditional seed=%016llx count=%llu result=%016llx\n",
                   (unsigned long long)seeds[i], (unsigned long long)counts[j],
                   (unsigned long long)loop_conditional_compare(counts[j], seeds[i]));
    for (unsigned i = 0; i < sizeof(counts) / sizeof(counts[0]); ++i)
        if (loop_ccmp_branch(counts[i]) != UINT64_C(0x60000000)) return 6;
    const uint32_t operands[] = {0, 41, INT32_MAX, UINT32_MAX - 31, UINT32_MAX - 30, UINT32_MAX};
    for (unsigned repeat = 0; repeat < 8; ++repeat)
        for (unsigned i = 0; i < sizeof(operands) / sizeof(operands[0]); ++i) {
            const uint64_t sum = (uint64_t)operands[i] + 31;
            const uint32_t narrow = (uint32_t)sum;
            const uint64_t carry = sum > UINT32_MAX, zero = narrow == 0;
            const uint64_t overflow = operands[i] <= INT32_MAX && narrow > INT32_MAX;
            const uint64_t expected = (narrow & UINT32_C(0x80000000)) | (zero << 30) |
                                      (carry << 29) | (overflow << 28) | (carry && !zero);
            if (test_ccmn_branch(0, operands[i]) != UINT64_C(0x20000001) ||
                test_ccmn_branch(UINT32_C(0x80000000), operands[i]) != expected) return 7;
        }
    printf("conditional compare branch results matched the NZCV oracle\n");
    return 0;
}
