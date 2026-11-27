/* SPDX-License-Identifier: MIT */
#include "CodeSignature.h"
#include <string.h>

CodeBytes codeBytesPart(CodeBytes bytes, uint64_t offset, uint64_t size) {
    if (!bytes.p || offset > bytes.n || size > bytes.n - offset) return (CodeBytes){0};
    return (CodeBytes){bytes.p + offset, size};
}

uint32_t codeBig32(const uint8_t *bytes) {
    return (uint32_t)bytes[0] << 24 | (uint32_t)bytes[1] << 16 |
           (uint32_t)bytes[2] << 8 | bytes[3];
}

uint64_t codeBig64(const uint8_t *bytes) {
    return (uint64_t)codeBig32(bytes) << 32 | codeBig32(bytes + 4);
}

uint32_t codeLittle32(const uint8_t *bytes) {
    uint32_t number;
    memcpy(&number, bytes, sizeof(number));
    return number;
}

int32_t codeFindSignature(CodeBytes slice, uint32_t *offset, CodeBytes *blob) {
    if (slice.n < 32 || codeLittle32(slice.p) != 0xfeedfacf) return CodeSignatureBadFormat;
    const uint32_t commandCount = codeLittle32(slice.p + 16);
    const uint32_t commandSize = codeLittle32(slice.p + 20);
    CodeBytes commands = codeBytesPart(slice, 32, commandSize);
    for (uint32_t i = 0; i < commandCount; ++i) {
        if (commands.n < 8) return CodeSignatureBadFormat;
        const uint32_t kind = codeLittle32(commands.p);
        const uint32_t length = codeLittle32(commands.p + 4);
        if (length < 8 || length > commands.n) return CodeSignatureBadFormat;
        if (kind == 0x1d) {
            if (length < 16) return CodeSignatureBadFormat;
            *offset = codeLittle32(commands.p + 8);
            *blob = codeBytesPart(slice, *offset, codeLittle32(commands.p + 12));
            if (!blob->p || *offset < 32ull + commandSize) return CodeSignatureBadFormat;
            return 0;
        }
        commands = codeBytesPart(commands, length, commands.n - length);
    }
    return CodeSignatureUnsigned;
}

int32_t codeReadSignature(CodeBytes blob, CodeSignature *signature) {
    *signature = (CodeSignature){0};
    if (blob.n < 12 || codeBig32(blob.p) != 0xfade0cc0) return CodeSignatureBadFormat;
    const uint32_t size = codeBig32(blob.p + 4);
    const uint32_t slots = codeBig32(blob.p + 8);
    if (size < 12 || size > blob.n || slots > (size - 12) / 8) return CodeSignatureBadFormat;
    blob.n = size;
    const uint64_t indexSize = 12 + 8ull * slots;
    CodeBytes sha256Alternate = {0};
    for (uint32_t i = 0; i < slots; ++i) {
        const uint8_t *index = blob.p + 12 + 8ull * i;
        const uint32_t slot = codeBig32(index);
        const uint32_t offset = codeBig32(index + 4);
        CodeBytes header = codeBytesPart(blob, offset, 8);
        if (offset < indexSize || !header.p) return CodeSignatureBadFormat;
        CodeBytes data = codeBytesPart(blob, offset, codeBig32(header.p + 4));
        if (data.n < 8) return CodeSignatureBadFormat;
        const uint32_t magic = codeBig32(data.p);
        CodeBytes *target;
        uint32_t expectedMagic;
        if (slot >= 0x1000 && slot < 0x1005) {
            if (magic != 0xfade0c02 || data.n < 44) return CodeSignatureBadFormat;
            if (data.p[37] == 2) {
                if (sha256Alternate.p) return CodeSignatureBadFormat;
                sha256Alternate = data;
            }
            continue;
        }
        switch (slot) {
        case 0: target = &signature->primaryDirectory; expectedMagic = 0xfade0c02; break;
        case 2: target = &signature->requirements; expectedMagic = 0xfade0c01; break;
        case 5: target = &signature->entitlements; expectedMagic = 0xfade7171; break;
        case 7: target = &signature->derEntitlements; expectedMagic = 0xfade7172; break;
        case 0x10000: target = &signature->cms; expectedMagic = 0xfade0b01; break;
        default: continue;
        }
        if (target->p || magic != expectedMagic) return CodeSignatureBadFormat;
        *target = slot == 0x10000 ? codeBytesPart(data, 8, data.n - 8) : data;
    }
    const CodeBytes primary = signature->primaryDirectory;
    if (primary.n < 44) return CodeSignatureBadFormat;
    signature->directory = signature->cms.n && primary.p[37] == 1 && sha256Alternate.p
        ? sha256Alternate : primary;
    return 0;
}

