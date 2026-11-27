/* SPDX-License-Identifier: MIT -- POD-only process-local cryptor boundary. */
#pragma once
#include <stdint.h>
#include <stddef.h>
#include "../CommonCrypto/CommonCryptor.h"
typedef struct mine_cc_parameters {
 uint32_t struct_size,operation,mode,algorithm,padding,rounds,options,reserved;
 const void *iv,*key,*tweak;
 uint64_t key_length,tweak_length;
} mine_cc_parameters;
#ifdef __cplusplus
extern "C" {
#endif
int mine_host_cc_create(const mine_cc_parameters *,uint64_t *);
int mine_host_cc_update(uint64_t,const void *,size_t,void *,size_t,size_t *);
int mine_host_cc_final(uint64_t,void *,size_t,size_t *);
int mine_host_cc_reset(uint64_t,const void *);
int mine_host_cc_release(uint64_t);
uint64_t mine_host_cc_live_contexts(void);
#ifdef __cplusplus
}
static_assert(sizeof(mine_cc_parameters)==72);
static_assert(offsetof(mine_cc_parameters,key)==40);
static_assert(offsetof(mine_cc_parameters,key_length)==56);
#endif
