/* SPDX-License-Identifier: MIT -- Fixed Darwin layouts used at the host boundary. */
#ifndef MINE_FILE_ABI_H
#define MINE_FILE_ABI_H
#include <stdint.h>
struct mine_flock64 { int64_t start, length; int32_t pid; int16_t type, whence; };
struct mine_file_time {
    int64_t seconds, nanoseconds;
};
/* Boot/session-scoped directory-entry identity, distinct from an inode. */
struct mine_file_reference {
    uint32_t size, version;
    uint64_t volume, link;
    uint32_t flags, reserved;
};
enum { MINE_FILE_REFERENCE_VERSION = 1, MINE_FILE_REFERENCE_DIRECTORY = 1,
       MINE_FILE_REFERENCE_PATH_CAPACITY = 4096 };
struct mine_stat64 {
    int32_t device;
    uint16_t mode, links;
    uint64_t inode;
    uint32_t uid, gid;
    int32_t rdevice;
    struct mine_file_time access, modification, change, birth;
    int64_t size, blocks;
    int32_t block_size;
    uint32_t flags, generation;
    int32_t spare;
    int64_t spare64[2];
};
struct mine_statvfs {
    uint64_t block_size, fragment_size;
    uint32_t blocks, blocks_free, blocks_available, files, files_free, files_available;
    uint64_t filesystem, flags, name_max;
};
typedef struct { int32_t val[2]; } mine_fsid;
#define MINE_STATFS_FIELDS uint32_t f_bsize; \
int32_t f_iosize; \
uint64_t f_blocks, f_bfree, f_bavail, f_files, f_ffree; \
mine_fsid f_fsid; \
uint32_t f_owner, f_type, f_flags, f_fssubtype; \
char f_fstypename[16], f_mntonname[1024], f_mntfromname[1024]; \
uint32_t f_flags_ext, f_reserved[7];
struct mine_statfs { MINE_STATFS_FIELDS };
struct mine_dirent64 {
    uint64_t inode, offset;
    uint16_t record_length, name_length;
    uint8_t type;
    char name[1024];
};
#define MINE_DIRECTORY_PREFIX_SIZE 136
#ifdef __cplusplus
extern "C" {
#endif
int mine_file_is_alias(const char *path);
int mine_file_upload_snapshot(int source, int destination, int staging_directory,
                              const uint64_t *cancel_generation, uint64_t generation);
int mine_file_set_birth_time(const char *, const struct mine_file_time *, unsigned nofollow);
int mine_file_set_immutable(const char *, unsigned enabled, unsigned nofollow);
/* Callers initialize size/version; creation does not follow a leaf symlink.
 * A reference remains resolvable independently of the creating URL/process.
 * path returns bytes including NUL, or -1/errno. NULL/0 queries that size. */
int mine_file_reference_create(const char *, struct mine_file_reference *);
long mine_file_reference_path(const struct mine_file_reference *, char *, uint64_t capacity);
// Logical Darwin attribute names use the host's user namespace. Returned data
// always belongs to the caller; size 0 queries the current byte count.
long mine_file_read_attribute(const char *path, const char *name, void *bytes,
                              uint64_t capacity, unsigned nofollow);
int mine_file_write_attribute(const char *path, const char *name, const void *bytes,
                              uint64_t size, unsigned nofollow);
int mine_file_remove_attribute(const char *path, const char *name, unsigned nofollow);
#ifdef __cplusplus
}
#endif
#endif
