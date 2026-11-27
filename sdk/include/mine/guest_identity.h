/* SPDX-License-Identifier: MIT -- process-wide selected execution compatibility profile. */
#ifndef MINE_GUEST_IDENTITY_H
#define MINE_GUEST_IDENTITY_H
#include <stdint.h>
/* Build-floor macros for Mine's own images. Process runtime identity is
 * selected from the main Mach-O / bundle minOS (see guest_target.cpp). */
#define MINE_GUEST_MAC_MAJOR 10
#define MINE_GUEST_MAC_MINOR 13
#define MINE_GUEST_MAC_PATCH 0
#define MINE_GUEST_DARWIN_MAJOR 17
#define MINE_GUEST_DARWIN_MINOR 0
#define MINE_GUEST_DARWIN_PATCH 0
#define MINE_GUEST_CF_VERSION 1443.13
#define MINE_GUEST_OSREVISION 199506
#define MINE_GUEST_STRING0(x) #x
#define MINE_GUEST_STRING(x) MINE_GUEST_STRING0(x)
#define MINE_GUEST_MAC_RELEASE MINE_GUEST_STRING(MINE_GUEST_MAC_MAJOR) "." MINE_GUEST_STRING(MINE_GUEST_MAC_MINOR) "." MINE_GUEST_STRING(MINE_GUEST_MAC_PATCH)
#define MINE_GUEST_DARWIN_RELEASE MINE_GUEST_STRING(MINE_GUEST_DARWIN_MAJOR) "." MINE_GUEST_STRING(MINE_GUEST_DARWIN_MINOR) "." MINE_GUEST_STRING(MINE_GUEST_DARWIN_PATCH)
#define MINE_GUEST_KERNEL_DESCRIPTION "Mine compatibility ABI " MINE_GUEST_MAC_RELEASE "; Darwin " MINE_GUEST_DARWIN_RELEASE "; x86_64"
struct mine_guest_identity {
 uint32_t struct_size,mac_major,mac_minor,mac_patch,darwin_major,darwin_minor,darwin_patch,os_revision;
 double cf_version;
 char sysname[16],release[32],machine[16],version[128],build[32];
};
#ifdef __cplusplus
extern "C" {
#endif
/* Borrowed immutable process-lifetime selection. Macros above describe the
 * build floor. The launcher selects the image's profile (or --guest-target)
 * before any guest initializer. */
const struct mine_guest_identity *mine_guest_identity_profile(void);
#ifdef __cplusplus
}
#endif
#endif
