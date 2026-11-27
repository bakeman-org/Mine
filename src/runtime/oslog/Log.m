/* SPDX-License-Identifier: MIT */
#import <os/signpost.h>
#import <os/activity.h>
#import <objc/runtime.h>
#import <Foundation/NSString.h>
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

@interface OS_os_activity : NSObject {
@public
    os_activity_id_t activityID, parentID, creatorID;
    char *name;
}
@end
@implementation OS_os_activity
- (void)dealloc { free(name); [super dealloc]; }
@end
@interface MineStaticActivity : OS_os_activity @end
@implementation MineStaticActivity
- (instancetype)retain { return self; }
- (oneway void)release {}
- (instancetype)autorelease { return self; }
- (NSUInteger)retainCount { return (NSUInteger)-1; }
@end
extern char mineStaticActivityClass __asm__("_OBJC_CLASS_$_MineStaticActivity");
struct os_activity_s {
    void *isa;
    os_activity_id_t activityID, parentID, creatorID;
    char *name;
};
struct os_activity_s _os_activity_none = {&mineStaticActivityClass,0,0,0,NULL};
struct os_activity_s _os_activity_current = {&mineStaticActivityClass,0,0,0,NULL};
static _Atomic uint64_t nextActivityID = 1;
static _Thread_local OS_os_activity *currentActivity;
static _Thread_local os_activity_scope_state_t currentScope;

static OS_os_activity *resolvedActivity(os_activity_t activity) {
    return activity == OS_ACTIVITY_CURRENT ? currentActivity :
           activity == OS_ACTIVITY_NONE ? nil : activity;
}

os_activity_t _os_activity_create(void *dso, const char *description, os_activity_t activity,
                                  os_activity_flag_t flags) {
    (void)dso;
    OS_os_activity *previous = resolvedActivity(activity);
    if (previous && (flags & OS_ACTIVITY_FLAG_IF_NONE_PRESENT)) return [previous retain];
    OS_os_activity *created = [OS_os_activity new];
    if (!created) return OS_ACTIVITY_NONE;
    created->name = strdup(description ?: "");
    if (!created->name) { [created release]; return OS_ACTIVITY_NONE; }
    created->activityID = atomic_fetch_add_explicit(&nextActivityID,1,memory_order_relaxed);
    created->creatorID = previous ? previous->activityID : 0;
    created->parentID = (flags & OS_ACTIVITY_FLAG_DETACHED) ? 0 : created->creatorID;
    return created;
}

os_activity_id_t os_activity_get_identifier(os_activity_t activity, os_activity_id_t *parent) {
    OS_os_activity *selected = resolvedActivity(activity);
    if (parent) *parent = selected ? selected->parentID : 0;
    return selected ? selected->activityID : 0;
}

void os_activity_scope_enter(os_activity_t activity, os_activity_scope_state_t state) {
    if (!state) return;
    OS_os_activity *next = [resolvedActivity(activity) retain];
    state->opaque[0] = (uintptr_t)currentActivity;
    state->opaque[1] = (uintptr_t)currentScope;
    currentActivity = next;
    currentScope = state;
}

void os_activity_scope_leave(os_activity_scope_state_t state) {
    if (!state || state != currentScope) return;
    [currentActivity release];
    currentActivity = (OS_os_activity *)(uintptr_t)state->opaque[0];
    currentScope = (os_activity_scope_state_t)(uintptr_t)state->opaque[1];
    *state = (struct os_activity_scope_state_s){0};
}

void os_activity_apply(os_activity_t activity, void (^block)(void)) {
    if (!block) return;
    struct os_activity_scope_state_s state;
    os_activity_scope_enter(activity,&state);
    @try { block(); }
    @finally { os_activity_scope_leave(&state); }
}

void os_activity_apply_f(os_activity_t activity, void *context, void (*function)(void *)) {
    if (!function) return;
    struct os_activity_scope_state_s state;
    os_activity_scope_enter(activity,&state);
    @try { function(context); }
    @finally { os_activity_scope_leave(&state); }
}

