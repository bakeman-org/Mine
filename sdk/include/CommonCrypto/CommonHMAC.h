/* SPDX-License-Identifier: MIT -- public CommonCrypto HMAC ABI. */
#pragma once
#include <stddef.h>
#include <stdint.h>

enum {
    kCCHmacAlgSHA1, kCCHmacAlgMD5, kCCHmacAlgSHA256,
    kCCHmacAlgSHA384, kCCHmacAlgSHA512, kCCHmacAlgSHA224
};
typedef uint32_t CCHmacAlgorithm;
#define CC_HMAC_CONTEXT_SIZE 96
typedef struct { uint32_t ctx[CC_HMAC_CONTEXT_SIZE]; } CCHmacContext;

#ifdef __cplusplus
extern "C" {
#endif
void CCHmacInit(CCHmacContext *, CCHmacAlgorithm, const void *, size_t);
void CCHmacUpdate(CCHmacContext *, const void *, size_t);
void CCHmacFinal(CCHmacContext *, void *);
void CCHmac(CCHmacAlgorithm, const void *, size_t, const void *, size_t, void *);
#ifdef __cplusplus
}
#endif
