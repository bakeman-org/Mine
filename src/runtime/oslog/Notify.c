/* SPDX-License-Identifier: MIT */
#include <notify.h>
#include <CommonCrypto/CommonDigest.h>
#include <Block.h>
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <libkern/OSThermalNotification.h>
#include <mine/thermal.h>
#include <mine/resolver_abi.h>
#include <dnsinfo.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct NotifyName NotifyName;
typedef struct Registration Registration;
typedef struct Watcher Watcher;
typedef struct NotifyFile NotifyFile;

typedef struct { uint64_t sequence, state; } NotifyRecord;
struct NotifyName {
    NotifyName *next;
    Registration *registrations;
    Watcher *watcher;
    char *text;
    int fd;
    unsigned references, subscribers;
    bool thermal, havePressure, resolver, haveResolver, resolverAvailable;
    NotifyRecord local;
};
struct Registration {
    Registration *next, *sameName;
    NotifyName *name;
    dispatch_queue_t queue;
    notify_handler_t handler;
    NotifyFile *file;
    uint64_t lastCheck, lastDelivery;
    int token;
    unsigned references, suspensions;
    bool firstCheck, pending, queued, cancelled;
};
struct NotifyFile {
    NotifyFile *next;
    int reader, writer;
    unsigned references;
};
struct Watcher {
    NotifyName *name;
    dispatch_source_t source;
};

static pthread_mutex_t registryLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_once_t initOnce = PTHREAD_ONCE_INIT;
static NotifyName *names;
static Registration *tokens;
static NotifyFile *files;
static unsigned nextToken = 1;

static void prepareFork(void) { pthread_mutex_lock(&registryLock); }
static void parentFork(void) { pthread_mutex_unlock(&registryLock); }
static void childFork(void) {
    for (NotifyName *name = names; name; name = name->next)
        if (name->fd >= 0) close(name->fd);
    for (NotifyFile *file = files; file; file = file->next) {
        close(file->reader);
        close(file->writer);
    }
    files = NULL;
    names = NULL;
    tokens = NULL;
    pthread_mutex_unlock(&registryLock);
}
static void initialize(void) {
    /* Register the resolver's fork lock first. Fork preparation then takes
     * registryLock before resolverVersionLock, just like accessRecord. */
    mine_resolver_snapshot_version(NULL,NULL);
    pthread_atfork(prepareFork, parentFork, childFork);
}

static bool validName(const char *name) { return name && *name && strnlen(name, 1025) <= 1024; }
static bool canAccess(const char *name, bool write) {
    uid_t uid = geteuid();
    if (write && !strncmp(name, "com.apple.system.", 17) && uid) return false;
    if (!strncmp(name, "user.uid.", 9)) {
        const char *start = name + 9;
        char *end;
        unsigned long owner = strtoul(start, &end, 10);
        if (end != start && (!*end || *end == '.') && owner != uid) return false;
    }
    return true;
}

