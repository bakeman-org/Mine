/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <stdlib.h>
#include <unistd.h>
#include <errno.h>
#include <libproc.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/resource.h>
#include <mine/sysctl_abi.h>
#include <mine/task_abi.h>

extern void mine_host_process_init(int *, char ***, char ***, char **);
extern int mine_host_environment(int, const char *, const char *, int);
extern pid_t mine_host_getpid(void), mine_host_getppid(void);
extern uid_t mine_host_getuid(void), mine_host_geteuid(void);
extern gid_t mine_host_getgid(void), mine_host_getegid(void);
extern int mine_host_setuid(uid_t);
extern int mine_host_setgid(gid_t);
extern int mine_host_getgroups(int, gid_t *);
extern int mine_host_setgroups(int, const gid_t *);
extern int mine_host_initgroups(const char *, gid_t);
extern int mine_host_getlogin(char *, size_t);
extern int mine_host_getloadavg(double *, int);
extern int mine_host_issetugid(void);
extern int mine_host_gethostname(char *, size_t);
extern int mine_host_system(const char *);
extern int mine_host_resource_limit(int, int, void *);
extern int mine_host_io_policy(int, int, int, int);
extern int mine_host_proc_name(int, void *, uint32_t);

int proc_name(int pid, void *buffer, uint32_t buffersize) {
    return mine_host_proc_name(pid, buffer, buffersize);
}

int getrlimit(int resource, struct rlimit *limit) {
    int error = mine_host_resource_limit(0, resource, limit);
    if (error) { errno = error; return -1; }
    return 0;
}
int setrlimit(int resource, const struct rlimit *limit) {
    int error = mine_host_resource_limit(1, resource, (void *)limit);
    if (error) { errno = error; return -1; }
    return 0;
}
int getiopolicy_np(int type, int scope) { return mine_host_io_policy(0, type, scope, 0); }
int setiopolicy_np(int type, int scope, int policy) { return mine_host_io_policy(1, type, scope, policy); }

int NXArgc;
char **NXArgv, **environ;
char *__progname;
__attribute__((visibility("hidden"))) void mine_initialize_process(void) {
    mine_host_process_init(&NXArgc, &NXArgv, &environ, &__progname);
}
int *_NSGetArgc(void) {
    return &NXArgc;
}
char ***_NSGetArgv(void) {
    return &NXArgv;
}
char ***_NSGetEnviron(void) {
    return &environ;
}
char **_NSGetProgname(void) {
    return &__progname;
}
const char *getprogname(void) {
    return __progname;
}
int setenv(const char *name, const char *value, int overwrite) {
    return mine_host_environment(0, name, value, overwrite);
}
int unsetenv(const char *name) {
    return mine_host_environment(1, name, NULL, 0);
}
int putenv(char *entry) {
    return mine_host_environment(2, entry, NULL, 0);
}
pid_t getpgrp(void);
pid_t setpgrp(void) { return setpgid(0, 0); }
pid_t getpgid(pid_t pid) { return pid == 0 ? getpgrp() : (pid == getpid() ? getpgrp() : (errno=ESRCH, -1)); }
pid_t getpid(void) {
    return mine_host_getpid();
}
pid_t getppid(void) {
    return mine_host_getppid();
}
uid_t getuid(void) {
    return mine_host_getuid();
}
uid_t geteuid(void) {
    return mine_host_geteuid();
}
int setuid(uid_t uid) {
    return mine_host_setuid(uid);
}
gid_t getgid(void) {
    return mine_host_getgid();
}
gid_t getegid(void) {
    return mine_host_getegid();
}
int setgid(gid_t gid) {
    return mine_host_setgid(gid);
}
extern int mine_host_seteuid(uid_t);
extern int mine_host_setegid(gid_t);
int seteuid(uid_t euid) {
    return mine_host_seteuid(euid);
}
int setegid(gid_t egid) {
    return mine_host_setegid(egid);
}
int getgroups(int count, gid_t *groups) {
    return mine_host_getgroups(count, groups);
}
int setgroups(int count, const gid_t *groups) {
    return mine_host_setgroups(count, groups);
}
int initgroups(const char *name, gid_t base) {
    return mine_host_initgroups(name, base);
}
char *getlogin(void) {
    static _Thread_local char name[256];
    return mine_host_getlogin(name, sizeof(name)) ? NULL : name;
}
int getlogin_r(char *name, size_t length) {
    return mine_host_getlogin(name, length);
}
int getloadavg(double *averages, int count) {
    return mine_host_getloadavg(averages, count);
}
int issetugid(void) {
    return mine_host_issetugid();
}
int gethostname(char *name, size_t size) {
    return mine_host_gethostname(name, size);
}
void _Exit(int status) {
    _exit(status);
}

int system(const char *command) {
    return mine_host_system(command);
}