@implementation OS_os_log
- (instancetype)initWith__subsystem:(const char *)subsystem category:(const char *)category {
    self = [super init];
    if (self) {
        _subsystemUTF8 = strdup(subsystem ? subsystem : "");
        _categoryUTF8 = strdup(category ? category : "");
        if (!_subsystemUTF8 || !_categoryUTF8) {
            [self release];
            return nil;
        }
        /* Existing Objective-C clients can inspect the NSString ivars. C
         * programs can create a log before Foundation has loaded. */
        Class strings = objc_lookUpClass("NSString");
        _subsystem = [[strings alloc] initWithUTF8String:_subsystemUTF8];
        _category = [[strings alloc] initWithUTF8String:_categoryUTF8];
    }
    return self;
}
- (const char *)mineSubsystemUTF8 { return _subsystemUTF8; }
- (const char *)mineCategoryUTF8 { return _categoryUTF8; }
- (void)dealloc {
    free(_subsystemUTF8);
    free(_categoryUTF8);
    [_subsystem release];
    [_category release];
    [super dealloc];
}
- (BOOL)isEnabledWithType:(os_log_type_t)type {
    return !_disabled && (type == 0 || type == 1 || type == 2 || type == 16 || type == 17);
}
@end

/* The Darwin constants are addressed directly by existing Mach-O binaries. */
@interface MineStaticLog : OS_os_log @end
@implementation MineStaticLog
- (instancetype)retain { return self; }
- (oneway void)release {}
- (instancetype)autorelease { return self; }
- (NSUInteger)retainCount { return (NSUInteger)-1; }
@end
extern char mineStaticLogClass __asm__("_OBJC_CLASS_$_MineStaticLog");
struct os_log_s {
    void *isa;
    NSString *subsystem, *category;
    BOOL disabled;
    const char *subsystemUTF8, *categoryUTF8;
};
const struct os_log_s _os_log_default = {&mineStaticLogClass, nil, nil, NO, "Mine", "default"};
const struct os_log_s _os_log_disabled = {&mineStaticLogClass, nil, nil, YES, "Mine", "disabled"};

os_log_t os_log_create(const char *subsystem, const char *category) {
    OS_os_log *log = [[OS_os_log alloc] initWith__subsystem:subsystem category:category];
    return log ? log : [OS_LOG_DEFAULT retain];
}
bool os_log_type_enabled(os_log_t log, os_log_type_t type) {
    return [log isEnabledWithType:type];
}

static bool loggingEnabled;
static pthread_once_t loggingOnce = PTHREAD_ONCE_INIT;
static void configureLogging(void) {
    const char *setting = getenv("MINE_OS_LOG");
    loggingEnabled = setting && *setting && strcmp(setting, "0");
}
static bool shouldLog(void) {
    pthread_once(&loggingOnce, configureLogging);
    return loggingEnabled;
}

// Clang writes a summary and argument count, followed by descriptor/size/data triples.
// Only access string and object pointers whose descriptors explicitly mark them public.
enum { LogScalar, LogCount, LogString, LogData, LogObject, LogWideString, LogErrno, LogMask };
typedef struct { const uint8_t *data; size_t length; unsigned kind, privacy; } LogArgument;
typedef struct { const uint8_t *data; size_t remaining; unsigned count; } LogBuffer;

