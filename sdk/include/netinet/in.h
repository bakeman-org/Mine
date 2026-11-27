/* SPDX-License-Identifier: MIT */
#pragma once
#include <sys/socket.h>
typedef uint32_t in_addr_t;
#define INADDR_NONE ((in_addr_t)0xffffffffU)
struct in_addr {
    uint32_t s_addr;
};
struct in6_addr {
    union { uint8_t __u6_addr8[16]; uint16_t __u6_addr16[8]; uint32_t __u6_addr32[4]; } __u6_addr;
} __attribute__((aligned(4)));
#define s6_addr __u6_addr.__u6_addr8
#define s6_addr16 __u6_addr.__u6_addr16
#define s6_addr32 __u6_addr.__u6_addr32
#define IN6_IS_ADDR_UNSPECIFIED(a) (!((a)->s6_addr32[0]|(a)->s6_addr32[1]|(a)->s6_addr32[2]|(a)->s6_addr32[3]))
#define IN6_IS_ADDR_LOOPBACK(a) (!((a)->s6_addr32[0]|(a)->s6_addr32[1]|(a)->s6_addr32[2]) && (a)->s6_addr32[3]==__builtin_bswap32(1u))
#define IN6ADDR_ANY_INIT      {{0}}
#define IN6ADDR_LOOPBACK_INIT {{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1}}
struct sockaddr_in {
    uint8_t sin_len;
    sa_family_t sin_family;
    uint16_t sin_port;
    struct in_addr sin_addr;
    char sin_zero[8];
};
struct sockaddr_in6 {
    uint8_t sin6_len;
    sa_family_t sin6_family;
    uint16_t sin6_port;
    uint32_t sin6_flowinfo;
    struct in6_addr sin6_addr;
    uint32_t sin6_scope_id;
};
#define IPPROTO_IP 0
#define IPPROTO_TCP 6
#define IPPROTO_UDP 17
#define IPPROTO_IPV6 41
#define IPV6_V6ONLY 27

#ifdef __cplusplus
extern "C" {
#endif
extern const struct in6_addr in6addr_any;
extern const struct in6_addr in6addr_loopback;
#ifdef __cplusplus
}
#endif
