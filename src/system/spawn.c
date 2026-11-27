/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <limits.h>
#include <mine/spawn_abi.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>

struct FileActions {
    struct mine_spawn_action *entries;
    size_t count, capacity;
};

_Static_assert(POSIX_SPAWN_RESETIDS == MINE_SPAWN_RESETIDS &&
               POSIX_SPAWN_SETPGROUP == MINE_SPAWN_SETPGROUP &&
               POSIX_SPAWN_SETSIGDEF == MINE_SPAWN_SETSIGDEF &&
               POSIX_SPAWN_SETSIGMASK == MINE_SPAWN_SETSIGMASK &&
               POSIX_SPAWN_SETSID == MINE_SPAWN_SETSID &&
               POSIX_SPAWN_CLOEXEC_DEFAULT == MINE_SPAWN_CLOEXEC_DEFAULT, "Darwin spawn flag values");
_Static_assert(POSIX_SPAWN_NP_CSM_NOSMT == MINE_SPAWN_CSM_NOSMT &&
               POSIX_SPAWN_NP_CSM_TECS == MINE_SPAWN_CSM_TECS, "Darwin spawn mitigation values");

extern int mine_host_posix_spawn(pid_t *, const char *, int,
    const struct mine_spawn_action *, size_t, const struct mine_spawn_attributes *,
    char *const [], char *const []);
extern int mine_host_posix_spawn_csm(pid_t *, const char *, int,
    const struct mine_spawn_action *, size_t, const struct mine_spawn_attributes_csm *,
    char *const [], char *const []);

int posix_spawn_file_actions_init(posix_spawn_file_actions_t *actions) {
    if (!actions) return EINVAL;
    int saved = errno;
    *actions = calloc(1, sizeof(struct FileActions));
    errno = saved;
    return *actions ? 0 : ENOMEM;
}

int posix_spawn_file_actions_destroy(posix_spawn_file_actions_t *actions) {
    if (!actions || !*actions) return EINVAL;
    struct FileActions *value = *actions;
    for (size_t i = 0; i < value->count; ++i)
        free((void *)value->entries[i].path);
    free(value->entries);
    free(value);
    *actions = NULL;
    return 0;
}

static int append(posix_spawn_file_actions_t *actions, struct mine_spawn_action entry) {
    if (!actions || !*actions) return EINVAL;
    // Darwin's OPEN_MAX is independent of the host process limit.
    enum { DarwinOpenMax = 10240 };
    if (entry.fd < 0 || entry.fd >= DarwinOpenMax ||
        (entry.kind == MINE_SPAWN_DUP2 && (entry.target < 0 || entry.target >= DarwinOpenMax)))
        return EBADF;
    struct FileActions *value = *actions;
    if (value->count == value->capacity) {
        size_t capacity = value->capacity ? value->capacity * 2 : 8;
        if (capacity > SIZE_MAX / sizeof(*value->entries)) return ENOMEM;
        int saved = errno;
        struct mine_spawn_action *entries = realloc(value->entries, capacity * sizeof(*entries));
        errno = saved;
        if (!entries) return ENOMEM;
        value->entries = entries;
        value->capacity = capacity;
    }
    value->entries[value->count++] = entry;
    return 0;
}

int posix_spawn_file_actions_addclose(posix_spawn_file_actions_t *actions, int fd) {
    return append(actions, (struct mine_spawn_action){.kind=MINE_SPAWN_CLOSE, .fd=fd});
}

int posix_spawn_file_actions_adddup2(posix_spawn_file_actions_t *actions, int fd, int target) {
    return append(actions, (struct mine_spawn_action){.kind=MINE_SPAWN_DUP2, .fd=fd, .target=target});
}

int posix_spawn_file_actions_addinherit_np(posix_spawn_file_actions_t *actions, int fd) {
    return append(actions, (struct mine_spawn_action){.kind=MINE_SPAWN_INHERIT, .fd=fd});
}

int posix_spawn_file_actions_addopen(posix_spawn_file_actions_t *actions, int fd,
                                     const char *path, int flags, mode_t mode) {
    if (!path) return EINVAL;
    if (strnlen(path, PATH_MAX) == PATH_MAX) return ENAMETOOLONG;
    int saved = errno;
    char *copy = strdup(path);
    int error = copy ? append(actions, (struct mine_spawn_action){
        .kind=MINE_SPAWN_OPEN, .fd=fd, .flags=flags, .mode=mode, .path=copy}) : ENOMEM;
    if (error) free(copy);
    errno = saved;
    return error;
}

