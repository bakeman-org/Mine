/* SPDX-License-Identifier: MIT */
#include <removefile.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

struct _removefile_state {
    removefile_callback_t confirm,error,status;
    void *confirm_context,*error_context,*status_context;
    _Atomic bool cancelled;
    int error_num;
    bool stopped;
};

removefile_state_t removefile_state_alloc(void) { return calloc(1,sizeof(struct _removefile_state)); }
int removefile_state_free(removefile_state_t state) { free(state);return 0; }

int removefile_state_get(removefile_state_t state,uint32_t key,void *out) {
    if (!state || !out) { errno=EINVAL;return -1; }
    switch (key) {
        case REMOVEFILE_STATE_CONFIRM_CALLBACK: *(removefile_callback_t *)out=state->confirm;break;
        case REMOVEFILE_STATE_CONFIRM_CONTEXT: *(void **)out=state->confirm_context;break;
        case REMOVEFILE_STATE_ERROR_CALLBACK: *(removefile_callback_t *)out=state->error;break;
        case REMOVEFILE_STATE_ERROR_CONTEXT: *(void **)out=state->error_context;break;
        case REMOVEFILE_STATE_STATUS_CALLBACK: *(removefile_callback_t *)out=state->status;break;
        case REMOVEFILE_STATE_STATUS_CONTEXT: *(void **)out=state->status_context;break;
        case REMOVEFILE_STATE_ERRNO: *(int *)out=state->error_num;break;
        default: errno=EINVAL;return -1;
    }
    return 0;
}

int removefile_state_set(removefile_state_t state,uint32_t key,const void *value) {
    if (!state) { errno=EINVAL;return -1; }
    switch (key) {
        case REMOVEFILE_STATE_CONFIRM_CALLBACK: state->confirm=(removefile_callback_t)value;break;
        case REMOVEFILE_STATE_CONFIRM_CONTEXT: state->confirm_context=(void *)value;break;
        case REMOVEFILE_STATE_ERROR_CALLBACK: state->error=(removefile_callback_t)value;break;
        case REMOVEFILE_STATE_ERROR_CONTEXT: state->error_context=(void *)value;break;
        case REMOVEFILE_STATE_STATUS_CALLBACK: state->status=(removefile_callback_t)value;break;
        case REMOVEFILE_STATE_STATUS_CONTEXT: state->status_context=(void *)value;break;
        case REMOVEFILE_STATE_ERRNO:
            if (!value) { errno=EINVAL;return -1; }
            state->error_num=*(const int *)value;break;
        default: errno=EINVAL;return -1;
    }
    return 0;
}

int removefile_cancel(removefile_state_t state) {
    if (!state) { errno=EINVAL;return -1; }
    atomic_store(&state->cancelled,true);
    return 0;
}

static bool dot_directory(const char *name) {
    return name[0]=='.' && (!name[1] || (name[1]=='.' && !name[2]));
}

static int visit_error(removefile_state_t state,const char *path,int error,bool root) {
    if (!root && (error==ENOENT || error==ENOTDIR)) return 0;
    state->error_num=error;
    if (state->error && state->error(state,path,state->error_context)!=REMOVEFILE_STOP)
        return 0;
    return error;
}

static bool same_inode(const struct stat *a,const struct stat *b) {
    return a->st_dev==b->st_dev && a->st_ino==b->st_ino;
}

