/* SPDX-License-Identifier: MIT -- a borrowed plane, owned by a retained surface. */
#pragma once
#include <stdint.h>
#include <IOSurface/IOSurfaceRef.h>
typedef struct mine_cv_plane {
    const uint8_t *data;
    uint32_t width,height,bytes_per_row,bytes_per_element,pixel_format;
} mine_cv_plane;
#ifdef __cplusplus
extern "C" {
#endif
/* Guest-side function: do not invoke from a native driver thread. */
int mine_cv_surface_get_plane(IOSurfaceRef,uint32_t,mine_cv_plane *);
/* Writable CPU view: materializes bytes and invalidates future hardware imports. */
int mine_cv_surface_get_writable_plane(IOSurfaceRef,uint32_t,mine_cv_plane *);
/* Metadata only; data is deliberately NULL and no CPU materialization occurs. */
int mine_cv_surface_get_plane_info(IOSurfaceRef,uint32_t,mine_cv_plane *);
/* Borrowed Native handle; caller must retain the surface across its Native call. No FD crosses. */
uintptr_t mine_cv_surface_decode_frame(IOSurfaceRef);
#ifdef __cplusplus
}
#endif
