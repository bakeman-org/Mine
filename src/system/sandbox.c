/* SPDX-License-Identifier: MIT */
#include <sandbox.h>
#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
extern int mine_host_sandbox_profile(int,const char *);
const char kSBXProfileNoWrite[]="no-write",kSBXProfileNoWriteExceptTemporary[]="no-write-except-temporary";
const char kSBXProfileNoInternet[]="no-internet",kSBXProfileNoNetwork[]="no-network",kSBXProfilePureComputation[]="pure-computation";
const char * const APP_SANDBOX_READ="com.apple.app-sandbox.read";
const char * const APP_SANDBOX_READ_WRITE="com.apple.app-sandbox.read-write";
static pthread_mutex_t profileLock=PTHREAD_MUTEX_INITIALIZER;
static int installed;
int sandbox_init(const char *name,uint64_t flags,char **message) {
    if(message)*message=NULL;
    int error=EINVAL;
    if(name && flags==SANDBOX_NAMED) {
        int profile=!strcmp(name,kSBXProfileNoWrite)?1:!strcmp(name,kSBXProfileNoWriteExceptTemporary)?2:
                    !strcmp(name,kSBXProfileNoInternet)?3:!strcmp(name,kSBXProfileNoNetwork)?4:0;
        pthread_mutex_lock(&profileLock);
        error=installed?EALREADY:profile ? mine_host_sandbox_profile(profile,profile==2?getenv("TMPDIR"):NULL):ENOTSUP;
        if(!error)installed=1;
        pthread_mutex_unlock(&profileLock);
    }else if(name && flags!=SANDBOX_NAMED)error=ENOTSUP;
    if(!error)return 0;
    if(message)*message=strdup(strerror(error));
    errno=error;return -1;
}
void sandbox_free_error(char *message){free(message);}
/* Linux Landlock grants no revocable cross-process extensions. Reject token
 * requests until such a capability can be honored by the process supervisor. */
char *sandbox_extension_issue_file(const char *className,const char *path,uint32_t flags){
    (void)flags;errno=className&&path?ENOTSUP:EINVAL;return NULL;
}
int64_t sandbox_extension_consume(const char *token){errno=token?ENOTSUP:EINVAL;return -1;}
int sandbox_extension_release(int64_t handle){errno=handle>=0?ENOTSUP:EINVAL;return -1;}
int __sandbox_ms(const char *policy,int call,void *arguments){(void)policy;(void)call;(void)arguments;errno=ENOTSUP;return -1;}

/* Guests run outside any seatbelt container, so every operation is permitted. */
int sandbox_check(pid_t pid,const char *operation,uint64_t filter,...) {
    (void)pid;(void)operation;(void)filter;
    return 1;
}
