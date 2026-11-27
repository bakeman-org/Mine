/* SPDX-License-Identifier: MIT -- process network-namespace snapshot POD. */
#pragma once
#include <stdint.h>
#define MINE_PRIMARY_HAS_GATEWAY 1u
struct mine_primary_ipv4 { uint32_t flags, gateway_network_order; char interface_name[16]; };
#ifdef __cplusplus
extern "C" {
#endif
int mine_network_primary_ipv4(struct mine_primary_ipv4 *);
#ifdef __cplusplus
}
#endif

/* Versioned, process-network-namespace path snapshot. No native structs cross ABI. */
#define MINE_NETWORK_PATH_VERSION 1u
#define MINE_NETWORK_INTERFACE_LIMIT 4096u
#define MINE_NETWORK_IPV4 1u
#define MINE_NETWORK_IPV6 2u
#define MINE_NETWORK_DNS 4u
#define MINE_NETWORK_TYPE_OTHER 0u
#define MINE_NETWORK_TYPE_WIFI 1u
#define MINE_NETWORK_TYPE_CELLULAR 2u
#define MINE_NETWORK_TYPE_WIRED 3u
#define MINE_NETWORK_TYPE_LOOPBACK 4u
struct mine_network_interface { uint32_t index, type; char name[16]; };
struct mine_network_path { uint32_t version, satisfied, used_types, capabilities, count, reserved; };
#ifdef __cplusplus
extern "C" {
#endif
/* ERANGE leaves arrays untouched and reports required count in header. */
int mine_network_path_snapshot(struct mine_network_path *,struct mine_network_interface *,uint32_t);
/* A real nonblocking route/link/address netlink socket; caller owns and closes fd. */
int mine_network_events_open(void);
int mine_network_events_drain(int);
#ifdef __cplusplus
}
#endif
