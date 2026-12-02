/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include <sys/cdefs.h>
__BEGIN_DECLS
#define SANDBOX_NAMED 1
extern const char kSBXProfileNoWrite[],kSBXProfileNoWriteExceptTemporary[],kSBXProfileNoInternet[],kSBXProfileNoNetwork[],kSBXProfilePureComputation[];
int sandbox_init(const char *,uint64_t,char **);
void sandbox_free_error(char *);
typedef struct sandbox_params *sandbox_params_t;
typedef struct sandbox_profile *sandbox_profile_t;
sandbox_params_t sandbox_create_params(void);
int sandbox_set_param(sandbox_params_t,const char *,const char *);
void sandbox_free_params(sandbox_params_t);
sandbox_profile_t sandbox_compile_string(const char *,sandbox_params_t,char **);
void sandbox_free_profile(sandbox_profile_t);
int sandbox_apply(sandbox_profile_t);
__END_DECLS
