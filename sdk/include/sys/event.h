/* SPDX-License-Identifier: MIT */
#ifndef MINE_SYS_EVENT_H
#define MINE_SYS_EVENT_H

#include <stdint.h>

#define EVFILT_READ (-1)
#define EVFILT_WRITE (-2)
#define EVFILT_VNODE (-4)
#define EVFILT_PROC (-5)
#define EVFILT_TIMER (-7)
#define EVFILT_MACHPORT (-8)
#define EVFILT_USER (-10)

#define EV_ADD 0x0001
#define EV_DELETE 0x0002
#define EV_ENABLE 0x0004
#define EV_DISABLE 0x0008
#define EV_ONESHOT 0x0010
#define EV_CLEAR 0x0020
#define EV_RECEIPT 0x0040
#define EV_DISPATCH 0x0080
#define EV_ERROR 0x4000
#define EV_EOF 0x8000

#define NOTE_EXIT 0x80000000U
#define NOTE_DELETE 0x01U
#define NOTE_WRITE 0x02U
#define NOTE_EXTEND 0x04U
#define NOTE_ATTRIB 0x08U
#define NOTE_LINK 0x10U
#define NOTE_RENAME 0x20U
#define NOTE_REVOKE 0x40U
#define NOTE_SECONDS 0x01U
#define NOTE_USECONDS 0x02U
#define NOTE_NSECONDS 0x04U
#define NOTE_ABSOLUTE 0x08U
#define NOTE_LEEWAY 0x10U
#define NOTE_TRIGGER 0x01000000U

#define KEVENT_FLAG_IMMEDIATE 0x01U
#define KEVENT_FLAG_ERROR_EVENTS 0x02U

#pragma pack(push, 4)
struct kevent {
    uintptr_t ident;
    int16_t filter;
    uint16_t flags;
    uint32_t fflags;
    intptr_t data;
    void *udata;
};
#pragma pack(pop)

struct kevent64_s {
    uint64_t ident;
    int16_t filter;
    uint16_t flags;
    uint32_t fflags;
    int64_t data;
    uint64_t udata;
    uint64_t ext[2];
};

#define EV_SET(out, id, type, behavior, options, value, user) do { \
    struct kevent *__kevent = (out); \
    __kevent->ident = (id); \
    __kevent->filter = (type); \
    __kevent->flags = (behavior); \
    __kevent->fflags = (options); \
    __kevent->data = (value); \
    __kevent->udata = (user); \
} while (0)

#define EV_SET64(out, id, type, behavior, options, value, user, ext0, ext1) do { \
    struct kevent64_s *__kevent = (out); \
    __kevent->ident = (id); \
    __kevent->filter = (type); \
    __kevent->flags = (behavior); \
    __kevent->fflags = (options); \
    __kevent->data = (value); \
    __kevent->udata = (user); \
    __kevent->ext[0] = (ext0); \
    __kevent->ext[1] = (ext1); \
} while (0)

struct timespec;
#ifdef __cplusplus
extern "C" {
#endif
int kqueue(void);
int kevent(int, const struct kevent *, int, struct kevent *, int, const struct timespec *);
int kevent64(int, const struct kevent64_s *, int, struct kevent64_s *, int, unsigned,
             const struct timespec *);
#ifdef __cplusplus
}
#endif

#endif
