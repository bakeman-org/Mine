/* SPDX-License-Identifier: MIT -- Darwin dnsinfo value ABI. */
#pragma once
#include <stdint.h>
#include <sys/socket.h>
#include <netinet/in.h>

#define DNSINFO_VERSION 20170629
#define DEFAULT_SEARCH_ORDER 200000
#define DNS_RESOLVER_FLAGS_REQUEST_A_RECORDS 0x0002
#define DNS_RESOLVER_FLAGS_REQUEST_AAAA_RECORDS 0x0004
#define DNS_RESOLVER_FLAGS_REQUEST_ALL_RECORDS 0x0006
#define DNS_RESOLVER_FLAGS_SCOPED 0x1000
#define DNS_RESOLVER_FLAGS_SERVICE_SPECIFIC 0x2000
#define DNS_RESOLVER_FLAGS_SUPPLEMENTAL 0x4000

/* The published ABI aligns every field to at most four bytes, including LP64
 * pointers. Pointer unions also retain the eight-byte slots on ILP32. */
#define DNS_PTR(type, name) union { type name; uint64_t _##name##_p; }
#define DNS_VAR(type, name) type name
#pragma pack(push, 4)
typedef struct { struct in_addr address, mask; } dns_sortaddr_t;
typedef struct {
    DNS_PTR(char *, domain);
    int32_t n_nameserver;
    DNS_PTR(struct sockaddr **, nameserver);
    uint16_t port;
    int32_t n_search;
    DNS_PTR(char **, search);
    int32_t n_sortaddr;
    DNS_PTR(dns_sortaddr_t **, sortaddr);
    DNS_PTR(char *, options);
    uint32_t timeout, search_order, if_index, flags, reach_flags, service_identifier;
    DNS_PTR(char *, cid);
    DNS_PTR(char *, if_name);
} dns_resolver_t;
typedef struct {
    int32_t n_resolver;
    DNS_PTR(dns_resolver_t **, resolver);
    int32_t n_scoped_resolver;
    DNS_PTR(dns_resolver_t **, scoped_resolver);
    uint64_t generation;
    int32_t n_service_specific_resolver;
    DNS_PTR(dns_resolver_t **, service_specific_resolver);
    uint32_t version;
} dns_config_t;
#pragma pack(pop)

#ifdef __cplusplus
extern "C" {
#endif
const char *dns_configuration_notify_key(void);
dns_config_t *dns_configuration_copy(void);
void dns_configuration_free(dns_config_t *);
#ifdef __cplusplus
}
#endif
