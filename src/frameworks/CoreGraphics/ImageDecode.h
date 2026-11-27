/* SPDX-License-Identifier: MIT -- Mine private bitmap interface. Caller owns the result. */
#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
uint32_t *mineDecodeBitmap(const void *data, size_t length, int *width, int *height);
/* Input bytes stay alive until close. Next returns 1 for a frame, 0 for the
 * trailer and -1 on failure. A requested snapshot is separately owned. */
typedef struct MineGIFDecoder MineGIFDecoder;
MineGIFDecoder *mineGIFCreate(const void *,size_t,int *,int *);
int mineGIFNext(MineGIFDecoder *,uint32_t **);
void mineGIFClose(MineGIFDecoder *);
#ifdef __cplusplus
}
#endif
