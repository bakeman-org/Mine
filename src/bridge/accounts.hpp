// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
struct mine_passwd;
struct group;
namespace mine {
int guest_getpasswd_r(uint32_t, const char *, mine_passwd *, char *, size_t, int *);
int guest_getgroup_r(uint32_t, const char *, group *, char *, size_t, group **);
}
