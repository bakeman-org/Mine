/* SPDX-License-Identifier: MIT */
#pragma once
#include <sys/mount.h>
#include <sys/types.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
ssize_t fsgetpath(char *, size_t, fsid_t *, uint64_t);
#ifdef __cplusplus
}
#endif
