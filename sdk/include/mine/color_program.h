/* SPDX-License-Identifier: MIT -- float/half visible color function SSA. Arguments
 * are separate from pipeline code. Each operand names an earlier scalar/vector. */
#pragma once
#include <stdint.h>
enum { MINE_COLOR_LIMIT=256, MINE_COLOR_UNIFORMS=16 };
enum mine_color_operation {
    MINE_COLOR_POSITION, MINE_COLOR_INPUT, MINE_COLOR_UNIFORM, MINE_COLOR_LITERAL,
    MINE_COLOR_ADD, MINE_COLOR_SUB, MINE_COLOR_MUL, MINE_COLOR_DIV, MINE_COLOR_NEG,
    MINE_COLOR_CONVERT, MINE_COLOR_INSERT, MINE_COLOR_EXTRACT, MINE_COLOR_SHUFFLE,
    MINE_COLOR_DOT, MINE_COLOR_SIN, MINE_COLOR_COS, MINE_COLOR_FRACT, MINE_COLOR_FLOOR,
    MINE_COLOR_CEIL, MINE_COLOR_ABS, MINE_COLOR_SQRT, MINE_COLOR_MIN, MINE_COLOR_MAX,
    MINE_COLOR_CLAMP, MINE_COLOR_MIX, MINE_COLOR_POW, MINE_COLOR_EXP, MINE_COLOR_LOG, MINE_COLOR_FMA
};
struct mine_color_instruction {
    uint8_t op, lanes, half, index;
    uint16_t a, b, c, reserved;
    uint8_t swizzle[4];
    float literal[4];
};
struct mine_color_program {
    uint32_t count, uniform_count, result, reserved;
    uint8_t uniform_lanes[MINE_COLOR_UNIFORMS];
    struct mine_color_instruction code[MINE_COLOR_LIMIT];
};
