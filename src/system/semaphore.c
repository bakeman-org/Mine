/* SPDX-License-Identifier: MIT -- Darwin counting semaphores over Linux shared/private futexes. */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <time.h>
#define MINE_DISPATCH_BACKEND_IMPL
#include <mine/dispatch_linux.h>
#if defined(__arm64__)
#define mine_host_dispatch_futex mine_host_arm64_dispatch_futex
#endif
extern int mine_host_dispatch_futex(uint32_t *, int, uint32_t, const struct timespec *, uint32_t *,
                                    uint32_t);
_Static_assert(sizeof(sem_t) == 4, "Darwin semaphore storage");
static int fail(int error) {
    errno = error;
    return -1;
}
enum { shared_bit = 1U << 30, name_capacity = 31 };
#define NAME_PREFIX "/dev/shm/mine.sem."
struct named_mapping {
    struct named_mapping *next;
    sem_t *address;
    dev_t device;
    ino_t inode;
    unsigned references;
};
static pthread_mutex_t mappings_lock = PTHREAD_MUTEX_INITIALIZER;
static struct named_mapping *mappings;

// XNU treats the short semaphore name as an opaque key. Encoding its bytes
// preserves the identity of names containing slashes without traversing dirs.
static int named_path(const char *name, char *path) {
    if (!name || !*name) return fail(EINVAL);
    size_t length = strnlen(name, name_capacity);
    if (length == name_capacity) return fail(ENAMETOOLONG);
    static const char hex[] = "0123456789abcdef";
    memcpy(path, NAME_PREFIX, sizeof(NAME_PREFIX) - 1);
    char *out = path + sizeof(NAME_PREFIX) - 1;
    for (size_t i = 0; i < length; ++i) {
        unsigned char c = (unsigned char)name[i];
        *out++ = hex[c >> 4];
        *out++ = hex[c & 15];
    }
    *out = 0;
    return 0;
}

static int create_named(const char *path, mode_t mode, unsigned value) {
    if (value > SEM_VALUE_MAX) return fail(EINVAL);
    // Publish the initialized inode in one link operation so another opener
    // can never observe an empty file, even if its creator exits mid-call.
    char temporary[80];
    int fd;
    do {
        snprintf(temporary, sizeof(temporary), "/dev/shm/.mine-sem-%08x%08x", arc4random(), arc4random());
        fd = open(temporary, O_RDWR | O_CLOEXEC | O_CREAT | O_EXCL, mode & 0777);
    } while (fd < 0 && errno == EEXIST);
    if (fd < 0) return -1;
    sem_t initial = shared_bit | value;
    ssize_t written;
    do { written = pwrite(fd, &initial, sizeof(initial), 0); } while (written < 0 && errno == EINTR);
    int error = written == sizeof(initial) ? 0 : written < 0 ? errno : EIO;
    if (!error && link(temporary, path)) error = errno;
    unlink(temporary);
    if (error) {
        close(fd);
        return fail(error);
    }
    return fd;
}

