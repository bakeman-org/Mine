/* SPDX-License-Identifier: MIT -- original functional stderr logging backend.
 * Supports the legacy Swift5 overlay with real Cocoa objects and timestamps.
 * This is not Apple's unified-log persistence or Instruments transport. */
#import <Foundation/Foundation.h>
#import <MineOSOverlay.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stdlib.h>
#include <errno.h>
#include <time.h>
@interface OS_os_log (MineLogNames)
- (const char *)mineSubsystemUTF8;
- (const char *)mineCategoryUTF8;
@end
os_log_t _swift_os_log_default(void) {
    return OS_LOG_DEFAULT;
}
os_log_t _swift_os_log_disabled(void) {
    return OS_LOG_DISABLED;
}
void *_swift_os_log_return_address(void) {
    return __builtin_return_address(0);
}
uint64_t _swift_os_signpost_id_exclusive(void) {
    return UINT64_C(0xEEEEB0B5B2B2EEEE);
}
uint64_t _swift_os_signpost_id_invalid(void) {
    return UINT64_MAX;
}
uint64_t _swift_os_signpost_id_null(void) {
    return 0;
}
const char *_swift_os_signpost_points_of_interest(void) {
    return "PointsOfInterest";
}
bool __os_signpost_enabled(os_log_t log) {
    return os_signpost_enabled(log);
}
uint64_t __os_signpost_id_generate(os_log_t log) {
    return os_signpost_id_generate(log);
}
uint64_t __os_signpost_id_make_with_pointer(os_log_t log, const void *p) {
    return os_signpost_id_make_with_pointer(log, p);
}
// Consume the actual va_list once and format each typed value. Private values
// are consumed for ABI progress but never emitted. Unsupported format grammar
// stops with an explicit marker; no bogus successful decoding is reported.
static NSString *formatMessage(const char *format, va_list arguments, int saved) {
    NSMutableString *out = [NSMutableString string];
    if (!format)
        return out;
    va_list args;
    va_copy(args, arguments);
    for (const char *p = format; *p;) {
        if (*p != '%') {
            const char *start = p;
            while (*p && *p != '%')
                p++;
            NSString *part = [[NSString alloc] initWithBytes:start
                                                      length:(NSUInteger)(p - start)
                                                    encoding:NSUTF8StringEncoding];
            [out appendString:part ?: @"�"];
            [part release];
            continue;
        }
        p++;
        if (*p == '%') {
            [out appendString:@"%"];
            p++;
            continue;
        }
        BOOL private = NO, explicitPublic = NO;
        if (*p == '{') {
            const char *begin = ++p;
            while (*p && *p != '}')
                p++;
            if (!*p) {
                [out appendString:@"<unsupported format>"];
                break;
            }
            size_t n = p - begin;
            if (n == 7 && !memcmp(begin, "private", 7))
              private
            = YES;
            else if (n == 6 && !memcmp(begin, "public", 6)) explicitPublic = YES;
            else {
                [out appendString:@"<unsupported annotation>"];
                break;
            }
            p++;
        }
        char spec[96] = "%";
        size_t used = 1;
        while (*p && strchr("-+ #0", *p) && used < 60)
            spec[used++] = *p++;
        for (unsigned part = 0; part < 2; part++) {
            if (part) {
                if (*p != '.')
                    break;
                spec[used++] = *p++;
            }
            if (*p == '*') {
                int n = va_arg(args, int);
                p++;
                if (n > 4096)
                    n = 4096;
                if (n < -4096)
                    n = -4096;
                if (part && n < 0)
                    used--;
                else
                    used += (size_t)snprintf(spec + used, sizeof(spec) - used, "%d", n);
            } else {
                unsigned n = 0;
                while (*p >= '0' && *p <= '9') {
                    if (n < 4096)
                        n = n * 10 + (unsigned)(*p - '0');
                    p++;
                }
                if (n) {
                    if (n > 4096)
                        n = 4096;
                    used += (size_t)snprintf(spec + used, sizeof(spec) - used, "%u", n);
                }
            }
        }
        enum { INT, SIGNED_LONG, SIGNED_LL, SIZE, PTRDIFF, LDOUBLE, SHORT, CHAR } length = INT;
        if (*p == 'h') {
            p++;
            length = SHORT;
            if (*p == 'h') {
                p++;
                length = CHAR;
            }
        } else if (*p == 'l') {
            p++;
            length = SIGNED_LONG;
            if (*p == 'l') {
                p++;
                length = SIGNED_LL;
            }
        } else if (*p == 'z' || *p == 't' || *p == 'j') {
            length = *p == 'z' ? SIZE : *p == 't' ? PTRDIFF : SIGNED_LL;
            p++;
        } else if (*p == 'L') {
            length = LDOUBLE;
            p++;
        }
        char kind = *p;
        if (!kind) {
            [out appendString:@"<unsupported format>"];
            break;
        }
        p++;
        if (strchr("diouxX", kind)) {
            char value[8192];
            if (length == SIGNED_LONG || length == SIZE || length == PTRDIFF) {
                spec[used++] = 'l';
                spec[used++] = kind;
                spec[used] = 0;
                if (kind == 'd' || kind == 'i')
                    snprintf(value, sizeof(value), spec, va_arg(args, long));
                else
                    snprintf(value, sizeof(value), spec, va_arg(args, unsigned long));
            } else if (length == SIGNED_LL) {
                spec[used++] = 'l';
                spec[used++] = 'l';
                spec[used++] = kind;
                spec[used] = 0;
                if (kind == 'd' || kind == 'i')
                    snprintf(value, sizeof(value), spec, va_arg(args, long long));
                else
                    snprintf(value, sizeof(value), spec, va_arg(args, unsigned long long));
            } else {
                if (length == SHORT || length == CHAR)
                    spec[used++] = 'h';
                if (length == CHAR)
                    spec[used++] = 'h';
                spec[used++] = kind;
                spec[used] = 0;
                if (kind == 'd' || kind == 'i')
                    snprintf(value, sizeof(value), spec, va_arg(args, int));
                else
                    snprintf(value, sizeof(value), spec, va_arg(args, unsigned));
            }
            [out appendString:private ? @"<private>" : [NSString stringWithUTF8String:value]];
        } else if (strchr("fFeEgGaA", kind)) {
            char value[8192];
            if (length == LDOUBLE) {
                spec[used++] = 'L';
                spec[used++] = kind;
                spec[used] = 0;
                snprintf(value, sizeof(value), spec, va_arg(args, long double));
            } else {
                spec[used++] = kind;
                spec[used] = 0;
                snprintf(value, sizeof(value), spec, va_arg(args, double));
            }
            [out appendString:private ? @"<private>" : [NSString stringWithUTF8String:value]];
        } else if ((kind == 'c' || kind == 's') && length != INT) {
            [out appendString:@"<unsupported format>"];
            break;
        } else if (kind == 'c') {
            int c = va_arg(args, int);
            char text[2] = {(char)c, 0};
            [out appendString:private ? @"<private>"
                                      : ([NSString stringWithUTF8String:text] ?: @"�")];
        } else if (kind == 'p') {
            void *v = va_arg(args, void *);
            [out appendString:private ? @"<private>" : [NSString stringWithFormat:@"%p", v]];
        } else if (kind == 's') {
            const char *string = va_arg(args, const char *);
            if (private || !explicitPublic) {
                [out appendString:@"<private>"];
            } else {
                char value[8192];
                spec[used++] = 's';
                spec[used] = 0;
                snprintf(value, sizeof(value), spec, string ?: "(null)");
                [out appendString:[NSString stringWithUTF8String:value] ?: @"�"];
            }
        } else if (kind == '@') {
            id object = va_arg(args, id);
            BOOL hide = private || !explicitPublic;
            [out appendString:hide ? @"<private>" : ([object description] ?: @"(null)")];
        } else if (kind == 'm') {
            [out appendString:private ? @"<private>"
                                      : [NSString stringWithUTF8String:strerror(saved)]];
        } else {
            [out appendString:@"<unsupported format>"];
            break;
        }
    }
    va_end(args);
    return out;
}
static void emit(os_log_t log, unsigned type, const char *name, uint64_t id, NSString *message) {
    struct timespec now = {0};
    clock_gettime(CLOCK_MONOTONIC, &now);
    flockfile(stderr);
    fprintf(stderr, "[mine.os %lld.%09ld %s/%s type=%u", (long long)now.tv_sec, now.tv_nsec,
            [log mineSubsystemUTF8], [log mineCategoryUTF8], type);
    if (name)
        fprintf(stderr, " signpost=%s id=%llu", name, (unsigned long long)id);
    fprintf(stderr, "] %s\n", [message UTF8String]);
    funlockfile(stderr);
}
void _swift_os_log(const void *dso, const void *ra, os_log_t log, os_log_type_t type,
                   const char *format, va_list args) {
    (void)dso;
    (void)ra;
    int saved = errno;
    @autoreleasepool {
        if (log && [log isEnabledWithType:type]) {
            NSString *message = formatMessage(format, args, saved);
            mine_os_log_record_message(log, type, [message UTF8String]);
            emit(log, type, NULL, 0, message);
        }
    }
    errno = saved;
}
void _swift_os_signpost_with_format(const void *dso, const void *ra, os_log_t log,
                                    os_signpost_type_t type, const char *name, uint64_t id,
                                    const char *format, va_list args) {
    (void)dso;
    (void)ra;
    int saved = errno;
    @autoreleasepool {
        if (__os_signpost_enabled(log) && id && id != UINT64_MAX && type <= 2)
            emit(log, type, name, id, format ? formatMessage(format, args, saved) : @"");
    }
    errno = saved;
}
void _swift_os_signpost(const void *dso, const void *ra, os_log_t log, os_signpost_type_t type,
                        const char *name, uint64_t id) {
    (void)dso;
    (void)ra;
    int saved = errno;
    @autoreleasepool {
        if (__os_signpost_enabled(log) && id && id != UINT64_MAX && type <= 2)
            emit(log, type, name, id, @"");
    }
    errno = saved;
}
