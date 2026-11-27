/* SPDX-License-Identifier: MIT -- ARM64 Mach bootstrap and task control.
 *
 * Breakpad's breakpadUtilities.dylib links against the Darwin-internal
 * bootstrap_* entry points and the task/thread control calls. The ARM runtime
 * already implements the real Mach IPC primitives (mach_msg, port
 * allocation/rights, thread enumeration) in guest_mach.c; what was missing is:
 *
 *   * the bootstrap namespace. Check-in, lookup and registration use the same
 *     host Mach transport as x86_64. Creating a launchd-managed namespace or
 *     service remains outside the host transport's scope.
 *   * task/thread suspend, resume and exception-port control. This translation
 *     path runs its guests in-process, so a task never owns a Mach thread port
 *     namespace it could suspend independently; those calls report
 *     KERN_NOT_SUPPORTED instead of pretending the peer was stopped.
 *   * pid_for_task, answerable for this process's own task only.
 *
 * Symbol spelling: Mach-O prefixes C identifiers with one underscore, so the C
 * name `bootstrap_create_server` produces the Mach-O symbol
 * `_bootstrap_create_server`, which is what Breakpad imports.
 */
#include <mach/mach.h>
#include <mach/exception.h>
#include <mach/exception_types.h>
#include <mach/task.h>
#include <servers/bootstrap.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>

/* Darwin's bootstrap service name is a fixed 1024-byte C string. */
typedef char name_t[1024];

extern int mine_host_arm64_bootstrap_service(unsigned, mach_port_t, const char *, mach_port_t *, mach_port_t);
kern_return_t bootstrap_check_in(mach_port_t bp, const char *name, mach_port_t *port) {
    return mine_host_arm64_bootstrap_service(0,bp,name,port,MACH_PORT_NULL);
}
kern_return_t bootstrap_look_up(mach_port_t bp, const char *name, mach_port_t *port) {
    return mine_host_arm64_bootstrap_service(1,bp,name,port,MACH_PORT_NULL);
}
kern_return_t bootstrap_register(mach_port_t bp, const char *name, mach_port_t port) {
    return mine_host_arm64_bootstrap_service(2,bp,name,NULL,port);
}
const char *bootstrap_strerror(kern_return_t code){
    switch(code){
        case BOOTSTRAP_SUCCESS:return "Success";
        case BOOTSTRAP_NOT_PRIVILEGED:return "Not privileged";
        case BOOTSTRAP_NAME_IN_USE:return "Service name already in use";
        case BOOTSTRAP_UNKNOWN_SERVICE:return "Unknown service";
        case BOOTSTRAP_SERVICE_ACTIVE:return "Service is active";
        case BOOTSTRAP_INVALID_ARGUMENT:return "Invalid bootstrap request";
        case BOOTSTRAP_NO_MEMORY:return "Out of memory";
        default:return mach_error_string(code);
    }
}

/* A bootstrap server backs a launchd-managed namespace; there is none here, so
 * the honest answer is that this process may not create one. */
kern_return_t bootstrap_create_server(mach_port_t bp, const char *command, uid_t user,
                                      boolean_t on_demand, mach_port_t *server) {
    (void)bp;
    (void)command;
    (void)user;
    (void)on_demand;
    if (server) *server = MACH_PORT_NULL;
    return BOOTSTRAP_NOT_PRIVILEGED;
}
kern_return_t bootstrap_create_service(mach_port_t bp, name_t service,
                                        mach_port_t *servicePort) {
    (void)bp;
    (void)service;
    if (servicePort) *servicePort = MACH_PORT_NULL;
    return BOOTSTRAP_NOT_PRIVILEGED;
}
kern_return_t bootstrap_subset(mach_port_t bp, mach_port_t original, mach_port_t *subset) {
    (void)bp;
    (void)original;
    if (subset) *subset = MACH_PORT_NULL;
    return BOOTSTRAP_NOT_PRIVILEGED;
}

/* Task and thread control. This runtime multiplexes guest threads inside one
 * host process, so no task owns an independent Mach port namespace whose peers
 * could be suspended. Report KERN_NOT_SUPPORTED rather than acknowledge. */
