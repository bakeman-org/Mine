/* SPDX-License-Identifier: MIT -- public Darwin link-address ABI subset. */
#pragma once
#include <sys/types.h>
#include <sys/socket.h>
#ifndef AF_LINK
#define AF_LINK 18
#endif
struct sockaddr_dl {
 unsigned char sdl_len,sdl_family;
 unsigned short sdl_index;
 unsigned char sdl_type,sdl_nlen,sdl_alen,sdl_slen;
 char sdl_data[12];
};
#define LLADDR(s) ((char *)(s)->sdl_data+(s)->sdl_nlen)
