/* SPDX-License-Identifier: MIT -- independently authored public ABI subset.
 * Interface facts: Apple's public CommonCryptor header (APSL-2.0 reference).
 * No cryptographic algorithm implementation is reproduced here.
 */
#pragma once
#include <stddef.h>
#include <stdint.h>
typedef uint32_t CCOperation,CCMode,CCAlgorithm,CCPadding,CCModeOptions,CCOptions;
typedef uint32_t CCPBKDFAlgorithm,CCPseudoRandomAlgorithm;
typedef int32_t CCCryptorStatus;
typedef struct _CCCryptor *CCCryptorRef;
enum {kCCEncrypt=0,kCCDecrypt=1,kCCAlgorithmAES=0,kCCAlgorithmAES128=0};
enum {kCCOptionPKCS7Padding=1,kCCOptionECBMode=2};
enum {kCCPBKDF2=2,kCCPRFHmacAlgSHA1=1,kCCPRFHmacAlgSHA256=2};
enum {kCCModeECB=1,kCCModeCBC=2,kCCModeCFB=3,kCCModeCTR=4,kCCModeOFB=7};
enum {ccNoPadding=0,ccPKCS7Padding=1,kCCModeOptionCTR_BE=2};
enum {kCCSuccess=0,kCCParamError=-4300,kCCBufferTooSmall=-4301,kCCMemoryFailure=-4302,
 kCCAlignmentError=-4303,kCCDecodeError=-4304,kCCUnimplemented=-4305,kCCOverflow=-4306,
 kCCUnspecifiedError=-4308,kCCCallSequenceError=-4309,kCCKeySizeError=-4310};
#ifdef __cplusplus
extern "C" {
#endif
CCCryptorStatus CCCryptorCreate(CCOperation,CCAlgorithm,CCOptions,const void *,size_t,
 const void *,CCCryptorRef *);
CCCryptorStatus CCCryptorCreateWithMode(CCOperation,CCMode,CCAlgorithm,CCPadding,
 const void *,const void *,size_t,const void *,size_t,int,CCModeOptions,CCCryptorRef *);
CCCryptorStatus CCCryptorUpdate(CCCryptorRef,const void *,size_t,void *,size_t,size_t *);
CCCryptorStatus CCCryptorFinal(CCCryptorRef,void *,size_t,size_t *);
CCCryptorStatus CCCryptorReset(CCCryptorRef,const void *iv);
CCCryptorStatus CCCryptorRelease(CCCryptorRef);
CCCryptorStatus CCCrypt(CCOperation,CCAlgorithm,CCOptions,const void *,size_t,const void *,
 const void *,size_t,void *,size_t,size_t *);
int CCKeyDerivationPBKDF(CCPBKDFAlgorithm,const char *,size_t,const uint8_t *,size_t,
 CCPseudoRandomAlgorithm,unsigned,uint8_t *,size_t);
#ifdef __cplusplus
}
#endif
