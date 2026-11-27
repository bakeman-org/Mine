/* SPDX-License-Identifier: MIT -- private POD digest bridge, OpenSSL SHA256. */
#pragma once
#include <stdint.h>
#include <stddef.h>
#define MINE_DIGEST_SHA256 1u
#ifdef __cplusplus
extern "C" {
#endif
/* CommonCrypto kCC* status values; +1 owned handles and synchronous borrowed
 * buffers. snapshot computes a digest from a copy and preserves the original. */
int mine_crypto_digest_create(uint32_t algorithm,uint64_t *handle);
int mine_crypto_digest_clone(uint64_t handle,uint64_t *copy);
int mine_crypto_digest_update(uint64_t handle,const void *bytes,size_t count);
int mine_crypto_digest_snapshot(uint64_t handle,void *bytes,size_t capacity,size_t *written);
int mine_crypto_digest_release(uint64_t handle);
uint64_t mine_crypto_digest_live_contexts(void);
static inline void mine_crypto_digest_zeroize(void *bytes,size_t count) {
    volatile unsigned char *p=(volatile unsigned char*)bytes;
    while(count--)*p++=0;
}
int mine_host_digest_create(uint32_t,uint64_t*);
int mine_host_digest_clone(uint64_t,uint64_t*);
int mine_host_digest_update(uint64_t,const void*,size_t);
int mine_host_digest_snapshot(uint64_t,void*,size_t,size_t*);
int mine_host_digest_release(uint64_t);
uint64_t mine_host_digest_live_contexts(void);
#ifdef __cplusplus
}
#endif
