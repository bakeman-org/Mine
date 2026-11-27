/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>

typedef struct { const uint8_t *p; size_t n; } CodeBytes;

typedef struct {
    CodeBytes primaryDirectory;
    CodeBytes directory;
    CodeBytes cms;
    CodeBytes requirements;
    CodeBytes entitlements;
    CodeBytes derEntitlements;
} CodeSignature;

typedef size_t (*CodeDigest)(uint8_t, const uint8_t *, size_t, uint8_t *);

enum {
    CodeSignatureNoSuchCode = -67065,
    CodeSignatureUnsigned = -67062,
    CodeSignatureFailed = -67061,
    CodeSignatureBadFormat = -67049,
    CodeSignatureUnsupported = -67037,
};

#ifdef __cplusplus
extern "C" {
#endif
CodeBytes codeBytesPart(CodeBytes bytes, uint64_t offset, uint64_t size);
uint32_t codeBig32(const uint8_t *bytes);
uint64_t codeBig64(const uint8_t *bytes);
uint32_t codeLittle32(const uint8_t *bytes);
int32_t codeFindSignature(CodeBytes slice, uint32_t *offset, CodeBytes *blob);
int32_t codeReadSignature(CodeBytes blob, CodeSignature *signature);
int32_t codeCheckPages(CodeBytes slice, uint32_t signatureOffset, const CodeSignature *, CodeDigest);
int32_t codeGetSlot(CodeBytes directory, unsigned slot, CodeBytes *expected);
int32_t codeCheckSlot(CodeBytes expected, CodeBytes content, uint8_t algorithm, CodeDigest digest);
#ifdef __cplusplus
}
#endif