int posix_spawnattr_init(posix_spawnattr_t *attributes) {
    if (!attributes) return EINVAL;
    int saved = errno;
    *attributes = calloc(1, sizeof(struct mine_spawn_attributes_csm));
    errno = saved;
    return *attributes ? 0 : ENOMEM;
}

int posix_spawnattr_destroy(posix_spawnattr_t *attributes) {
    if (!attributes || !*attributes) return EINVAL;
    free(*attributes);
    *attributes = NULL;
    return 0;
}

#define SPAWN_ATTRIBUTE(NAME, TYPE, MEMBER) \
int posix_spawnattr_get##NAME(const posix_spawnattr_t *attributes, TYPE *out) { \
    if (!attributes || !*attributes || !out) return EINVAL; \
    *out = ((const struct mine_spawn_attributes *)*attributes)->MEMBER; \
    return 0; \
} \
int posix_spawnattr_set##NAME(posix_spawnattr_t *attributes, TYPE value) { \
    if (!attributes || !*attributes) return EINVAL; \
    ((struct mine_spawn_attributes *)*attributes)->MEMBER = value; \
    return 0; \
}
SPAWN_ATTRIBUTE(flags, short, flags)
SPAWN_ATTRIBUTE(pgroup, pid_t, process_group)
#undef SPAWN_ATTRIBUTE

int posix_spawnattr_getsigmask(const posix_spawnattr_t *attributes, sigset_t *out) {
    if (!attributes || !*attributes || !out) return EINVAL;
    *out = ((const struct mine_spawn_attributes *)*attributes)->signal_mask;
    return 0;
}

int posix_spawnattr_setsigmask(posix_spawnattr_t *attributes, const sigset_t *value) {
    if (!attributes || !*attributes || !value) return EINVAL;
    ((struct mine_spawn_attributes *)*attributes)->signal_mask = *value;
    return 0;
}

int posix_spawnattr_getsigdefault(const posix_spawnattr_t *attributes, sigset_t *out) {
    if (!attributes || !*attributes || !out) return EINVAL;
    *out = ((const struct mine_spawn_attributes *)*attributes)->signal_default;
    return 0;
}

int posix_spawnattr_setsigdefault(posix_spawnattr_t *attributes, const sigset_t *value) {
    if (!attributes || !*attributes || !value) return EINVAL;
    ((struct mine_spawn_attributes *)*attributes)->signal_default = *value;
    return 0;
}

int posix_spawnattr_set_csm_np(const posix_spawnattr_t *attributes, uint32_t flags) {
    if (!attributes || !*attributes || (flags & ~(POSIX_SPAWN_NP_CSM_ALL | MINE_SPAWN_CSM_MASK)))
        return EINVAL;
    struct mine_spawn_attributes_csm *value = *attributes;
    if (flags & POSIX_SPAWN_NP_CSM_ALL)
        flags |= MINE_SPAWN_CSM_MASK;
    value->mitigations |= flags & MINE_SPAWN_CSM_MASK;
    return 0;
}

int posix_spawnattr_setnosmt_np(const posix_spawnattr_t *attributes) {
    return posix_spawnattr_set_csm_np(attributes, POSIX_SPAWN_NP_CSM_NOSMT);
}

static int spawn(pid_t *pid, const char *file, int search, const posix_spawn_file_actions_t *actions,
                 const posix_spawnattr_t *attributes, char *const argv[], char *const envp[]) {
    if ((actions && !*actions) || (attributes && !*attributes)) return EINVAL;
    const struct FileActions *list = actions ? *actions : NULL;
    const struct mine_spawn_action *entries = list ? list->entries : NULL;
    const size_t count = list ? list->count : 0;
    const struct mine_spawn_attributes_csm *value = attributes ? *attributes : NULL;
    if (value && value->mitigations)
        return mine_host_posix_spawn_csm(pid, file, search, entries, count, value, argv, envp);
    return mine_host_posix_spawn(pid, file, search, entries, count, value ? &value->base : NULL, argv, envp);
}

int posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *actions,
                const posix_spawnattr_t *attributes, char *const argv[], char *const envp[]) {
    return spawn(pid, path, 0, actions, attributes, argv, envp);
}

int posix_spawnp(pid_t *pid, const char *file, const posix_spawn_file_actions_t *actions,
                 const posix_spawnattr_t *attributes, char *const argv[], char *const envp[]) {
    return spawn(pid, file, 1, actions, attributes, argv, envp);
}