static bool takeArgument(LogBuffer *buffer, LogArgument *argument) {
    if (!buffer->count || buffer->remaining < 2) return false;
    const uint8_t *data = buffer->data;
    size_t size = data[1];
    if (size > buffer->remaining - 2) return false;
    *argument = (LogArgument){data + 2, size, data[0] >> 4, data[0] & 0x0f};
    buffer->data += size + 2;
    buffer->remaining -= size + 2;
    --buffer->count;
    return true;
}
static uint64_t argumentBits(LogArgument argument) {
    uint64_t value = 0;
    if (argument.length <= sizeof(value)) memcpy(&value, argument.data, argument.length);
    return value;
}
static void appendText(char *out, size_t capacity, size_t *length, const char *text, size_t count) {
    if (count >= capacity - *length) count = capacity - *length - 1;
    memcpy(out + *length, text, count);
    *length += count;
    out[*length] = 0;
}
static void formatPayload(char *out, size_t capacity, const char *format,
                          const uint8_t *payload, size_t size, int savedErrno) {
    out[0] = 0;
    if (!format) return;
    LogBuffer buffer = payload && size >= 2 ? (LogBuffer){payload + 2, size - 2, payload[1]} : (LogBuffer){0};
    size_t length = 0;
    const char *p = format;
    while (*p && length + 1 < capacity) {
        const char *literal = p;
        while (*p && *p != '%') ++p;
        appendText(out, capacity, &length, literal, p - literal);
        if (!*p) break;
        if (*++p == '%') { appendText(out, capacity, &length, p++, 1); continue; }
        bool masked = false;
        if (*p == '{') {
            const char *annotation = ++p, *end = strchr(p, '}');
            if (!end) break;
            for (; end - annotation >= 5; ++annotation)
                if (!memcmp(annotation, "mask.", 5)) { masked = true; break; }
            p = end + 1;
        }
        if (masked && !takeArgument(&buffer, &(LogArgument){0})) break;
        char conversion[20] = "%";
        size_t specLength = 1;
        while (*p && strchr("-+ #0", *p)) {
            if (specLength < 6 && !memchr(conversion, *p, specLength)) conversion[specLength++] = *p;
            ++p;
        }
        int width = 0, precision = -1;
        LogArgument argument;
        if (*p == '*') {
            if (!takeArgument(&buffer, &argument) || argument.kind != LogScalar) break;
            width = (int32_t)argumentBits(argument);
            ++p;
        } else while (*p >= '0' && *p <= '9') { if (width < 1024) width = width * 10 + (*p - '0'); ++p; }
        bool dynamicPrecision = false;
        if (*p == '.') {
            precision = 0;
            dynamicPrecision = *++p == '*';
            if (dynamicPrecision) ++p;
            else while (*p >= '0' && *p <= '9') { if (precision < 1024) precision = precision * 10 + (*p - '0'); ++p; }
        }
        unsigned integerBytes = 0;
        if (*p == 'h') {
            integerBytes = 2;
            if (*++p == 'h') { integerBytes = 1; ++p; }
        } else if (*p && strchr("ljztLq", *p)) {
            if (*p++ == 'l' && *p == 'l') ++p;
        }
        if (!*p) break;
        char type = *p++;
        if (!takeArgument(&buffer, &argument)) break;
        if (dynamicPrecision || argument.kind == LogCount) {
            if (argument.kind != LogScalar && argument.kind != LogCount) break;
            precision = (int32_t)argumentBits(argument);
            if (!takeArgument(&buffer, &argument)) break;
        }
        if (masked || (argument.privacy & 5) ||
            ((argument.kind >= LogString && argument.kind <= LogWideString) && !(argument.privacy & 2))) {
            appendText(out, capacity, &length, "<private>", sizeof("<private>") - 1);
            continue;
        }
        if (width > 1024) width = 1024;
        if (width < -1024) width = -1024;
        if (precision > 1024) precision = 1024;
        if (precision < 0) precision = -1;
        conversion[specLength++] = '*';
        conversion[specLength++] = '.';
        conversion[specLength++] = '*';
        char value[1025];
        uint64_t bits = argumentBits(argument);
        if (argument.kind == LogScalar && argument.length && argument.length <= 8 && strchr("diouxX", type)) {
            unsigned bytes = integerBytes && integerBytes < argument.length ? integerBytes : (unsigned)argument.length;
            unsigned shift = 64 - bytes * 8;
            conversion[specLength++] = 'l';
            conversion[specLength++] = 'l';
            conversion[specLength++] = type;
            conversion[specLength] = 0;
            if (type == 'd' || type == 'i')
                snprintf(value, sizeof(value), conversion, width, precision, (long long)(bits << shift) >> shift);
            else
                snprintf(value, sizeof(value), conversion, width, precision, (unsigned long long)(bits << shift) >> shift);
        } else if (argument.kind == LogScalar && argument.length == sizeof(double) && strchr("fFeEgGaA", type)) {
            double number;
            memcpy(&number, argument.data, sizeof(number));
            conversion[specLength++] = type;
            conversion[specLength] = 0;
            snprintf(value, sizeof(value), conversion, width, precision, number);
        } else if (argument.kind == LogScalar && type == 'c') {
            snprintf(value, sizeof(value), "%*c", width, (int)bits);
        } else if (argument.kind == LogErrno && type == 'm') {
            snprintf(value, sizeof(value), "%s", strerror(savedErrno));
        } else if (argument.kind == LogString && type == 's' && argument.length == sizeof(void *)) {
            const char *string = (const char *)(uintptr_t)bits;
            snprintf(value, sizeof(value), "%*.*s", width, precision < 0 ? 1024 : precision, string ?: "(null)");
        } else if (argument.kind == LogObject && type == '@' && argument.length == sizeof(id)) {
            id object = (id)(uintptr_t)bits;
            @autoreleasepool {
                const char *description = [[object description] UTF8String];
                snprintf(value, sizeof(value), "%.1024s", description ?: "(null)");
            }
        } else if (argument.kind == LogScalar && type == 'p' && (argument.privacy & 2)) {
            snprintf(value, sizeof(value), "%p", (void *)(uintptr_t)bits);
        } else {
            strcpy(value, "<unavailable>");
        }
        appendText(out, capacity, &length, value, strlen(value));
    }
    if (*p && length + 1 < capacity) appendText(out, capacity, &length, "<invalid format>", sizeof("<invalid format>") - 1);
}

