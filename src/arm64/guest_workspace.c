/* SPDX-License-Identifier: MIT -- ARM64 workspace services for AppKit/CoreServices.
 *
 * src/system/workspace.c is the x86_64 guest half, and src/arm64/guest_platform.c
 * already covers the three entries Foundation uses (file/trash_item/volumes).
 * CoreServices' Files.m and LaunchServices.m additionally call open/reveal/trash/
 * eject and the volume monitor, so those are provided here over the same typed
 * mine_host_arm64_workspace_* handlers. Returned buffers belong to the ARM
 * guest allocator, exactly like the Foundation-facing wrappers.
 */
#include <stddef.h>
#include <stdint.h>
#include <errno.h>
#include <stdlib.h>
#include <sys/mount.h>
#include <mine/workspace_abi.h>

extern int mine_host_arm64_workspace_icon(const char *, int, void **, size_t *);
extern int mine_host_arm64_workspace_open(const char *);
extern int mine_host_arm64_workspace_reveal(const char *const *, size_t);
extern int mine_host_arm64_workspace_trash(const char *);
extern int mine_host_arm64_workspace_eject(const char *, int);
extern uintptr_t mine_host_arm64_workspace_monitor_open(void);
extern unsigned mine_host_arm64_workspace_monitor_poll(uintptr_t);
extern int mine_host_arm64_workspace_monitor_take_unmount(uintptr_t, char **, char **);
extern void mine_host_arm64_workspace_monitor_close(uintptr_t);
extern uintptr_t mine_host_arm64_workspace_spaces_open(void);
extern int mine_host_arm64_workspace_spaces_fd(uintptr_t);
extern void mine_host_arm64_workspace_spaces_close(uintptr_t);

int mine_workspace_icon(const char *value, int content_type, void **png, size_t *length) {
    return mine_host_arm64_workspace_icon(value, content_type, png, length);
}
int mine_workspace_open(const char *uri) {
    return mine_host_arm64_workspace_open(uri);
}
int mine_workspace_reveal(const char *const *uris, size_t count) {
    return mine_host_arm64_workspace_reveal(uris, count);
}
int mine_workspace_trash(const char *path) {
    return mine_host_arm64_workspace_trash(path);
}
int mine_workspace_eject(const char *path, int force) {
    return mine_host_arm64_workspace_eject(path, force);
}
void *mine_workspace_monitor_open(void) {
    return (void *)mine_host_arm64_workspace_monitor_open();
}
unsigned mine_workspace_monitor_poll(void *monitor) {
    return mine_host_arm64_workspace_monitor_poll((uintptr_t)monitor);
}
int mine_workspace_monitor_take_unmount(void *monitor, char **path, char **name) {
    return mine_host_arm64_workspace_monitor_take_unmount((uintptr_t)monitor, path, name);
}
void mine_workspace_monitor_close(void *monitor) {
    mine_host_arm64_workspace_monitor_close((uintptr_t)monitor);
}
void *mine_workspace_spaces_open(void) {
    return (void *)mine_host_arm64_workspace_spaces_open();
}
int mine_workspace_spaces_fd(void *monitor) {
    return mine_host_arm64_workspace_spaces_fd((uintptr_t)monitor);
}
void mine_workspace_spaces_close(void *monitor) {
    mine_host_arm64_workspace_spaces_close((uintptr_t)monitor);
}

/* Darwin caches one mount table and returns a pointer into it, advancing it only
 * when `advance` is nonzero. src/system/posix_abi.c does the same on x86_64; this
 * version allocates through the ARM guest allocator so the pointer the guest
 * receives is an ARM block it may walk. */
extern int mine_host_getmntinfo(struct statfs *, int);

static struct statfs *mine_mnt_table;
static int mine_mnt_capacity;

int getmntinfo(struct statfs **mntbufp, int flags) {
    (void)flags;
    if (!mntbufp) {
        errno = EFAULT;
        return -1;
    }
    if (!mine_mnt_table) {
        // Size the table by asking for a large fixed capacity: the adapter fills
        // what the real mount table holds and reports the count.
        const int capacity = 256;
        mine_mnt_table = calloc((size_t)capacity, sizeof(struct statfs));
        if (!mine_mnt_table) {
            errno = ENOMEM;
            return -1;
        }
        mine_mnt_capacity = capacity;
    }
    const int written = mine_host_getmntinfo(mine_mnt_table, mine_mnt_capacity);
    if (written < 0) {
        errno = EIO;
        return -1;
    }
    *mntbufp = mine_mnt_table;
    return written;
}
