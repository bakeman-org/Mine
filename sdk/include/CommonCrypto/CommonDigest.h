/* SPDX-License-Identifier: MIT -- public CommonCrypto digest ABI. */
#pragma once
#include <stdint.h>
typedef uint32_t CC_LONG;
typedef uint64_t CC_LONG64;
#define CC_MD5_DIGEST_LENGTH 16
#define CC_MD5_BLOCK_BYTES 64
#define CC_MD5_BLOCK_LONG 16
typedef struct CC_MD5state_st {
    CC_LONG A,B,C,D;
    CC_LONG Nl,Nh,data[CC_MD5_BLOCK_LONG];
    int num;
} CC_MD5_CTX;
#define CC_SHA1_DIGEST_LENGTH 20
#define CC_SHA1_BLOCK_BYTES 64
#define CC_SHA1_BLOCK_LONG 16
typedef struct CC_SHA1state_st {
    CC_LONG h0,h1,h2,h3,h4;
    CC_LONG Nl,Nh;
    CC_LONG data[CC_SHA1_BLOCK_LONG];
    int num;
} CC_SHA1_CTX;
#define CC_SHA224_DIGEST_LENGTH 28
#define CC_SHA224_BLOCK_BYTES 64
#define CC_SHA256_DIGEST_LENGTH 32
#define CC_SHA256_BLOCK_BYTES 64
typedef struct CC_SHA256state_st {
    CC_LONG count[2];
    CC_LONG hash[8];
    CC_LONG wbuf[16];
} CC_SHA256_CTX;
typedef CC_SHA256_CTX CC_SHA224_CTX;
#define CC_SHA384_DIGEST_LENGTH 48
#define CC_SHA384_BLOCK_BYTES 128
#define CC_SHA512_DIGEST_LENGTH 64
#define CC_SHA512_BLOCK_BYTES 128
typedef struct CC_SHA512state_st {
    uint64_t count[2];
    uint64_t hash[8];
    uint64_t wbuf[16];
} CC_SHA512_CTX;
typedef CC_SHA512_CTX CC_SHA384_CTX;
#ifdef __cplusplus
extern "C" {
#endif
int CC_MD5_Init(CC_MD5_CTX *);
int CC_MD5_Update(CC_MD5_CTX *,const void *,CC_LONG);
int CC_MD5_Final(unsigned char *,CC_MD5_CTX *);
unsigned char *CC_MD5(const void *,CC_LONG,unsigned char *);
int CC_SHA1_Init(CC_SHA1_CTX *);
int CC_SHA1_Update(CC_SHA1_CTX *,const void *,CC_LONG);
int CC_SHA1_Final(unsigned char *,CC_SHA1_CTX *);
unsigned char *CC_SHA1(const void *,CC_LONG,unsigned char *);
int CC_SHA224_Init(CC_SHA256_CTX *);
int CC_SHA224_Update(CC_SHA256_CTX *,const void *,CC_LONG);
int CC_SHA224_Final(unsigned char *,CC_SHA256_CTX *);
unsigned char *CC_SHA224(const void *,CC_LONG,unsigned char *);
int CC_SHA256_Init(CC_SHA256_CTX *);
int CC_SHA256_Update(CC_SHA256_CTX *,const void *,CC_LONG);
int CC_SHA256_Final(unsigned char *,CC_SHA256_CTX *);
unsigned char *CC_SHA256(const void *,CC_LONG,unsigned char *);
int CC_SHA384_Init(CC_SHA512_CTX *);
int CC_SHA384_Update(CC_SHA512_CTX *,const void *,CC_LONG);
int CC_SHA384_Final(unsigned char *,CC_SHA512_CTX *);
unsigned char *CC_SHA384(const void *,CC_LONG,unsigned char *);
int CC_SHA512_Init(CC_SHA512_CTX *);
int CC_SHA512_Update(CC_SHA512_CTX *,const void *,CC_LONG);
int CC_SHA512_Final(unsigned char *,CC_SHA512_CTX *);
unsigned char *CC_SHA512(const void *,CC_LONG,unsigned char *);
#ifdef __cplusplus
}
#endif
