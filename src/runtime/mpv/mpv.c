/* SPDX-License-Identifier: MIT */
/* Thin macOS libmpv client shim. Every entry point keeps its Darwin ABI and
 * forwards to Mine's host bridge, which drives the host's libmpv. */
#include <stdint.h>

extern void *mine_host_mpv_create(void);
extern int mine_host_mpv_initialize(void *);
extern int mine_host_mpv_set_option(void *, const char *, int, void *);
extern int mine_host_mpv_set_property(void *, const char *, int, const void *);
extern int mine_host_mpv_command(void *, const char **);
extern int mine_host_mpv_observe_property(void *, uint64_t, const char *, int);
extern int mine_host_mpv_request_event(void *, int, int);
extern void *mine_host_mpv_wait_event(void *, double);
extern void mine_host_mpv_destroy(void *);
extern void mine_host_mpv_terminate_destroy(void *);
extern unsigned long mine_host_mpv_client_api_version(void);

void *mpv_create(void) { return mine_host_mpv_create(); }
int mpv_initialize(void *context) { return mine_host_mpv_initialize(context); }
int mpv_set_option(void *context, const char *name, int format, void *data) {
    return mine_host_mpv_set_option(context, name, format, data);
}
int mpv_set_property(void *context, const char *name, int format, const void *data) {
    return mine_host_mpv_set_property(context, name, format, data);
}
int mpv_command(void *context, const char **args) {
    return mine_host_mpv_command(context, args);
}
int mpv_observe_property(void *context, uint64_t reply_userdata, const char *name, int format) {
    return mine_host_mpv_observe_property(context, reply_userdata, name, format);
}
int mpv_request_event(void *context, int event, int enable) {
    return mine_host_mpv_request_event(context, event, enable);
}
void *mpv_wait_event(void *context, double timeout) {
    return mine_host_mpv_wait_event(context, timeout);
}
void mpv_destroy(void *context) { mine_host_mpv_destroy(context); }
void mpv_terminate_destroy(void *context) { mine_host_mpv_terminate_destroy(context); }
unsigned long mpv_client_api_version(void) { return mine_host_mpv_client_api_version(); }
