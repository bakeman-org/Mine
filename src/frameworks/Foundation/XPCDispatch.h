/* SPDX-License-Identifier: MIT -- own declarations for the existing libdispatch C ABI used here. */
#pragma once
typedef struct dispatch_queue_s *dispatch_queue_t;
typedef const struct dispatch_queue_attr_s *dispatch_queue_attr_t;
extern dispatch_queue_t dispatch_queue_create(const char *,dispatch_queue_attr_t);
extern void dispatch_async(dispatch_queue_t,void(^)(void));
extern void dispatch_release(void *);

extern void dispatch_main(void) __attribute__((noreturn));

extern struct dispatch_queue_attr_s _dispatch_queue_attr_concurrent;
