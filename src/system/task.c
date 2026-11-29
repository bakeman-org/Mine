/* SPDX-License-Identifier: MIT */
#include <sys/wait.h>
#include <mine/task_abi.h>
extern pid_t mine_host_waitpid(pid_t, int *, int);
pid_t waitpid(pid_t pid, int *status, int options) {
    return mine_host_waitpid(pid, status, options);
}
/* waitid publishes its result through a Darwin siginfo_t, not a wait status
 * word. The host side owns the child's real wait state and the CLD_* mapping,
 * so the guest ABI is a plain pointer plus the Darwin selector values. */
extern int mine_host_waitid(int, unsigned int, struct __siginfo *, int);
int waitid(idtype_t idtype, id_t id, siginfo_t *info, int options) {
    return mine_host_waitid((int)idtype, (unsigned int)id, info, options);
}
extern int mine_host_task_launch(const char *, const char *const[], const char *const[],
                                 const char *, const int32_t[], struct mine_task_process *);
extern int mine_host_task_launch_service(const char *, const char *const[], const char *const[],
                                         const char *, const int32_t[], struct mine_task_process *);
extern int mine_host_task_wait(struct mine_task_process, int32_t *, int32_t *);
extern int mine_host_task_signal(struct mine_task_process, int32_t);
extern uint64_t mine_host_task_physical_memory(void);
extern size_t mine_host_task_environment(char *, size_t);
int mine_task_launch(const char *p, const char *const args[], const char *const env[],
                     const char *cwd, const int32_t io[3], struct mine_task_process *child) {
    return mine_host_task_launch(p, args, env, cwd, io, child);
}
int mine_task_launch_service(const char *p, const char *const args[], const char *const env[],
                             const char *cwd, const int32_t io[3], struct mine_task_process *child) {
    return mine_host_task_launch_service(p, args, env, cwd, io, child);
}
int mine_task_wait(struct mine_task_process child, int32_t *status, int32_t *signal) {
    return mine_host_task_wait(child, status, signal);
}
int mine_task_signal(struct mine_task_process child, int32_t s) {
    return mine_host_task_signal(child, s);
}
uint64_t mine_task_physical_memory(void) {
    return mine_host_task_physical_memory();
}
size_t mine_task_environment(char *out, size_t cap) {
    return mine_host_task_environment(out, cap);
}

pid_t wait(int *status) {
    return waitpid(-1,status,0);
}
