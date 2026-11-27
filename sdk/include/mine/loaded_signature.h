/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>

/* Private Security/loader transport. Only the signature blob crosses into
 * the guest. Executable pages are checked in the original loader snapshot. */
struct mine_loaded_signature {
    uint32_t length;
    uint32_t reserved;
};

#ifdef __cplusplus
extern "C" {
#endif
int32_t mine_host_loaded_signature(uint32_t validate, void *blob, size_t capacity,
                                   struct mine_loaded_signature *result);
#ifdef __cplusplus
}
#endif
