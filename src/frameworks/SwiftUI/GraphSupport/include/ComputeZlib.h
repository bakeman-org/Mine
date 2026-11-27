/* SPDX-License-Identifier: MIT -- private Compute platform adapter, no NSData API claim. */
#pragma once
#ifdef __OBJC__
@class NSData,NSError;
#ifdef __cplusplus
extern "C" {
#endif
NSData *mine_compute_zlib_compress(NSData *data,NSError **error);
#ifdef __cplusplus
}
#endif
#endif
