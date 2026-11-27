/* SPDX-License-Identifier: MIT -- immutable snapshot, normalized POD only. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#define MINE_IFADDR_ADDRESS_MAX 128
struct mine_ifaddrs_info {uint32_t struct_size,reserved;uint64_t count,name_bytes;};
struct mine_ifaddr_record {
 uint64_t name_offset;
 uint32_t flags,reserved;
 uint32_t addr_length,netmask_length,dst_length,reserved2;
 unsigned char addr[128],netmask[128],dst[128];
};
#ifdef __cplusplus
extern "C" {
#endif
int mine_host_ifaddrs_create(uint64_t *,struct mine_ifaddrs_info *);
int mine_host_ifaddrs_copy(uint64_t,struct mine_ifaddr_record *,size_t,char *,size_t);
int mine_host_ifaddrs_release(uint64_t);
uint64_t mine_host_ifaddrs_live_snapshots(void);
#ifdef __cplusplus
}
static_assert(sizeof(mine_ifaddrs_info)==24);
static_assert(sizeof(mine_ifaddr_record)==416);
static_assert(offsetof(mine_ifaddr_record,addr)==32);
#endif