int32_t codeCheckPages(CodeBytes slice, uint32_t signatureOffset, const CodeSignature *signature,
                       CodeDigest digest) {
    const CodeBytes directory = signature->directory;
    const uint32_t version = codeBig32(directory.p + 8);
    if (version >= 0x20100 && (directory.n < 48 || codeBig32(directory.p + 44)))
        return CodeSignatureUnsupported;
    const uint32_t hashOffset = codeBig32(directory.p + 16);
    const uint32_t pages = codeBig32(directory.p + 28);
    const uint8_t hashSize = directory.p[36];
    const uint8_t algorithm = directory.p[37];
    const uint8_t pageShift = directory.p[39];
    uint64_t limit = codeBig32(directory.p + 32);
    if (version >= 0x20300 && !limit) {
        if (directory.n < 64) return CodeSignatureBadFormat;
        limit = codeBig64(directory.p + 56);
    }
    if (!limit || limit != signatureOffset || limit > slice.n || pageShift > 30)
        return CodeSignatureUnsupported;
    if (!hashSize || hashSize > 64) return CodeSignatureBadFormat;
    const uint64_t pageSize = pageShift ? UINT64_C(1) << pageShift : limit;
    const CodeBytes hashes = codeBytesPart(directory, hashOffset, (uint64_t)pages * hashSize);
    if (!hashes.p || pages != (limit + pageSize - 1) / pageSize) return CodeSignatureBadFormat;
    for (uint32_t i = 0; i < pages; ++i) {
        const uint64_t pos = i * pageSize;
        const size_t count = limit - pos < pageSize ? limit - pos : pageSize;
        const CodeBytes page = {slice.p + pos, count};
        const CodeBytes expected = {hashes.p + (size_t)i * hashSize, hashSize};
        const int32_t status = codeCheckSlot(expected, page, algorithm, digest);
        if (status) return status;
    }
    return 0;
}

int32_t codeGetSlot(CodeBytes directory, unsigned slot, CodeBytes *expected) {
    *expected = (CodeBytes){0};
    const uint32_t hashOffset = codeBig32(directory.p + 16);
    const uint32_t count = codeBig32(directory.p + 24);
    const uint8_t size = directory.p[36];
    if (!slot || !size || size > 64 || hashOffset > directory.n ||
        (uint64_t)count * size > hashOffset) return CodeSignatureBadFormat;
    if (slot > count) return 0;
    CodeBytes bytes = codeBytesPart(directory, hashOffset - (uint64_t)slot * size, size);
    if (!bytes.p) return CodeSignatureBadFormat;
    for (size_t i = 0; i < bytes.n; ++i) {
        if (bytes.p[i]) {
            *expected = bytes;
            break;
        }
    }
    return 0;
}

int32_t codeCheckSlot(CodeBytes expected, CodeBytes content, uint8_t algorithm, CodeDigest digest) {
    if (!expected.n) return content.p ? CodeSignatureFailed : 0;
    if (!content.p) return CodeSignatureFailed;
    uint8_t hash[64];
    if (digest(algorithm, content.p, content.n, hash) != expected.n) return CodeSignatureUnsupported;
    return memcmp(hash, expected.p, expected.n) ? CodeSignatureFailed : 0;
}