static int visit(int rootfd,const char *name,const char *path,removefile_state_t state,
                 removefile_flags_t flags,dev_t device,bool root) {
    if (atomic_load(&state->cancelled)) return ECANCELED;
    struct stat initial;
    if (fstatat(rootfd,name,&initial,AT_SYMLINK_NOFOLLOW))
        return visit_error(state,path,errno,root);
    bool directory=S_ISDIR(initial.st_mode);
    if (root) device=initial.st_dev;
    if (directory && initial.st_dev!=device && !(flags&REMOVEFILE_CROSS_MOUNT)) return 0;
    if (state->confirm) {
        int action=state->confirm(state,path,state->confirm_context);
        if (atomic_load(&state->cancelled)) return ECANCELED;
        if (action==REMOVEFILE_STOP) state->stopped=true;
        if (action!=REMOVEFILE_PROCEED) return 0;
    }
    if (directory && (flags&(REMOVEFILE_RECURSIVE|REMOVEFILE_RECURSIVE_SLIM))) {
        int fd=openat(rootfd,name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
        if (fd<0) return visit_error(state,path,errno,root);
        struct stat opened;
        int error=fstat(fd,&opened) ? errno : !same_inode(&initial,&opened) ? ESTALE : 0;
        DIR *stream=error ? NULL : fdopendir(fd);
        if (!stream) {
            if (!error) error=errno;
            close(fd);
            return visit_error(state,path,error,root);
        }
        const size_t path_length=strlen(path);
        while (!error && !state->stopped) {
            if (atomic_load(&state->cancelled)) { error=ECANCELED;break; }
            errno=0;
            const struct dirent *entry=readdir(stream);
            if (!entry) {
                if (errno) error=visit_error(state,path,errno,root);
                break;
            }
            if (dot_directory(entry->d_name)) continue;
            size_t name_length=strlen(entry->d_name);
            char *child=malloc(path_length+name_length+2);
            if (!child) { error=ENOMEM;break; }
            memcpy(child,path,path_length);
            child[path_length]='/';
            memcpy(child+path_length+1,entry->d_name,name_length+1);
            error=visit(fd,entry->d_name,child,state,flags,device,false);
            free(child);
        }
        closedir(stream);
        if (error || state->stopped) return error;
    }
    if (root && (flags&REMOVEFILE_KEEP_PARENT)) return 0;
    if (atomic_load(&state->cancelled)) return ECANCELED;
    struct stat entry;
    if (fstatat(rootfd,name,&entry,AT_SYMLINK_NOFOLLOW))
        return visit_error(state,path,errno,root);
    if (!same_inode(&initial,&entry)) return visit_error(state,path,ESTALE,root);
    if (unlinkat(rootfd,name,directory?AT_REMOVEDIR:0))
        return visit_error(state,path,errno,root);
    if (state->status && state->status(state,path,state->status_context)==REMOVEFILE_STOP)
        state->stopped=true;
    return 0;
}

int removefileat(int fd,const char *path,removefile_state_t state,removefile_flags_t flags) {
    struct _removefile_state local={0};
    if (!state) state=&local;
    atomic_store(&state->cancelled,false);
    state->stopped=false;state->error_num=0;
    const removefile_flags_t supported=REMOVEFILE_RECURSIVE|REMOVEFILE_KEEP_PARENT|
        REMOVEFILE_CROSS_MOUNT|REMOVEFILE_ALLOW_LONG_PATHS|REMOVEFILE_RECURSIVE_SLIM;
    int error=0;
    if (!path) error=EINVAL;
    else if (flags&~supported) error=ENOTSUP;
    else if (strnlen(path,(flags&REMOVEFILE_ALLOW_LONG_PATHS)?8192:PATH_MAX)>=
             ((flags&REMOVEFILE_ALLOW_LONG_PATHS)?8192:PATH_MAX)) error=ENAMETOOLONG;
    else {
        char *name=strdup(path);
        if (!name) error=ENOMEM;
        else {
            size_t length=strlen(name);
            while (length>1 && name[length-1]=='/') name[--length]=0;
            char *slash=strrchr(name,'/');
            const char *last=slash?slash+1:name;
            if (!length) error=ENOENT;
            else if (!*last || dot_directory(last)) error=EINVAL;
            else {
                int parent=fd;
                if (slash) {
                    *slash=0;
                    parent=openat(fd,slash==name?"/":name,O_RDONLY|O_DIRECTORY|O_CLOEXEC);
                }
                if (parent<0 && slash) error=errno;
                else {
                    if (length<strlen(path)) {
                        struct stat info;
                        if (fstatat(parent,last,&info,AT_SYMLINK_NOFOLLOW)) error=errno;
                        else if (!S_ISDIR(info.st_mode)) error=ENOTDIR;
                    }
                    if (!error) error=visit(parent,last,path,state,flags,0,true);
                    if (slash) close(parent);
                }
            }
            free(name);
        }
    }
    if (atomic_load(&state->cancelled)) error=ECANCELED;
    state->error_num=error;
    if (!error) return 0;
    errno=error;return -1;
}

int removefile(const char *path,removefile_state_t state,removefile_flags_t flags) {
    return removefileat(AT_FDCWD,path,state,flags);
}
