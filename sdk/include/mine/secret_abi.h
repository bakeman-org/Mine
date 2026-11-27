/* SPDX-License-Identifier: MIT -- Mine typed packet / host-owned result lease ABI. */
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum {
  MINE_SECRET_OK = 0,
  MINE_SECRET_PARAM = 1,
  MINE_SECRET_UNAVAILABLE = 2,
  MINE_SECRET_LOCKED = 3,
  MINE_SECRET_NOT_FOUND = 4,
  MINE_SECRET_DUPLICATE = 5,
  MINE_SECRET_UNSUPPORTED = 6,
  MINE_SECRET_DECODE = 7,
  MINE_SECRET_ALLOCATE = 8,
  MINE_SECRET_ENTITLEMENT = 9,
  MINE_SECRET_FAILED = 10
};
enum { MINE_SECRET_ADD = 1, MINE_SECRET_COPY = 2, MINE_SECRET_UPDATE = 3, MINE_SECRET_DELETE = 4 };
enum { MINE_SECRET_RETURN_ATTRIBUTES = 1, MINE_SECRET_RETURN_DATA = 2, MINE_SECRET_MATCH_ALL = 4,
       MINE_SECRET_CLASS_INTERNET = 8, MINE_SECRET_RETURN_PERSISTENT_REF = 16,
       MINE_SECRET_RETURN_REF = 32, MINE_SECRET_DATA_PROTECTION = 64,
       MINE_SECRET_RETURN_MASK = MINE_SECRET_RETURN_ATTRIBUTES | MINE_SECRET_RETURN_DATA |
                                 MINE_SECRET_RETURN_PERSISTENT_REF | MINE_SECRET_RETURN_REF,
       MINE_SECRET_FLAGS_MASK = MINE_SECRET_RETURN_MASK | MINE_SECRET_MATCH_ALL |
                                MINE_SECRET_CLASS_INTERNET | MINE_SECRET_DATA_PROTECTION };
enum {
  MINE_SECRET_ACCOUNT = 1,
  MINE_SECRET_SERVICE = 2,
  MINE_SECRET_GENERIC = 3,
  MINE_SECRET_DATA = 4,
  MINE_SECRET_ACCESSIBLE = 5,
  MINE_SECRET_SYNCHRONIZABLE = 6,
  MINE_SECRET_ACCESS_GROUP = 7,
  MINE_SECRET_MATCH_GENERIC = 8,
  MINE_SECRET_SERVER = 9,
  MINE_SECRET_SECURITY_DOMAIN = 10,
  MINE_SECRET_PROTOCOL = 11,
  MINE_SECRET_AUTHENTICATION = 12,
  MINE_SECRET_PORT = 13,
  MINE_SECRET_PATH = 14,
  MINE_SECRET_LABEL = 15,
  MINE_SECRET_MATCH_LABEL = 16,
  MINE_SECRET_UPDATE_ACCOUNT = 17,
  MINE_SECRET_UPDATE_SERVICE = 18,
  MINE_SECRET_UPDATE_SERVER = 19,
  MINE_SECRET_UPDATE_SECURITY_DOMAIN = 20,
  MINE_SECRET_UPDATE_PROTOCOL = 21,
  MINE_SECRET_UPDATE_AUTHENTICATION = 22,
  MINE_SECRET_UPDATE_PORT = 23,
  MINE_SECRET_UPDATE_PATH = 24,
  MINE_SECRET_PERSISTENT_REF = 25
};
enum { MINE_SECRET_UTF8 = 1, MINE_SECRET_BYTES = 2, MINE_SECRET_BOOLEAN = 3, MINE_SECRET_UINT16 = 4 };
enum {
  MINE_SECRET_REF_ID_SIZE = 16, MINE_SECRET_REF_SIZE = 4 + MINE_SECRET_REF_ID_SIZE,
  MINE_SECRET_REF_GENERIC = 0x0001524d, MINE_SECRET_REF_INTERNET = 0x0101524d,
  MINE_SECRET_REF_PROTECTED = 0x02000000
};
static inline uint32_t mine_secret_reference_tag(uint32_t flags) {
  return (flags & MINE_SECRET_CLASS_INTERNET ? MINE_SECRET_REF_INTERNET : MINE_SECRET_REF_GENERIC) |
         (flags & MINE_SECRET_DATA_PROTECTION ? MINE_SECRET_REF_PROTECTED : 0);
}
/* LE request: u32 magic(0x4d534931), op, flags, field-count; each field is
 * u32 key, u32 type, u64 length, followed by length bytes (no padding).
 * Result: u32 magic(0x4d535231), u32 record-count; each record is u64 length
 * followed by u32 field-count and fields in the same typed format.
 * ADD/UPDATE data/generic fields are new values; COPY/DELETE generic is a
 * predicate. UPDATE uses MATCH_GENERIC/MATCH_LABEL and the ordinary identity
 * fields for predicates, with UPDATE_* fields for replacement identity values.
 * PERSISTENT_REF contains consecutive reference tokens for matching, or one
 * token in each result row. Each token is a LE class/namespace tag and random record ID.
 * The host never receives CF/ObjC/GLib objects or guest callbacks.
 */
int32_t mine_host_secret_request(const uint8_t *, uint64_t, uint64_t *, uint64_t *);
int32_t mine_host_secret_copy_result(uint64_t, uint8_t *, uint64_t);
void mine_host_secret_release_result(uint64_t);
#ifdef __cplusplus
}
#endif
