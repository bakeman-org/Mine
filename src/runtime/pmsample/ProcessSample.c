/* SPDX-License-Identifier: MIT -- independent process identity adapter.
 * No Apple implementation, energy model, or guessed counter/flag mapping. */
#include <pmsample.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Native-observed private container prefix. Storage after this prefix is not
 * accessed by a caller; samples returned by get have the native 384B stride. */
struct pm_samples {
    int32_t count, capacity;
    uint64_t flags;
    pm_task_energy_data_t *values;
    void *private_tasks;
};
_Static_assert(sizeof(pm_task_energy_data_t) == 384, "native x86_64 sample size");
_Static_assert(offsetof(pm_task_energy_data_t, name) == 4, "native name offset");
_Static_assert(sizeof(struct pm_samples) == 32, "native container prefix");
_Static_assert(offsetof(struct pm_samples, values) == 16, "native get pointer");

static int fail(int error) { errno = error; return -1; }
static int supported(uint64_t flags) { return (flags & ~PM_SAMPLE_NAME) == 0; }

static int process_name(pid_t pid, char name[128]) {
    char path[4096];
    if (pid == getpid()) {
        unsigned int size = sizeof(path);
        if (_NSGetExecutablePath(path, &size)) return fail(ENAMETOOLONG);
    } else {
        char location[64];
        snprintf(location, sizeof(location), "/proc/%d/exe", pid);
        ssize_t size = readlink(location, path, sizeof(path) - 1);
        if (size < 0) {
            /* Kernel threads and inaccessible executable links can still have
             * a genuine readable comm name. Never substitute a made-up name. */
            snprintf(location, sizeof(location), "/proc/%d/comm", pid);
            int fd = open(location, O_RDONLY);
            if (fd < 0) return -1;
            do { size = read(fd, path, sizeof(path) - 1); } while (size < 0 && errno == EINTR);
            int error = errno;
            close(fd);
            if (size <= 0) return fail(size < 0 ? error : EIO);
            if (path[size - 1] == '\n') --size;
        }
        if ((size_t)size >= sizeof(path) - 1) return fail(ENAMETOOLONG);
        path[size] = '\0';
    }
    const char *base = strrchr(path, '/');
    base = base ? base + 1 : path;
    size_t length = strlen(base);
    if (length > 127) length = 127;
    memcpy(name, base, length);
    name[length] = '\0';
    return 0;
}

int pm_sample_pid_version(pid_t pid, pm_task_energy_data_t *output,
                          uint64_t mach_time, uint64_t flags) {
    (void)mach_time; /* No supported field uses the sampling instant. */
    if (!output) return fail(EFAULT);
    if (!supported(flags)) return fail(ENOTSUP);
    if (pid <= 0) return fail(pid == 0 ? ENOTSUP : EINVAL);
    pm_task_energy_data_t value;
    memset(&value, 0, sizeof(value));
    value.pid = pid;
    if ((flags & PM_SAMPLE_NAME) && process_name(pid, value.name)) return -1;
    memcpy(output, &value, sizeof(value));
    return 0;
}
int pm_sample_pid(pid_t p, pm_task_energy_data_t *v, uint64_t t, uint64_t f) {
    return pm_sample_pid_version(p, v, t, f);
}
int pm_sample_task_and_pid_version(task_t task, pid_t pid, pm_task_energy_data_t *v,
                                  uint64_t t, uint64_t f) {
    if (!v) return fail(EFAULT);
    if (!supported(f)) return fail(ENOTSUP);
    if (task != mach_task_self()) return fail(ENOTSUP);
    if (pid != getpid()) return fail(EINVAL);
    return pm_sample_pid_version(pid, v, t, f);
}
int pm_sample_task_and_pid(task_t s, pid_t p, pm_task_energy_data_t *v, uint64_t t, uint64_t f) {
    return pm_sample_task_and_pid_version(s, p, v, t, f);
}
int pm_sample_task_version(task_t s, pm_task_energy_data_t *v, uint64_t t, uint64_t f) {
    return pm_sample_task_and_pid_version(s, getpid(), v, t, f);
}
int pm_sample_task(task_t s, pm_task_energy_data_t *v, uint64_t t, uint64_t f) {
    return pm_sample_task_version(s, v, t, f);
}

