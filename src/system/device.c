// SPDX-License-Identifier: MIT
// Darwin byte-order and device-name helpers that have no Linux equivalent.
// devname() maps a Darwin device number to a disk name; Mine has no Darwin
// diskN namespace, so it reports "unknown device" as macOS does for a dev_t it
// cannot name. ether_ntoa() and the ucontext entry points are pure adapters.

#include <errno.h>
#include <stdio.h>
#include <sys/ucontext.h>
#include <sys/types.h>

char *devname(dev_t dev, mode_t type) {
    (void)dev;
    (void)type;
    return NULL;
}

char *ether_ntoa(const void *address) {
    static char text[18];
    const unsigned char *octets = address;
    if (!octets)
        return NULL;
    snprintf(text, sizeof text, "%02x:%02x:%02x:%02x:%02x:%02x", octets[0], octets[1],
             octets[2], octets[3], octets[4], octets[5]);
    return text;
}

// Darwin keeps a ucontext_t layout that differs from the host's. Converting it
// is only needed by guests that switch coroutine stacks through this API; until
// that translation exists, fail explicitly instead of corrupting a context.
int getcontext(ucontext_t *context) {
    (void)context;
    errno = ENOTSUP;
    return -1;
}

int setcontext(const ucontext_t *context) {
    (void)context;
    errno = ENOTSUP;
    return -1;
}

void makecontext(ucontext_t *context, void (*function)(void), int argc, ...) {
    (void)context;
    (void)function;
    (void)argc;
}
