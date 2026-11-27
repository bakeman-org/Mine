/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
#include <mach/mig.h>
#include <mine/thread_abi.h>
#include "../runtime/objc/include/System/pthread_machdep.h"

mach_port_t task_self_trap(void) {
    return mach_task_self();
}

mach_port_t mach_reply_port(void) {
    mach_port_t port = MACH_PORT_NULL;
    if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port) != KERN_SUCCESS)
        return MACH_PORT_NULL;
    return port;
}

mach_port_t mig_get_reply_port(void) {
    void *saved = _pthread_getspecific_direct(mine_pthread_mig_reply_slot);
    if (saved)
        return (mach_port_t)(uintptr_t)saved;
    mach_port_t port = mach_reply_port();
    if (MACH_PORT_VALID(port))
        _pthread_setspecific_direct(mine_pthread_mig_reply_slot, (void *)(uintptr_t)port);
    return port;
}

void mig_dealloc_reply_port(mach_port_t port) {
    mach_port_t cached = (mach_port_t)(uintptr_t)_pthread_getspecific_direct(mine_pthread_mig_reply_slot);
    if (!MACH_PORT_VALID(cached))
        return;
    _pthread_setspecific_direct(mine_pthread_mig_reply_slot, 0);
    mach_port_mod_refs(mach_task_self(), cached, MACH_PORT_RIGHT_RECEIVE, -1);
    if (MACH_PORT_VALID(port) && port != cached)
        mach_port_deallocate(mach_task_self(), port);
}

void mig_put_reply_port(mach_port_t port) {
    // The receive right remains cached on its thread after a successful RPC.
    (void)port;
}
