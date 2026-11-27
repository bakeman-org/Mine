/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_ERROR_H
#define MINE_MACH_ERROR_H
#include "mach_types.h"
#ifdef __cplusplus
extern "C" {
#endif
char *mach_error_string(kern_return_t);
#ifdef __cplusplus
}
#endif
#endif
