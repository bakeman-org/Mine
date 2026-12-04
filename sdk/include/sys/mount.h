/* SPDX-License-Identifier: MIT -- 64-bit Darwin filesystem statistics. */
#pragma once
#include <stdint.h>
#include <mine/file_abi.h>
typedef mine_fsid fsid_t;
struct statfs { MINE_STATFS_FIELDS };
#define MNT_LOCAL 0x1000
#define MNT_WAIT 1
#define MNT_NOWAIT 2
#define MNT_DWAIT 4
#define MNT_NOBLOCK 0x00020000
#define MNT_FORCE 0x00080000
#ifdef __cplusplus
extern "C" {
#endif
int fstatfs(int, struct statfs *) __asm__("_fstatfs$INODE64");
int statfs(const char *, struct statfs *) __asm__("_statfs$INODE64");
int getfsstat(struct statfs *, int, int) __asm__("_getfsstat$INODE64");
int getmntinfo(struct statfs **, int) __asm__("_getmntinfo$INODE64");
int fsctl(const char *, unsigned long, void *, unsigned int);
int unmount(const char *, int);
#ifdef __cplusplus
}
#endif
