/* SPDX-License-Identifier: MIT -- Compute fingerprint uses source MbedTLS SHA-1. */
#pragma once
#include <mbedtls/sha1.h>
#include <stdlib.h>
typedef mbedtls_sha1_context PLATFORM_SHA1_CTX;
#define PLATFORM_SHA1_DIGEST_LENGTH 20
static inline void PLATFORM_SHA1_Init(PLATFORM_SHA1_CTX *ctx){mbedtls_sha1_init(ctx);if(mbedtls_sha1_starts(ctx))abort();}
static inline void PLATFORM_SHA1_Update(PLATFORM_SHA1_CTX *ctx,const void *bytes,size_t count){if(mbedtls_sha1_update(ctx,(const unsigned char*)bytes,count))abort();}
static inline void PLATFORM_SHA1_Final(unsigned char *bytes,PLATFORM_SHA1_CTX *ctx){if(mbedtls_sha1_finish(ctx,bytes))abort();mbedtls_sha1_free(ctx);}
