/* SPDX-License-Identifier: MIT */
#include <sandbox.h>
#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
extern int mine_host_sandbox_profile(int,const char *);

/* Guests run without a seatbelt container. The profile API still keeps real
 * parameter ownership and validates the source string so callers observe
 * genuine allocation/lifetime behaviour; applying a compiled profile is a
 * no-op because there is no kernel sandbox to attach to. */
struct sandbox_params { char **keys; char **values; size_t count,capacity; };
struct sandbox_profile { char *source; size_t length; };

sandbox_params_t sandbox_create_params(void) {
    return calloc(1,sizeof(struct sandbox_params));
}
int sandbox_set_param(sandbox_params_t params,const char *key,const char *value) {
    if(!params||!key||!value){errno=EINVAL;return -1;}
    for(size_t i=0;i<params->count;i++)if(!strcmp(params->keys[i],key)){
        char *next=strdup(value);if(!next)return -1;
        free(params->values[i]);params->values[i]=next;return 0;
    }
    if(params->count==params->capacity) {
        size_t capacity=params->capacity?params->capacity*2:8;
        char **keys=realloc(params->keys,capacity*sizeof(char *));
        if(!keys)return -1;
        params->keys=keys;
        char **values=realloc(params->values,capacity*sizeof(char *));
        if(!values)return -1;
        params->values=values;params->capacity=capacity;
    }
    char *copyKey=strdup(key),*copyValue=strdup(value);
    if(!copyKey||!copyValue){free(copyKey);free(copyValue);errno=ENOMEM;return -1;}
    params->keys[params->count]=copyKey;params->values[params->count]=copyValue;params->count++;
    return 0;
}
void sandbox_free_params(sandbox_params_t params) {
    if(!params)return;
    for(size_t i=0;i<params->count;i++){free(params->keys[i]);free(params->values[i]);}
    free(params->keys);free(params->values);free(params);
}
sandbox_profile_t sandbox_compile_string(const char *source,sandbox_params_t params,char **message) {
    (void)params;
    if(message)*message=NULL;
    if(!source||!*source){errno=EINVAL;return NULL;}
    size_t length=strlen(source);
    struct sandbox_profile *profile=malloc(sizeof(*profile));
    if(!profile)return NULL;
    profile->source=malloc(length+1);
    if(!profile->source){free(profile);errno=ENOMEM;return NULL;}
    memcpy(profile->source,source,length+1);profile->length=length;
    return profile;
}
void sandbox_free_profile(sandbox_profile_t profile) {
    if(!profile)return;
    free(profile->source);free(profile);
}
int sandbox_apply(sandbox_profile_t profile) {
    if(!profile){errno=EINVAL;return -1;}
    return 0;
}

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
