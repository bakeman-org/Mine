/* SPDX-License-Identifier: MIT -- public 64-byte matrix data subset. */
#ifndef MINE_GLK_MATRIX4_H
#define MINE_GLK_MATRIX4_H
typedef union __attribute__((aligned(16))) {
    float m[16];
} GLKMatrix4;
#ifdef __cplusplus
extern "C" {
#endif
extern const GLKMatrix4 GLKMatrix4Identity;
#ifdef __cplusplus
}
#endif
#endif
