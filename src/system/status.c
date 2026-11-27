/* SPDX-License-Identifier: MIT */
#include <mine/status_abi.h>
extern void *mine_host_status_open(void);
extern int mine_host_status_update(void *, const void *, size_t);
extern int mine_host_status_event(void *, int64_t *);
extern int mine_host_status_event_fd(void *);
extern void mine_host_status_close(void *);
void *mine_status_open(void) { return mine_host_status_open(); }
int mine_status_update(void *h, const void *json, size_t length) { return mine_host_status_update(h,json,length); }
int mine_status_event(void *h,int64_t *a) { return mine_host_status_event(h,a); }
int mine_status_event_fd(void *h) { return mine_host_status_event_fd(h); }
void mine_status_close(void *h) { mine_host_status_close(h); }
