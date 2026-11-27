/* SPDX-License-Identifier: MIT -- diagnostic state, not a macOS public API. */
#pragma once
#include <VideoToolbox/VTCompressionSession.h>
#include <mine/encode_abi.h>
#ifdef __cplusplus
extern "C" {
#endif
OSStatus mine_vt_compression_state(VTCompressionSessionRef,mine_encode_state *);
#ifdef __cplusplus
}
#endif
