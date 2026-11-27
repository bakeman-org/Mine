/* SPDX-License-Identifier: MIT -- independently declared public Darwin AF_UNIX ABI. */
#pragma once
#include <sys/socket.h>
struct sockaddr_un { uint8_t sun_len; sa_family_t sun_family; char sun_path[104]; };
#define SOL_LOCAL 0
#define LOCAL_PEERPID 0x002

#define LOCAL_PEERCRED 0x001
struct xucred { uint32_t cr_version;uid_t cr_uid;short cr_ngroups;unsigned short padding;gid_t cr_groups[16]; };
