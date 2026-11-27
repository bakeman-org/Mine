/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include <sys/cdefs.h>
__BEGIN_DECLS
#define SANDBOX_NAMED 1
extern const char kSBXProfileNoWrite[],kSBXProfileNoWriteExceptTemporary[],kSBXProfileNoInternet[],kSBXProfileNoNetwork[],kSBXProfilePureComputation[];
int sandbox_init(const char *,uint64_t,char **);
void sandbox_free_error(char *);
__END_DECLS
