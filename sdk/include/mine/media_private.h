/* SPDX-License-Identifier: MIT -- shared guest media implementation boundary. */
#pragma once
#include <CoreVideo/CoreVideo.h>
#include <mine/decode_abi.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Takes ownership of image.frame on success and retains the supplied
 * attachment snapshot. The caller owns image.frame on failure. */
CVPixelBufferRef mine_cv_pixel_from_decode_image(mine_decode_image *,CFDictionaryRef);
/* Internal guest-framework boundary: visible NV12 bytes and same-format source
 * attachments are copied together. Unsupported format/resize returns error. */
CVReturn mine_cv_pixel_transfer_nv12(CVPixelBufferRef,CVPixelBufferRef);
#ifdef __cplusplus
}
#endif
