/* SPDX-License-Identifier: MIT -- Darwin method and block call frame. */
#pragma once
#if defined(__arm64__)
#define MINE_INVOKE_INTEGER_COUNT 8
#define MINE_INVOKE_INDIRECT_RESULT 64
#define MINE_INVOKE_VECTORS 80
#define MINE_INVOKE_GPR_RESULT 208
#define MINE_INVOKE_VECTOR_RESULT 224
#define MINE_INVOKE_VECTOR_RESULT_COUNT 4
#define MINE_INVOKE_STACK 288
#define MINE_INVOKE_STACK_BYTES 296
#define MINE_INVOKE_FRAME_SIZE 304
#else
#define MINE_INVOKE_INTEGER_COUNT 6
#define MINE_INVOKE_VECTORS 48
#define MINE_INVOKE_GPR_RESULT 176
#define MINE_INVOKE_VECTOR_RESULT 192
#define MINE_INVOKE_VECTOR_RESULT_COUNT 2
#define MINE_INVOKE_STACK 224
#define MINE_INVOKE_STACK_BYTES 232
#endif
#ifndef __ASSEMBLER__
#include <stdint.h>
#include <stddef.h>
struct MineInvocationFrame {
    uint64_t integers[MINE_INVOKE_INTEGER_COUNT];
#if defined(__arm64__)
    uint64_t indirectResult, padding;
#endif
    unsigned char vectors[8][16];
    uint64_t integerResult[2];
    unsigned char vectorResult[MINE_INVOKE_VECTOR_RESULT_COUNT][16];
    const void *stack;
    size_t stackBytes;
};
#if defined(__arm64__)
_Static_assert(offsetof(struct MineInvocationFrame, indirectResult) == MINE_INVOKE_INDIRECT_RESULT, "indirect result");
_Static_assert(sizeof(struct MineInvocationFrame) == MINE_INVOKE_FRAME_SIZE, "ARM64 frame");
#endif
_Static_assert(offsetof(struct MineInvocationFrame, vectors) == MINE_INVOKE_VECTORS, "vector inputs");
_Static_assert(offsetof(struct MineInvocationFrame, integerResult) == MINE_INVOKE_GPR_RESULT, "GPR results");
_Static_assert(offsetof(struct MineInvocationFrame, vectorResult) == MINE_INVOKE_VECTOR_RESULT, "vector results");
_Static_assert(offsetof(struct MineInvocationFrame, stack) == MINE_INVOKE_STACK, "stack argument pointer");
_Static_assert(offsetof(struct MineInvocationFrame, stackBytes) == MINE_INVOKE_STACK_BYTES, "stack argument length");
extern void mineInvocationCall(void *implementation, struct MineInvocationFrame *arguments);
#endif