static sem_t *map_named(int fd) {
    struct stat info;
    if (fstat(fd, &info)) return SEM_FAILED;
    if (!S_ISREG(info.st_mode) || info.st_size != sizeof(sem_t)) {
        fail(EINVAL);
        return SEM_FAILED;
    }
    pthread_mutex_lock(&mappings_lock);
    for (struct named_mapping *m = mappings; m; m = m->next) {
        if (m->device == info.st_dev && m->inode == info.st_ino) {
            ++m->references;
            pthread_mutex_unlock(&mappings_lock);
            return m->address;
        }
    }
    struct named_mapping *m = malloc(sizeof(*m));
    sem_t *address = SEM_FAILED;
    if (m) {
        address = mmap(NULL, sizeof(*address), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        if (address != MAP_FAILED) {
            *m = (struct named_mapping){mappings, address, info.st_dev, info.st_ino, 1};
            mappings = m;
        } else {
            free(m);
        }
    }
    int error = errno;
    pthread_mutex_unlock(&mappings_lock);
    if (address == SEM_FAILED) errno = error;
    return address;
}

sem_t *sem_open(const char *name, int flags, ...) {
    char path[sizeof(NAME_PREFIX) + 2 * name_capacity];
    if (named_path(name, path)) return SEM_FAILED;
    mode_t mode = 0;
    unsigned value = 0;
    if (flags & O_CREAT) {
        va_list args;
        va_start(args, flags);
        mode = (mode_t)va_arg(args, int);
        value = va_arg(args, unsigned);
        va_end(args);
    }
    int fd;
    for (;;) {
        if ((flags & (O_CREAT | O_EXCL)) != (O_CREAT | O_EXCL)) {
            fd = open(path, O_RDWR | O_NOFOLLOW | O_CLOEXEC);
            if (fd >= 0 || !(flags & O_CREAT) || errno != ENOENT) break;
        }
        fd = create_named(path, mode, value);
        if (fd >= 0 || errno != EEXIST || (flags & O_EXCL)) break;
    }
    if (fd < 0) return SEM_FAILED;
    sem_t *address = map_named(fd);
    int error = errno;
    close(fd);
    if (address == SEM_FAILED) errno = error;
    return address;
}

int sem_close(sem_t *address) {
    pthread_mutex_lock(&mappings_lock);
    struct named_mapping **entry = &mappings;
    while (*entry && (*entry)->address != address) entry = &(*entry)->next;
    struct named_mapping *m = *entry;
    if (!m) {
        pthread_mutex_unlock(&mappings_lock);
        return fail(EINVAL);
    }
    if (--m->references == 0) {
        *entry = m->next;
        munmap(m->address, sizeof(*m->address));
        free(m);
    }
    pthread_mutex_unlock(&mappings_lock);
    return 0;
}

int sem_unlink(const char *name) {
    char path[sizeof(NAME_PREFIX) + 2 * name_capacity];
    return named_path(name, path) ? -1 : unlink(path);
}

static int futex_scope(int word) {
    return (word & shared_bit) ? 0 : FUTEX_PRIVATE_FLAG;
}

int sem_init(sem_t *semaphore, int shared, unsigned value) {
    if (!semaphore || value > SEM_VALUE_MAX)
        return fail(EINVAL);
    __atomic_store_n(semaphore, (shared ? shared_bit : 0) | (int)value, __ATOMIC_RELEASE);
    return 0;
}
int sem_destroy(sem_t *semaphore) {
    if (!semaphore) return fail(EINVAL);
    int word = __atomic_exchange_n(semaphore, INT_MIN, __ATOMIC_ACQ_REL);
    if (word < 0) return fail(EINVAL);
    mine_host_dispatch_futex((uint32_t *)semaphore, FUTEX_WAKE | futex_scope(word), INT_MAX,
                             NULL, NULL, 0);
    return 0;
}
int sem_trywait(sem_t *semaphore) {
    if (!semaphore)
        return fail(EINVAL);
    int value = __atomic_load_n(semaphore, __ATOMIC_ACQUIRE);
    for (;;) {
        if (value < 0)
            return fail(EINVAL);
        if (!(value & ~shared_bit))
            return fail(EAGAIN);
        if (__atomic_compare_exchange_n(semaphore, &value, value - 1, 0, __ATOMIC_ACQUIRE,
                                        __ATOMIC_RELAXED))
            return 0;
    }
}
static int wait_until(sem_t *semaphore, const struct timespec *absolute) {
    for (;;) {
#if !defined(__arm64__)
        pthread_testcancel();
#endif
        if (!sem_trywait(semaphore))
            return 0;
        if (errno != EAGAIN)
            return -1;
        int zero = __atomic_load_n(semaphore, __ATOMIC_RELAXED) & shared_bit;
        if (absolute && (absolute->tv_sec < 0 || absolute->tv_nsec < 0 || absolute->tv_nsec >= 1000000000))
            return fail(EINVAL);
#if defined(__arm64__)
        // Realtime absolute futex waits honor changes to the system clock
        // without polling or reading the clock before each wait.
        int operation = futex_scope(zero) | (absolute ? FUTEX_WAIT_BITSET | FUTEX_CLOCK_REALTIME : FUTEX_WAIT);
        int result = mine_host_dispatch_futex((uint32_t *)semaphore, operation, zero, absolute, NULL, UINT32_MAX);
#else
        struct timespec delay = {0, 10000000};
        if (absolute) {
            struct timespec now;
            if (clock_gettime(CLOCK_REALTIME, &now))
                return -1;
            if (absolute->tv_sec < now.tv_sec ||
                (absolute->tv_sec == now.tv_sec && absolute->tv_nsec <= now.tv_nsec))
                return fail(ETIMEDOUT);
            struct timespec remaining = {absolute->tv_sec - now.tv_sec,
                                         absolute->tv_nsec - now.tv_nsec};
            if (remaining.tv_nsec < 0) {
                --remaining.tv_sec;
                remaining.tv_nsec += 1000000000L;
            }
            if (!remaining.tv_sec && remaining.tv_nsec < delay.tv_nsec)
                delay = remaining;
        }
        int result = mine_host_dispatch_futex((uint32_t *)semaphore, FUTEX_WAIT | futex_scope(zero),
                                              zero, &delay, NULL, 0);
        if (result < 0 && errno == ETIMEDOUT) continue;
#endif
        if (result < 0 && errno != EAGAIN)
            return -1;
    }
}
int sem_wait(sem_t *semaphore) {
    return wait_until(semaphore, NULL);
}
int sem_timedwait(sem_t *semaphore, const struct timespec *absolute) {
    if (!absolute)
        return fail(EINVAL);
    return wait_until(semaphore, absolute);
}
int sem_post(sem_t *semaphore) {
    if (!semaphore)
        return fail(EINVAL);
    int value = __atomic_load_n(semaphore, __ATOMIC_RELAXED);
    for (;;) {
        if (value < 0)
            return fail(EINVAL);
        if ((value & ~shared_bit) == SEM_VALUE_MAX)
            return fail(EOVERFLOW);
        if (__atomic_compare_exchange_n(semaphore, &value, value + 1, 0, __ATOMIC_RELEASE,
                                        __ATOMIC_RELAXED))
            break;
    }
    return mine_host_dispatch_futex((uint32_t *)semaphore, FUTEX_WAKE | futex_scope(value), 1,
                                    NULL, NULL, 0) < 0 ? -1 : 0;
}
int sem_getvalue(sem_t *semaphore, int *value) {
    if (!semaphore || !value)
        return fail(EINVAL);
    int current = __atomic_load_n(semaphore, __ATOMIC_ACQUIRE);
    if (current < 0)
        return fail(EINVAL);
    *value = current & ~shared_bit;
    return 0;
}
