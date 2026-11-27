/* SPDX-License-Identifier: MIT */
#include <ctype.h>
#include <errno.h>
#include <sched.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "allocation_log.h"

extern int mine_host_posix_memalign(void **, size_t, size_t);
extern int mine_host_nanosleep(long, long, long *, long *);
extern int mine_host_sched_yield(void);
extern int mine_host_remove(const char *);

typedef struct {
    unsigned char *base;
    size_t count, width;
    int (*compare)(const void *, const void *);
    unsigned workers;
} ParallelSort;

static void swapSortElements(unsigned char *left, unsigned char *right, size_t width) {
    if (left == right) return;
    while (width) {
        unsigned char buffer[64];
        size_t length = width < sizeof(buffer) ? width : sizeof(buffer);
        memcpy(buffer, left, length);
        memcpy(left, right, length);
        memcpy(right, buffer, length);
        width -= length;
        left += length;
        right += length;
    }
}

static void *sortPartition(void *context) {
    const ParallelSort task = *(ParallelSort *)context;
    if (task.count < 2) return NULL;
    if (task.workers <= 1 || task.count < 32768) {
        qsort(task.base, task.count, task.width, task.compare);
        return NULL;
    }
    size_t left = 0, next = 0, right = task.count - 1;
    unsigned char *pivot = task.base + right * task.width;
    swapSortElements(pivot, task.base + (task.count / 2) * task.width, task.width);
    while (next < right) {
        unsigned char *element = task.base + next * task.width;
        int order = task.compare(element, pivot);
        if (order < 0) {
            swapSortElements(element, task.base + left * task.width, task.width);
            left++;
            next++;
        } else if (order > 0) {
            right--;
            swapSortElements(element, task.base + right * task.width, task.width);
        } else next++;
    }
    swapSortElements(pivot, task.base + right * task.width, task.width);
    right++;
    ParallelSort lower = {task.base, left, task.width, task.compare, task.workers / 2};
    ParallelSort upper = {task.base + right * task.width, task.count - right, task.width,
                          task.compare, task.workers - lower.workers};
    if (lower.count < upper.count) { ParallelSort saved = lower; lower = upper; upper = saved; }
    if (upper.count < 4096) {
        qsort(upper.base, upper.count, upper.width, upper.compare);
        sortPartition(&lower);
        return NULL;
    }
    pthread_t worker;
    if (pthread_create(&worker, NULL, sortPartition, &lower)) {
        qsort(lower.base, lower.count, lower.width, lower.compare);
        qsort(upper.base, upper.count, upper.width, upper.compare);
        return NULL;
    }
    sortPartition(&upper);
    pthread_join(worker, NULL);
    return NULL;
}

void psort(void *base, size_t count, size_t width, int (*compare)(const void *, const void *)) {
    if (count < 2 || !width || count > SIZE_MAX / width || !base || !compare) return;
    long cpus = count < 32768 ? 1 : sysconf(_SC_NPROCESSORS_ONLN);
    unsigned workers = cpus <= 1 ? 1 : cpus > 8 ? 8 : (unsigned)cpus;
    ParallelSort task = {base, count, width, compare, workers};
    sortPartition(&task);
}

int abs(int value) {
    return value < 0 ? -value : value;
}
long labs(long value) {
    return value < 0 ? -value : value;
}
long long llabs(long long value) {
    return value < 0 ? -value : value;
}
void *bsearch(const void *key, const void *base, size_t count, size_t size,
               int (*compare)(const void *, const void *)) {
    const unsigned char *first = base;
    while (count) {
        size_t middle = count / 2;
        const void *candidate = first + middle * size;
        int order = compare(key, candidate);
        if (!order)
            return (void *)candidate;
        if (order < 0)
            count = middle;
        else {
            first = (const unsigned char *)candidate + size;
            count -= middle + 1;
        }
    }
    return NULL;
}
int posix_memalign(void **result, size_t alignment, size_t size) {
    int error = mine_host_posix_memalign(result, alignment, size);
    if (!error)
        mine_allocation_log(stack_logging_type_alloc, NULL, size, 0, (uintptr_t)*result);
    return error;
}
void *valloc(size_t size) {
    extern int getpagesize(void);
    void *p=NULL;int error=posix_memalign(&p,(size_t)getpagesize(),size);
    if(error)errno=error;
    return p;
}
int nanosleep(const struct timespec *requested, struct timespec *remaining) {
    if (!requested) {
        errno = EFAULT;
        return -1;
    }
    long seconds = 0, nanoseconds = 0;
    int error = mine_host_nanosleep(requested->tv_sec, requested->tv_nsec, &seconds, &nanoseconds);
    if (error == EINTR && remaining)
        *remaining = (struct timespec){seconds, nanoseconds};
    if (error)
        errno = error;
    return error ? -1 : 0;
}
int sched_yield(void) {
    int error = mine_host_sched_yield();
    if (error)
        errno = error;
    return error ? -1 : 0;
}
int remove(const char *path) {
    int error = mine_host_remove(path);
    if (error)
        errno = error;
    return error ? -1 : 0;
}

#include <search.h>
typedef int (*tree_compare)(const void *, const void *);
typedef void (*tree_visit)(const void *, VISIT, int);
extern void *mine_host_tsearch(const void *, void **, tree_compare);
extern void *mine_host_tfind(const void *, void *const *, tree_compare);
extern void *mine_host_tdelete(const void *, void **, tree_compare);
extern void mine_host_twalk(const void *, tree_visit);
void *tsearch(const void *key, void **root, tree_compare compare) {
    return mine_host_tsearch(key, root, compare);
}
void *tfind(const void *key, void *const *root, tree_compare compare) {
    return mine_host_tfind(key, root, compare);
}
void *tdelete(const void *key, void **root, tree_compare compare) {
    return mine_host_tdelete(key, root, compare);
}
void twalk(const void *root, tree_visit visit) {
    mine_host_twalk(root, visit);
}

int mergesort_b(void *base, size_t nel, size_t width, void *compar) {
    if (!nel)
        return 0;
    if (!base || !width || !compar) {
        errno = EINVAL;
        return -1;
    }
    int (*invoke)(void *, const void *, const void *) =
        *(int (**)(void *, const void *, const void *))((char *)compar + 16);
    unsigned char *bytes = base;
    unsigned char *temp = malloc(width);
    if (!temp) {
        errno = ENOMEM;
        return -1;
    }
    for (size_t i = 1; i < nel; ++i) {
        memcpy(temp, bytes + i * width, width);
        size_t j = i;
        while (j && invoke(compar, bytes + (j - 1) * width, temp) > 0) {
            memcpy(bytes + j * width, bytes + (j - 1) * width, width);
            --j;
        }
        memcpy(bytes + j * width, temp, width);
    }
    free(temp);
    return 0;
}