pm_samples_t *pm_samples_init_version(uint64_t flags) {
    if (!supported(flags)) { errno = ENOTSUP; return NULL; }
    pm_samples_t *samples = calloc(1, sizeof(*samples));
    if (samples) samples->flags = flags;
    return samples;
}
pm_samples_t *pm_samples_init(uint64_t f) { return pm_samples_init_version(f); }
void pm_samples_destroy_version(pm_samples_t *s) {
    if (!s) return;
    free(s->values);
    free(s->private_tasks);
    free(s);
}
void pm_samples_destroy(pm_samples_t *s) { pm_samples_destroy_version(s); }
int pm_samples_num_tasks_version(const pm_samples_t *s) {
    return s ? s->count : fail(EINVAL);
}
int pm_samples_num_tasks(const pm_samples_t *s) { return pm_samples_num_tasks_version(s); }
pm_task_energy_data_t *pm_samples_get_version(pm_samples_t *s, int index) {
    return s && index >= 0 && index < s->count ? s->values + index : NULL;
}
pm_task_energy_data_t *pm_samples_get(pm_samples_t *s, int i) { return pm_samples_get_version(s, i); }
void *pm_samples_to_array_version(const pm_samples_t *s, pm_task_energy_data_t *out) {
    if (!s || (!out && s->count)) { errno = EINVAL; return NULL; }
    if (s->count) memcpy(out, s->values, (size_t)s->count * sizeof(*out));
    return out;
}
void *pm_samples_to_array(const pm_samples_t *s, pm_task_energy_data_t *out) {
    return pm_samples_to_array_version(s, out);
}

static int reserve(pm_samples_t *s, int count) {
    if (count <= s->capacity) return 0;
    size_t capacity = s->capacity ? (size_t)s->capacity * 2 : 32;
    if (capacity < (size_t)count) capacity = (size_t)count;
    if (capacity > INT_MAX || capacity > SIZE_MAX / sizeof(*s->values)) return fail(EOVERFLOW);
    void *p = realloc(s->values, capacity * sizeof(*s->values));
    if (!p) return -1;
    s->values = p;
    s->capacity = (int)capacity;
    return 0;
}
int pm_samples_copy_version(pm_samples_t *out, const pm_samples_t *source) {
    if (!out || !source) return fail(EINVAL);
    if (!supported(out->flags) || !supported(source->flags)) return fail(ENOTSUP);
    /* A destination cannot assert names absent from a source identity slice. */
    if (out->flags & ~source->flags) return fail(ENOTSUP);
    if (out == source) return source->count;
    if (reserve(out, source->count)) return -1;
    if (source->count) memcpy(out->values, source->values, (size_t)source->count * sizeof(*out->values));
    out->count = source->count;
    return out->count;
}
int pm_samples_copy(pm_samples_t *o, const pm_samples_t *s) { return pm_samples_copy_version(o, s); }

static int by_pid(const void *a, const void *b) {
    int32_t x = ((const pm_task_energy_data_t *)a)->pid;
    int32_t y = ((const pm_task_energy_data_t *)b)->pid;
    return (x > y) - (x < y);
}
int pm_samples_sample_version(pm_samples_t *out) {
    if (!out) return fail(EINVAL);
    if (!supported(out->flags)) return fail(ENOTSUP);
    DIR *directory = opendir("/proc");
    if (!directory) return -1;
    pm_samples_t next = {0};
    next.flags = out->flags;
    int error = 0;
    for (;;) {
        errno = 0;
        struct dirent *entry = readdir(directory);
        if (!entry) { error = errno; break; }
        char *end;
        errno = 0;
        long pid = strtol(entry->d_name, &end, 10);
        if (errno || !*entry->d_name || *end || pid <= 0 || pid > INT_MAX) continue;
        pm_task_energy_data_t value;
        if (pm_sample_pid_version((pid_t)pid, &value, 0, next.flags)) {
            /* A process may exit after /proc enumeration. Other failures are
             * real failures and leave the previous complete snapshot intact. */
            if (errno == ENOENT || errno == ESRCH) continue;
            error = errno; break;
        }
        if (next.count == INT_MAX || reserve(&next, next.count + 1)) {
            error = next.count == INT_MAX ? EOVERFLOW : errno; break;
        }
        next.values[next.count++] = value;
    }
    if (closedir(directory) && !error) error = errno;
    if (error) { free(next.values); return fail(error); }
    qsort(next.values, (size_t)next.count, sizeof(*next.values), by_pid);
    free(out->values);
    out->values = next.values;
    out->count = next.count;
    out->capacity = next.capacity;
    return out->count;
}
int pm_samples_sample(pm_samples_t *s) { return pm_samples_sample_version(s); }
int pm_samples_delta_version(const pm_samples_t *current, const pm_samples_t *previous,
                              pm_samples_t *out, unsigned int options) {
    /* The native default forwards option 1. Other option semantics have not
     * been calibrated and are not silently treated as equivalent. */
    if (options != 1) return fail(ENOTSUP);
    if (!current || !previous || !out) return fail(EINVAL);
    if (!supported(previous->flags) || !supported(current->flags) || !supported(out->flags))
        return fail(ENOTSUP);
    /* Native identity fields are copied from the current sample. There are
     * no supported cumulative counters to subtract. */
    return pm_samples_copy_version(out, current);
}
int pm_samples_delta(const pm_samples_t *a, const pm_samples_t *b, pm_samples_t *out) {
    return pm_samples_delta_version(a, b, out, 1);
}
