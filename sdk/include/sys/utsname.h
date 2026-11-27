/* SPDX-License-Identifier: MIT -- Darwin layout; kernel identity is host-backed. */
#pragma once
#define _SYS_NAMELEN 256
struct utsname {char sysname[_SYS_NAMELEN],nodename[_SYS_NAMELEN],release[_SYS_NAMELEN],version[_SYS_NAMELEN],machine[_SYS_NAMELEN];};
#ifdef __cplusplus
extern "C" {
#endif
int uname(struct utsname *);
#ifdef __cplusplus
}
#endif