static int recordFile(const char *name) {
    char path[64];
    uid_t owner = geteuid();
    snprintf(path, sizeof(path), "/tmp/.mine-notify-%u", (unsigned)owner);
    if (mkdir(path, 0700) < 0 && errno != EEXIST) return -1;
    int directory = open(path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC);
    if (directory < 0) return -1;
    struct stat info;
    if (fstat(directory, &info) < 0 || info.st_uid != owner || (info.st_mode & 077)) {
        close(directory); errno = EACCES; return -1;
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    if (!CC_SHA256(name, (CC_LONG)strlen(name), digest)) { close(directory); errno = EIO; return -1; }
    const char hex[] = "0123456789abcdef";
    char entry[2 * CC_SHA256_DIGEST_LENGTH + 1];
    for (size_t i = 0; i < sizeof(digest); ++i) {
        entry[2 * i] = hex[digest[i] >> 4];
        entry[2 * i + 1] = hex[digest[i] & 15];
    }
    entry[sizeof(entry) - 1] = 0;
    int fd = openat(directory, entry, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0600);
    int saved = errno;
    close(directory);
    if (fd < 0) { errno = saved; return -1; }
    if (fstat(fd, &info) < 0 || !S_ISREG(info.st_mode) || info.st_uid != owner || (info.st_mode & 077) || info.st_nlink != 1) {
        close(fd); errno = EACCES; return -1;
    }
    return fd;
}

static void readThermal(NotifyName *name, NotifyRecord *output) {
    uint64_t pressure;
    if (mine_read_thermal_pressure(&pressure)) {
        if (name->havePressure && name->local.state != pressure) ++name->local.sequence;
        name->local.state = pressure;
        name->havePressure = true;
    }
    *output = name->local;
}

static void readResolver(NotifyName *name, NotifyRecord *output) {
    uint64_t generation;
    name->resolverAvailable=mine_resolver_snapshot_version(NULL,&generation)==0;
    if(name->haveResolver && name->local.state!=generation)++name->local.sequence;
    name->local.state=generation;
    name->haveResolver=true;
    *output=name->local;
}

// The registry serializes same-process access. The file lock serializes different open descriptions.
static uint32_t accessRecord(NotifyName *name, NotifyRecord *result, bool post, const uint64_t *state) {
    if (name->resolver) {
        if (post || state) return NOTIFY_STATUS_NOT_AUTHORIZED;
        readResolver(name, result);
        return NOTIFY_STATUS_OK;
    }
    if (name->thermal) {
        if (post || state) return NOTIFY_STATUS_NOT_AUTHORIZED;
        readThermal(name, result);
        return NOTIFY_STATUS_OK;
    }
    if (name->fd < 0) {
        if (post) ++name->local.sequence;
        if (state) name->local.state = *state;
        *result = name->local;
        return NOTIFY_STATUS_OK;
    }
    bool writing = post || state;
    int error;
    do { error = flock(name->fd, writing ? LOCK_EX : LOCK_SH); } while (error < 0 && errno == EINTR);
    if (error < 0) return NOTIFY_STATUS_FAILED;
    NotifyRecord record = {0};
    ssize_t count;
    do { count = pread(name->fd, &record, sizeof(record), 0); } while (count < 0 && errno == EINTR);
    uint32_t status = NOTIFY_STATUS_FAILED;
    if (!count || count == sizeof(record)) {
        if (post) ++record.sequence;
        if (state) record.state = *state;
        if (writing) {
            do { count = pwrite(name->fd, &record, sizeof(record), 0); } while (count < 0 && errno == EINTR);
        }
        if (!writing || count == sizeof(record)) { *result = record; status = NOTIFY_STATUS_OK; }
    }
    do { error = flock(name->fd, LOCK_UN); } while (error < 0 && errno == EINTR);
    return status;
}

static NotifyName *retainName(const char *text) {
    for (NotifyName *name = names; name; name = name->next)
        if (!strcmp(text, name->text)) { ++name->references; return name; }
    NotifyName *name = calloc(1, sizeof(*name));
    if (!name) return NULL;
    name->fd = -1;
    name->text = strdup(text);
    if (!name->text) { free(name); return NULL; }
    name->thermal = !strcmp(text, kOSThermalNotificationPressureLevelName);
    name->resolver = !strcmp(text, dns_configuration_notify_key());
    if (!name->thermal && !name->resolver && strncmp(text, "self.", 5) && (name->fd = recordFile(text)) < 0) {
        int saved = errno;
        free(name->text); free(name); errno = saved;
        return NULL;
    }
    name->references = 1;
    name->next = names;
    names = name;
    return name;
}
static void releaseName(NotifyName *name) {
    if (--name->references) return;
    NotifyName **slot = &names;
    while (*slot != name) slot = &(*slot)->next;
    *slot = name->next;
    if (name->fd >= 0) close(name->fd);
    free(name->text);
    free(name);
}

static Registration **findToken(int token) {
    Registration **slot = &tokens;
    while (*slot && (*slot)->token != token) slot = &(*slot)->next;
    return slot;
}
static uint32_t retainFile(int *output, int flags, NotifyFile **result) {
    if (flags & NOTIFY_REUSE) {
        for (NotifyFile *file = files; file; file = file->next) {
            if (file->reader != *output) continue;
            ++file->references;
            *result = file;
            return NOTIFY_STATUS_OK;
        }
        return NOTIFY_STATUS_INVALID_FILE;
    }
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) return NOTIFY_STATUS_FAILED;
    NotifyFile *file = calloc(1, sizeof(*file));
    if (!file || fcntl(pair[0], F_SETFD, FD_CLOEXEC) || fcntl(pair[1], F_SETFD, FD_CLOEXEC)) {
        close(pair[0]);
        close(pair[1]);
        free(file);
        return NOTIFY_STATUS_FAILED;
    }
    file->reader = pair[0];
    file->writer = pair[1];
    file->references = 1;
    file->next = files;
    files = *result = file;
    return NOTIFY_STATUS_OK;
}
static void releaseFile(NotifyFile *file) {
    if (!file || --file->references) return;
    NotifyFile **slot = &files;
    while (*slot != file) slot = &(*slot)->next;
    *slot = file->next;
    close(file->reader);
    close(file->writer);
    free(file);
}
static void destroyRegistration(Registration *registration) {
    if (!registration) return;
    if (registration->handler) Block_release(registration->handler);
    if (registration->queue) dispatch_release(registration->queue);
    free(registration);
}
static void deliver(void *);
static void schedule(Registration *registration) {
    if (registration->queued || !registration->pending || registration->suspensions || registration->cancelled) return;
    if (registration->file) {
        uint32_t message = htonl((uint32_t)registration->token);
        ssize_t count;
        do {
            count = send(registration->file->writer, &message, sizeof(message), MSG_DONTWAIT | MSG_NOSIGNAL);
        } while (count < 0 && errno == EINTR);
        registration->pending = false;
        return;
    }
    registration->queued = true;
    ++registration->references;
    dispatch_async_f(registration->queue, registration, deliver);
}
static void deliver(void *data) {
    Registration *registration = data;
    pthread_mutex_lock(&registryLock);
    bool run = registration->pending && !registration->suspensions && !registration->cancelled;
    if (run) registration->pending = false;
    pthread_mutex_unlock(&registryLock);
    if (run) registration->handler(registration->token);
    pthread_mutex_lock(&registryLock);
    registration->queued = false;
    schedule(registration);
    bool release = !--registration->references;
    pthread_mutex_unlock(&registryLock);
    if (release) destroyRegistration(registration);
}
static void updateDeliveries(NotifyName *name, uint64_t sequence) {
    for (Registration *item = name->registrations; item; item = item->sameName) {
        if ((!item->handler && !item->file) || item->lastDelivery == sequence) continue;
        item->lastDelivery = sequence;
        item->pending = true;
        schedule(item);
    }
}
static void inspectWatch(void *data) {
    Watcher *watch = data;
    pthread_mutex_lock(&registryLock);
    NotifyRecord record;
    if (watch->name->watcher == watch && !accessRecord(watch->name, &record, false, NULL))
        updateDeliveries(watch->name, record.sequence);
    pthread_mutex_unlock(&registryLock);
}
static void freeWatch(void *data) {
    Watcher *watch = data;
    pthread_mutex_lock(&registryLock);
    releaseName(watch->name);
    pthread_mutex_unlock(&registryLock);
    free(watch);
}
static bool startWatch(NotifyName *name) {
    if (name->watcher || (name->fd < 0 && !name->thermal && !name->resolver)) return true;
    Watcher *watch = malloc(sizeof(*watch));
    if (!watch) return false;
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    watch->source = (name->thermal || name->resolver) ? dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue) :
        dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)name->fd, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND, queue);
    if (!watch->source) { free(watch); return false; }
    watch->name = name;
    name->watcher = watch;
    ++name->references;
    dispatch_set_context(watch->source, watch);
    dispatch_source_set_event_handler_f(watch->source, inspectWatch);
    dispatch_source_set_registration_handler_f(watch->source, inspectWatch);
    dispatch_source_set_cancel_handler_f(watch->source, freeWatch);
    if (name->thermal || name->resolver)
        dispatch_source_set_timer(watch->source, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, NSEC_PER_SEC / 10);
    dispatch_resume(watch->source);
    return true;
}
static void stopWatch(NotifyName *name) {
    Watcher *watch = name->watcher;
    if (!watch) return;
    name->watcher = NULL;
    dispatch_source_cancel(watch->source);
    dispatch_release(watch->source);
}

