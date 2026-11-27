/* SPDX-License-Identifier: MIT -- Darwin version-5 image annotation ABI. */
#ifndef MINE_CRASH_REPORTER_CLIENT_H
#define MINE_CRASH_REPORTER_CLIENT_H
#include <stdint.h>
#define CRASHREPORTER_ANNOTATIONS_VERSION 5
#define CRASHREPORTER_ANNOTATIONS_SECTION "__crash_info"
#define CRASH_REPORTER_CLIENT_HIDDEN __attribute__((visibility("hidden")))
struct crashreporter_annotations_t {
    uint64_t version, message, signature_string, backtrace, message2, thread, dialog_mode,
        abort_cause;
};
#ifdef __cplusplus
extern "C" {
#endif
extern CRASH_REPORTER_CLIENT_HIDDEN struct crashreporter_annotations_t gCRAnnotations;
#define CRASHREPORTER_ANNOTATIONS_INITIALIZER()                                                    \
    CRASH_REPORTER_CLIENT_HIDDEN struct crashreporter_annotations_t gCRAnnotations                 \
        __attribute__((section("__DATA," CRASHREPORTER_ANNOTATIONS_SECTION), used)) = {            \
            CRASHREPORTER_ANNOTATIONS_VERSION, 0, 0, 0, 0, 0, 0, 0};
static inline const char *CRSetCrashLogMessage(const char *message) {
    __atomic_store_n(&gCRAnnotations.message, (uint64_t)(uintptr_t)message, __ATOMIC_RELEASE);
    return message;
}
static inline const char *CRGetCrashLogMessage(void) {
    return (const char *)(uintptr_t)__atomic_load_n(&gCRAnnotations.message, __ATOMIC_ACQUIRE);
}
static inline const char *CRSetCrashLogMessage2(const char *message) {
    __atomic_store_n(&gCRAnnotations.message2, (uint64_t)(uintptr_t)message, __ATOMIC_RELEASE);
    return message;
}
static inline const char *CRGetCrashLogMessage2(void) {
    return (const char *)(uintptr_t)__atomic_load_n(&gCRAnnotations.message2, __ATOMIC_ACQUIRE);
}
#ifdef __cplusplus
}
#endif
#endif
