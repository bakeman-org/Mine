/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <syslog.h>

extern void mine_host_openlog(const char *, int, int);
extern void mine_host_closelog(void);
extern int mine_host_setlogmask(int);
extern void mine_host_syslog(int, const char *);

void openlog(const char *identity, int options, int facility) {
    mine_host_openlog(identity, options, facility);
}
void closelog(void) {
    mine_host_closelog();
}
int setlogmask(int mask) {
    return mine_host_setlogmask(mask);
}
void vsyslog(int priority, const char *format, va_list args) {
    int saved = errno;
    char *message = NULL;
    if (vasprintf(&message, format, args) >= 0) {
        mine_host_syslog(priority, message);
        free(message);
    }
    errno = saved;
}
void syslog(int priority, const char *format, ...) {
    va_list args;
    va_start(args, format);
    vsyslog(priority, format, args);
    va_end(args);
}
void mine_syslog_darwin_extsn(int priority, const char *format, ...) __asm__("_syslog$DARWIN_EXTSN");
void mine_syslog_darwin_extsn(int priority, const char *format, ...) {
    va_list args;
    va_start(args, format);
    vsyslog(priority, format, args);
    va_end(args);
}
