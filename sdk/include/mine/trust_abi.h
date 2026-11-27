/* SPDX-License-Identifier: MIT -- architecture-independent X.509 transport. */
#pragma once
#include <stdint.h>
struct mine_trust_der { const void *bytes; uint64_t length; };
enum {
    MINE_TRUST_ANCHORS_ONLY = 1, MINE_TRUST_VERIFY_DATE = 2,
    MINE_TRUST_NETWORK_FETCH = 4,
    MINE_TRUST_BASIC = 0, MINE_TRUST_TLS_SERVER = 1, MINE_TRUST_TLS_CLIENT = 2,
    MINE_TRUST_EXPIRED = 1, MINE_TRUST_FUTURE = 2, MINE_TRUST_HOSTNAME = 4,
    MINE_TRUST_UNTRUSTED = 8, MINE_TRUST_SIGNATURE = 16, MINE_TRUST_POLICY = 32,
    MINE_TRUST_REVOKED = 64, MINE_TRUST_REVOCATION_UNKNOWN = 128,
    MINE_TRUST_CERT_ROOT = 1, MINE_TRUST_CERT_ANCHOR = 2,
    /* copy_anchors records retain the provider's SSL trust constraints. */
    MINE_TRUST_ANCHOR_TLS_SERVER = 4, MINE_TRUST_ANCHOR_TLS_CLIENT = 8,
    MINE_TRUST_ANCHOR_UNRESTRICTED = 16,
    MINE_TRUST_ANCHOR_DENY_TLS_SERVER = 32, MINE_TRUST_ANCHOR_DENY_TLS_CLIENT = 64,
};
struct mine_trust_request {
    uint32_t size, flags;
    const struct mine_trust_der *certificates;
    uint64_t certificate_count;
    const struct mine_trust_der *anchors;
    uint64_t anchor_count;
    const char *hostname;
    int64_t verify_time;
    uint32_t purpose, reserved;
    const struct mine_trust_der *ocsp_responses;
    uint64_t ocsp_response_count;
    /* Each item is one serialized RFC 6962 SCT, not a TLS SCT list. */
    const struct mine_trust_der *scts;
    uint64_t sct_count;
    uint32_t action_flags, revocation_flags;
};
#define MINE_TRUST_REQUEST_V1_SIZE 64
#define MINE_TRUST_REQUEST_V2_SIZE 104
struct mine_trust_result {
    uint32_t size, failures;
    int32_t native_error, error_depth;
    uint32_t certificate_count, reserved;
    uint64_t packet_size;
};
/* Each packet entry is uint32_t DER length, uint32_t certificate flags,
 * followed by DER bytes. The caller owns the guest-allocated result packet. */
#ifdef __cplusplus
extern "C" {
#endif
int32_t mine_host_trust_evaluate(const struct mine_trust_request *, struct mine_trust_result *, void **);
/* Enumerates the verifier's default CAfile/CApath. The same owned DER record
 * format is returned; trust-purpose flags above apply only to this API. */
int32_t mine_host_trust_copy_anchors(struct mine_trust_result *, void **);
/* PKCS#12 input/output is copied bytes only. The caller clears and frees the
 * guest-allocated packet. It starts with key_bytes private-key DER, followed
 * by certificate_count {uint32 DER length,uint32 flags,DER bytes} records.
 * No OpenSSL pointer or callback crosses the ABI. */
struct mine_pkcs12_request {
    uint32_t size,flags;
    const void *encoded;
    uint64_t encoded_bytes;
    const char *password;
    uint64_t password_bytes;
};
struct mine_pkcs12_result {
    uint32_t size,key_type; /* 1 RSA, 2 elliptic curve */
    uint64_t key_bytes;
    uint32_t certificate_count,reserved;
    uint64_t packet_size;
};
int32_t mine_host_pkcs12_decode(const struct mine_pkcs12_request *,struct mine_pkcs12_result *,void **);
#ifdef __cplusplus
}
#endif