typedef struct {
    double wallTime;
    uint64_t activityID;
    uint64_t threadID;
    uint8_t logType;
    char subsystem[128];
    char category[128];
    char message[512];
} MineOSLogRecord;

enum { kMineOSLogRingCapacity = 512 };
static pthread_mutex_t gLogRingMutex = PTHREAD_MUTEX_INITIALIZER;
static MineOSLogRecord gLogRing[kMineOSLogRingCapacity];
static size_t gLogRingHead = 0, gLogRingCount = 0;

static void copyLogField(char *destination, size_t capacity, const char *text) {
    text = text ?: "";
    size_t length = strnlen(text, capacity);
    if (length == capacity) {
        --length;
        while (length && ((unsigned char)text[length] & 0xc0) == 0x80) --length;
    }
    memcpy(destination, text, length);
    destination[length] = '\0';
}

void mine_os_log_record_message(os_log_t log, os_log_type_t type, const char *text) {
    struct timespec wall = {0};
    clock_gettime(CLOCK_REALTIME, &wall);
    uint64_t tid = 0;
    pthread_threadid_np(NULL, &tid);
    const char *sub = [log mineSubsystemUTF8];
    const char *cat = [log mineCategoryUTF8];
    pthread_mutex_lock(&gLogRingMutex);
    MineOSLogRecord *slot = &gLogRing[(gLogRingHead + gLogRingCount) % kMineOSLogRingCapacity];
    if (gLogRingCount == kMineOSLogRingCapacity)
        gLogRingHead = (gLogRingHead + 1) % kMineOSLogRingCapacity;
    else
        ++gLogRingCount;
    slot->wallTime = (double)wall.tv_sec + (double)wall.tv_nsec * 1e-9;
    slot->activityID = currentActivity ? currentActivity->activityID : 0;
    slot->threadID = tid;
    slot->logType = (uint8_t)type;
    copyLogField(slot->subsystem, sizeof(slot->subsystem), sub);
    copyLogField(slot->category, sizeof(slot->category), cat);
    copyLogField(slot->message, sizeof(slot->message), text);
    pthread_mutex_unlock(&gLogRingMutex);
}

