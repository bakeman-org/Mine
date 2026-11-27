/* SPDX-License-Identifier: MIT -- Mine GSS bridge POD and primitive ABI. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#pragma pack(push, 2)
typedef struct {
    uint32_t length;
    void *elements;
} mine_gss_oid;
typedef struct {
    size_t count;
    mine_gss_oid *elements;
} mine_gss_oid_set;
typedef struct {
    size_t length;
    void *value;
} mine_gss_buffer;
typedef struct {
    uint32_t initiator_addrtype;
    mine_gss_buffer initiator_address;
    uint32_t acceptor_addrtype;
    mine_gss_buffer acceptor_address;
    mine_gss_buffer application_data;
} mine_gss_bindings;
#pragma pack(pop)
#ifdef __cplusplus
extern "C" {
#endif
uint32_t mine_host_gss_import_name(uint32_t *, const void *, const void *, void *);
uint32_t mine_host_gss_release_name(uint32_t *, void *);
uint32_t mine_host_gss_acquire_cred(uint32_t *, void *, uint32_t, const void *, int, void *, void *,
                                    uint32_t *);
uint32_t mine_host_gss_release_cred(uint32_t *, void *);
uint32_t mine_host_gss_init_sec_context(uint32_t *, void *, void *, void *, const void *, uint32_t, uint32_t,
                                        const void *, const void *, void *, void *, uint32_t *, uint32_t *);
uint32_t mine_host_gss_delete_sec_context(uint32_t *, void *, void *);
uint32_t mine_host_gss_display_status(uint32_t *, uint32_t, int, const void *, uint32_t *, void *);
uint32_t mine_host_gss_release_buffer(uint32_t *, void *);
#ifdef __cplusplus
}
#endif