kern_return_t task_suspend(task_t task) {
    (void)task;
    return KERN_NOT_SUPPORTED;
}
kern_return_t task_resume(task_t task) {
    (void)task;
    return KERN_NOT_SUPPORTED;
}
kern_return_t thread_suspend(thread_t thread) {
    (void)thread;
    return KERN_NOT_SUPPORTED;
}
kern_return_t thread_resume(thread_t thread) {
    (void)thread;
    return KERN_NOT_SUPPORTED;
}
kern_return_t task_get_exception_ports(task_t task, exception_mask_t mask,
                                       exception_mask_array_t masks,
                                       mach_msg_type_number_t *count,
                                       exception_handler_array_t handlers,
                                       exception_behavior_array_t behaviors,
                                       exception_flavor_array_t flavors) {
    (void)task;
    (void)mask;
    if (!count) return KERN_INVALID_ARGUMENT;
    if (masks) memset(masks, 0, sizeof(exception_mask_t) * *count);
    if (handlers) memset(handlers, 0, sizeof(exception_handler_t) * *count);
    if (behaviors) memset(behaviors, 0, sizeof(exception_behavior_t) * *count);
    if (flavors) memset(flavors, 0, sizeof(thread_state_flavor_t) * *count);
    // No exception port was ever installed by this runtime, so the honest
    // answer is an empty table, not a fabricated handler.
    *count = 0;
    return KERN_SUCCESS;
}
kern_return_t task_set_exception_ports(task_t task, exception_mask_t mask, mach_port_t port,
                                       exception_behavior_t behavior, thread_state_flavor_t flavor) {
    (void)task;
    (void)mask;
    (void)port;
    (void)behavior;
    (void)flavor;
    return KERN_NOT_SUPPORTED;
}

/* A task port only names a live process inside this runtime when it is our own
 * task; there is no system-wide task namespace to translate a foreign port. */
kern_return_t pid_for_task(mach_port_t task, int *pid) {
    if (!pid) return KERN_INVALID_ARGUMENT;
    if (task != mach_task_self() && task != 0) return KERN_FAILURE;
    *pid = getpid();
    return KERN_SUCCESS;
}

/* Mach exception RPC dispatch. A translated guest cannot receive an exception
 * message: this runtime reports faults through its own diagnostics path rather
 * than a Mach exception port, and task_set_exception_ports() above already
 * declined to install one. exc_server therefore correctly reports that the
 * message was not an exception request, and exception_raise reports that the
 * kernel has nowhere to route it. */
kern_return_t exception_raise(mach_port_t exception_port, mach_port_t thread, mach_port_t task,
                              exception_type_t exception, exception_data_t code,
                              mach_msg_type_number_t code_count) {
    (void)exception_port;
    (void)thread;
    (void)task;
    (void)exception;
    (void)code;
    (void)code_count;
    return KERN_NOT_SUPPORTED;
}
boolean_t exc_server(mach_msg_header_t *request, mach_msg_header_t *reply) {
    (void)request;
    (void)reply;
    return FALSE;
}

/* Process replacement. A translated ARM process cannot exec: execve() would
 * replace the host image and with it the translator, the ARM address space and
 * every live guest thread. Breakpad's handler re-execs itself to attach as a
 * server; that path therefore has to fail visibly rather than appear to work.
 * ENOTSUP is the documented "operation not supported" answer Darwin callers
 * already handle from other unimplemented primitives here. */
int execve(const char *path, char *const argv[], char *const envp[]) {
    (void)path;
    (void)argv;
    (void)envp;
    errno = ENOTSUP;
    return -1;
}
int execv(const char *path, char *const argv[]) {
    (void)argv;
    return execve(path, NULL, NULL);
}
int execvp(const char *file, char *const argv[]) {
    (void)argv;
    return execve(file, NULL, NULL);
}

/* fork()/vfork() are likewise unavailable: a forked child would carry a copy of
 * the translated address space but no translator able to keep executing it.
 * Report ENOTSUP so callers take their documented no-fork path. */
pid_t fork(void) {
    errno = ENOTSUP;
    return -1;
}
pid_t vfork(void) {
    errno = ENOTSUP;
    return -1;
}

/* The task holds a send right to its bootstrap endpoint for the lifetime of
 * the process. Additional lookups acquire independently releasable rights. */
mach_port_t bootstrap_port;
extern kern_return_t mine_host_arm64_task_get_special_port(task_t, int, mach_port_t *);
kern_return_t task_get_special_port(task_t task, int which, mach_port_t *port) {
    return mine_host_arm64_task_get_special_port(task, which, port);
}
