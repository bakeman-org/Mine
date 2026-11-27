/* SPDX-License-Identifier: MIT */
#include <sys/attr.h>
#include <dlfcn.h>
#include <stddef.h>

#if defined(__arm64__)
#define mine_host_searchfs mine_host_arm64_searchfs
#endif
extern int mine_host_searchfs(const char *, const struct fssearchblock *, unsigned long *,
                             unsigned long, unsigned long, struct searchstate *);
// Also expose this registration ABI in libHost's automatically discovered
// import catalog; CoreServices owns its UTI declaration serialization.
extern int mine_host_searchfs_set_packages(const char *, size_t);

_Static_assert(sizeof(struct fssearchblock) == 104, "Darwin LP64 fssearchblock");
_Static_assert(offsetof(struct fssearchblock, searchparams1) == 48, "Darwin search bounds");
_Static_assert(sizeof(struct searchstate) == 556, "Darwin searchstate");

int searchfs(const char *path, struct fssearchblock *block, unsigned long *matches,
             unsigned long encoding, unsigned long options, struct searchstate *state) {
    if (options & SRCHFS_SKIPPACKAGES) {
        // LaunchServices configures the kernel's package-extension table on
        // Darwin. The same declaration graph configures Mine's host traversal.
        // libSystem has no hard dependency on CoreServices.
        void (*synchronize)(void) = dlsym(RTLD_DEFAULT, "MineUTTypeSynchronizeSearchPackages");
        if (synchronize) synchronize();
    }
    return mine_host_searchfs(path, block, matches, encoding, options, state);
}
