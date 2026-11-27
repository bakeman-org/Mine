// SPDX-License-Identifier: MIT
#pragma once
#include "../../sdk/include/mine/ifaddrs_abi.h"
namespace mine {
// Status values are already Darwin errno numbers, not native errno or -1.
int guest_ifaddrs_create(uint64_t *, mine_ifaddrs_info *);
int guest_ifaddrs_copy(uint64_t, mine_ifaddr_record *, size_t, char *, size_t);
int guest_ifaddrs_release(uint64_t);
}
