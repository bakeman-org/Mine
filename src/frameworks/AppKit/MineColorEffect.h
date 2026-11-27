/* SPDX-License-Identifier: MIT -- reference path for bitmap drawing contexts. */
#pragma once
#include <mine/ui_gpu_abi.h>
#include <mine/half.h>
#include <math.h>
#include <string.h>
static inline uint32_t mineColorEffectPixel(const struct mine_ui_gpu_color_effect *effect,
                                           uint32_t pixel,double x,double y) {
    const struct mine_color_program *program=&effect->program;
    float values[MINE_COLOR_LIMIT][4];
    for (uint32_t i=0;i<program->count;++i) {
        const struct mine_color_instruction *op=&program->code[i];
        float *out=values[i];
        const float *a=values[op->a],*b=values[op->b],*c=values[op->c];
        for (unsigned k=0;k<op->lanes;++k) {
            float v=0;
            switch (op->op) {
            case MINE_COLOR_POSITION: v=effect->position[k][0]*x+effect->position[k][1]*y+effect->position[k][2];break;
            case MINE_COLOR_INPUT: v=((pixel>>((unsigned[]){16,8,0,24})[k])&255)/255.f;break;
            case MINE_COLOR_UNIFORM: v=effect->uniforms[op->index][k];break;
            case MINE_COLOR_LITERAL: v=op->literal[k];break;
            case MINE_COLOR_ADD: v=a[k]+b[k];break;
            case MINE_COLOR_SUB: v=a[k]-b[k];break;
            case MINE_COLOR_MUL: v=a[k]*b[k];break;
            case MINE_COLOR_DIV: v=a[k]/b[k];break;
            case MINE_COLOR_NEG: v=-a[k];break;
            case MINE_COLOR_CONVERT: v=a[k];break;
            case MINE_COLOR_INSERT: v=k==op->index?b[0]:a[k];break;
            case MINE_COLOR_EXTRACT: v=a[op->index];break;
            case MINE_COLOR_SHUFFLE: v=op->swizzle[k]<4?a[op->swizzle[k]]:b[op->swizzle[k]-4];break;
            case MINE_COLOR_DOT: for (unsigned n=0;n<program->code[op->a].lanes;++n) v+=a[n]*b[n];break;
            case MINE_COLOR_SIN: v=sinf(a[k]);break;
            case MINE_COLOR_COS: v=cosf(a[k]);break;
            case MINE_COLOR_FRACT: v=a[k]-floorf(a[k]);break;
            case MINE_COLOR_FLOOR: v=floorf(a[k]);break;
            case MINE_COLOR_CEIL: v=ceilf(a[k]);break;
            case MINE_COLOR_ABS: v=fabsf(a[k]);break;
            case MINE_COLOR_SQRT: v=sqrtf(a[k]);break;
            case MINE_COLOR_MIN: v=fminf(a[k],b[k]);break;
            case MINE_COLOR_MAX: v=fmaxf(a[k],b[k]);break;
            case MINE_COLOR_CLAMP: v=fminf(fmaxf(a[k],b[k]),c[k]);break;
            case MINE_COLOR_MIX: v=(1-c[k])*a[k]+c[k]*b[k];break;
            case MINE_COLOR_POW: v=powf(a[k],b[k]);break;
            case MINE_COLOR_EXP: v=expf(a[k]);break;
            case MINE_COLOR_LOG: v=logf(a[k]);break;
            case MINE_COLOR_FMA: v=fmaf(a[k],b[k],c[k]);break;
            }
            out[k]=op->half?mine_half_to_float(mine_float_to_half(v)):v;
        }
    }
    uint32_t result=0;
    for (unsigned i=0;i<4;++i) {
        unsigned value=(unsigned)(fmaxf(0,fminf(1,values[program->result][i]))*255+.5f);
        result |= value<<((unsigned[]){16,8,0,24})[i];
    }
    return result;
}
