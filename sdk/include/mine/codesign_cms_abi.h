/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>

enum {
    MINE_CODESIGN_OK = 0,
    MINE_CODESIGN_INVALID_CMS = 1,
    MINE_CODESIGN_UNTRUSTED_PATH = 2,
    MINE_CODESIGN_UNSUPPORTED_SIGNER = 3,
    MINE_CODESIGN_UNAVAILABLE = 4,
};

enum { MINE_CODESIGN_DEVELOPER_ID_APPLICATION = 1 };
enum {
    MINE_CODESIGN_MAX_CMS_SIZE = 8 * 1024 * 1024,
    MINE_CODESIGN_MAX_DIRECTORY_SIZE = 32 * 1024 * 1024,
};

struct mine_codesign_cms_facts {
    uint32_t signer_kind;
    uint8_t leaf_sha256[32], anchor_sha256[32];
    char team_identifier[11];
    uint8_t reserved;
    /* Authenticated SHA-256 digest from Apple's signed hash-agility v2 attribute, or zero if absent. */
    uint8_t alternate_sha256[32];
};

#ifdef __cplusplus
extern "C" {
#endif
/* The detached DER CMS must authenticate exactly this complete CodeDirectory.
 * The caller checks its page and other slot hashes against the loaded bytes.
 * A result attests to the signer and its path at current wall-clock time.
 * Timestamp, revocation and notarization evidence are outside this contract.
 * The output is cleared on failure. */
int32_t mine_host_codesign_verify_detached_cms(const void *cms, size_t cms_size,
    const void *code_directory, size_t code_directory_size, struct mine_codesign_cms_facts *facts);
#ifdef __cplusplus
}
#endif