static uint32_t registerName(const char *text, int *output, dispatch_queue_t queue, notify_handler_t handler,
                             int *descriptor, int flags) {
    if (!output) return NOTIFY_STATUS_INVALID_TOKEN;
    *output = NOTIFY_TOKEN_INVALID;
    if (!validName(text)) return NOTIFY_STATUS_INVALID_NAME;
    if (!canAccess(text, false)) return NOTIFY_STATUS_NOT_AUTHORIZED;
    pthread_once(&initOnce, initialize);
    Registration *registration = calloc(1, sizeof(*registration));
    if (!registration) return NOTIFY_STATUS_FAILED;
    if (handler) {
        registration->handler = Block_copy(handler);
        if (!registration->handler) { free(registration); return NOTIFY_STATUS_FAILED; }
        registration->queue = queue;
        dispatch_retain(queue);
    }
    pthread_mutex_lock(&registryLock);
    NotifyName *name = retainName(text);
    NotifyRecord record;
    uint32_t status = name ? accessRecord(name, &record, false, NULL) : NOTIFY_STATUS_FAILED;
    if (!status && descriptor) status = retainFile(descriptor, flags, &registration->file);
    if (!status && (handler || descriptor) && !startWatch(name)) status = NOTIFY_STATUS_FAILED;
    if (!status) {
        do { registration->token = (int)(nextToken++ & INT_MAX); } while (*findToken(registration->token));
        registration->name = name;
        registration->firstCheck = true;
        registration->lastCheck = registration->lastDelivery = record.sequence;
        registration->references = 1;
        registration->next = tokens;
        registration->sameName = name->registrations;
        tokens = name->registrations = registration;
        if (handler || descriptor) ++name->subscribers;
        if (descriptor) *descriptor = registration->file->reader;
        *output = registration->token;
    } else {
        releaseFile(registration->file);
        if (name) releaseName(name);
    }
    pthread_mutex_unlock(&registryLock);
    if (status) destroyRegistration(registration);
    return status;
}
uint32_t notify_register_check(const char *name, int *output) { return registerName(name, output, NULL, NULL, NULL, 0); }
uint32_t notify_register_file_descriptor(const char *name, int *descriptor, int flags, int *output) {
    if (!descriptor || !output) return NOTIFY_STATUS_NULL_INPUT;
    if (flags & ~NOTIFY_REUSE) return NOTIFY_STATUS_INVALID_REQUEST;
    if (!(flags & NOTIFY_REUSE)) *descriptor = -1;
    return registerName(name, output, NULL, NULL, descriptor, flags);
}
uint32_t notify_register_dispatch(const char *name, int *output, dispatch_queue_t queue, notify_handler_t handler) {
    if (!queue || !handler) return NOTIFY_STATUS_NULL_INPUT;
    return registerName(name, output, queue, handler, NULL, 0);
}
uint32_t notify_post(const char *text) {
    if (!validName(text)) return NOTIFY_STATUS_INVALID_NAME;
    if (!canAccess(text, true)) return NOTIFY_STATUS_NOT_AUTHORIZED;
    pthread_once(&initOnce, initialize);
    pthread_mutex_lock(&registryLock);
    NotifyName *name = retainName(text);
    NotifyRecord record;
    uint32_t status = name ? accessRecord(name, &record, true, NULL) : NOTIFY_STATUS_FAILED;
    if (name) {
        if (!status) updateDeliveries(name, record.sequence);
        releaseName(name);
    }
    pthread_mutex_unlock(&registryLock);
    return status;
}
uint32_t notify_cancel(int token) {
    pthread_mutex_lock(&registryLock);
    Registration **slot = findToken(token), *item = *slot;
    if (!item) { pthread_mutex_unlock(&registryLock); return NOTIFY_STATUS_INVALID_TOKEN; }
    *slot = item->next;
    NotifyName *name = item->name;
    Registration **same = &name->registrations;
    while (*same != item) same = &(*same)->sameName;
    *same = item->sameName;
    item->cancelled = true;
    if ((item->handler || item->file) && !--name->subscribers) stopWatch(name);
    releaseFile(item->file);
    releaseName(name);
    bool release = !--item->references;
    pthread_mutex_unlock(&registryLock);
    if (release) destroyRegistration(item);
    return NOTIFY_STATUS_OK;
}
uint32_t notify_check(int token, int *output) {
    if (!output) return NOTIFY_STATUS_NULL_INPUT;
    pthread_mutex_lock(&registryLock);
    Registration *item = *findToken(token);
    NotifyRecord record;
    uint32_t status = item ? accessRecord(item->name, &record, false, NULL) : NOTIFY_STATUS_INVALID_TOKEN;
    if (!status) {
        *output = item->firstCheck || record.sequence != item->lastCheck;
        item->firstCheck = false;
        item->lastCheck = record.sequence;
    }
    pthread_mutex_unlock(&registryLock);
    return status;
}
static uint32_t stateForToken(int token, uint64_t *value, bool set) {
    if (!value) return NOTIFY_STATUS_NULL_INPUT;
    pthread_mutex_lock(&registryLock);
    Registration *item = *findToken(token);
    NotifyRecord record;
    uint32_t status = NOTIFY_STATUS_INVALID_TOKEN;
    if (item) {
        status = set && !canAccess(item->name->text, true) ? NOTIFY_STATUS_NOT_AUTHORIZED :
                 accessRecord(item->name, &record, false, set ? value : NULL);
        if (!status && !set) {
            if ((item->name->thermal && !item->name->havePressure) ||
                (item->name->resolver && !item->name->resolverAvailable)) status = NOTIFY_STATUS_SERVER_NOT_FOUND;
            else *value = record.state;
        }
    }
    pthread_mutex_unlock(&registryLock);
    return status;
}
uint32_t notify_get_state(int token, uint64_t *value) { return stateForToken(token, value, false); }
uint32_t notify_set_state(int token, uint64_t value) { return stateForToken(token, &value, true); }
uint32_t notify_suspend(int token) {
    pthread_mutex_lock(&registryLock);
    Registration *item = *findToken(token);
    uint32_t status = !item ? NOTIFY_STATUS_INVALID_TOKEN : item->suspensions == UINT_MAX ? NOTIFY_STATUS_FAILED : NOTIFY_STATUS_OK;
    if (!status) ++item->suspensions;
    pthread_mutex_unlock(&registryLock);
    return status;
}
uint32_t notify_resume(int token) {
    pthread_mutex_lock(&registryLock);
    Registration *item = *findToken(token);
    if (item && item->suspensions && !--item->suspensions) schedule(item);
    pthread_mutex_unlock(&registryLock);
    return item ? NOTIFY_STATUS_OK : NOTIFY_STATUS_INVALID_TOKEN;
}
bool notify_is_valid_token(int token) {
    pthread_mutex_lock(&registryLock);
    bool valid = *findToken(token) != NULL;
    pthread_mutex_unlock(&registryLock);
    return valid;
}