size_t mine_os_log_copy_records(void *outBuffer, size_t maxRecords) {
    pthread_mutex_lock(&gLogRingMutex);
    size_t n = gLogRingCount;
    if (outBuffer && maxRecords) {
        size_t take = n < maxRecords ? n : maxRecords;
        size_t start = (gLogRingHead + (n - take)) % kMineOSLogRingCapacity;
        MineOSLogRecord *dst = (MineOSLogRecord *)outBuffer;
        for (size_t i = 0; i < take; ++i)
            dst[i] = gLogRing[(start + i) % kMineOSLogRingCapacity];
        n = take;
    }
    pthread_mutex_unlock(&gLogRingMutex);
    return n;
}

static void emit(os_log_t log, const char *kind, unsigned type, const char *name, uint64_t id, const char *text) {
    struct timespec now = {0};
    clock_gettime(CLOCK_MONOTONIC, &now);
    flockfile(stderr);
    fprintf(stderr, "[mine.os %lld.%09ld %s/%s %s type=%u", (long long)now.tv_sec, now.tv_nsec,
            [log mineSubsystemUTF8], [log mineCategoryUTF8], kind, type);
    if (currentActivity) fprintf(stderr," activity=%llu parent=%llu",
        (unsigned long long)currentActivity->activityID,(unsigned long long)currentActivity->parentID);
    if (name) fprintf(stderr, " name=%s id=%llu", name, (unsigned long long)id);
    fprintf(stderr, "] %s\n", text);
    funlockfile(stderr);
}

void _os_log_impl(void *dso, os_log_t log, os_log_type_t type, const char *format, uint8_t *buf, uint32_t size) {
    (void)dso;
    int saved = errno;
    if (os_log_type_enabled(log, type)) {
        char message[4096];
        formatPayload(message, sizeof(message), format, buf, size, saved);
        mine_os_log_record_message(log, type, message);
        if (shouldLog()) emit(log, "log", type, NULL, 0, message);
    }
    errno = saved;
}
void _os_log_debug_impl(void *dso, os_log_t log, os_log_type_t type, const char *format, uint8_t *buf, uint32_t size) {
    _os_log_impl(dso, log, type, format, buf, size);
}
void _os_log_error_impl(void *dso, os_log_t log, os_log_type_t type, const char *format, uint8_t *buf, uint32_t size) {
    _os_log_impl(dso, log, type, format, buf, size);
}
void _os_log_fault_impl(void *dso, os_log_t log, os_log_type_t type, const char *format, uint8_t *buf, uint32_t size) {
    _os_log_impl(dso, log, type, format, buf, size);
}
void _os_activity_label_useraction(void *dso, const char *name) {
    (void)dso;
    int saved = errno;
    if (name && shouldLog()) emit(OS_LOG_DEFAULT, "activity", 0, name, 0, "");
    errno = saved;
}
void _os_signpost_emit_with_name_impl(void *dso, os_log_t log, os_signpost_type_t type, os_signpost_id_t id,
                                     const char *name, const char *format, uint8_t *buf, uint32_t size) {
    (void)dso;
    int saved = errno;
    if (name && id && id != UINT64_MAX && type <= __OS_SIGNPOST_INTERVAL_END &&
        shouldLog() && os_signpost_enabled(log)) {
        char message[4096];
        formatPayload(message, sizeof(message), format, buf, size, saved);
        emit(log, "signpost", type, name, id, message);
    }
    errno = saved;
}
bool os_signpost_enabled(os_log_t log) {
    return os_log_type_enabled(log, __OS_LOG_TYPE_DEFAULT);
}
os_signpost_id_t os_signpost_id_generate(os_log_t log) {
    static uint64_t next = 1;
    if (!os_signpost_enabled(log)) return 0;
    uint64_t id;
    do {
        id = __atomic_fetch_add(&next, 2, __ATOMIC_RELAXED);
    } while (id == UINT64_MAX);
    return id;
}
os_signpost_id_t os_signpost_id_make_with_pointer(os_log_t log, const void *pointer) {
    if (!os_signpost_enabled(log)) return 0;
    if (!pointer) return UINT64_MAX;
    return (((uintptr_t)pointer) ^ UINT64_C(0x1234000000000000)) & ~UINT64_C(1);
}
