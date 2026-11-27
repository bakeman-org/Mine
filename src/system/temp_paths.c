/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

int mkpathat_np(int directory,const char *source,mode_t mode) {
    if (!source) return EINVAL;
    if (!*source) return ENOENT;
    size_t length=strnlen(source,PATH_MAX);
    if (length>=PATH_MAX) return ENAMETOOLONG;
    int previous=errno;
    char path[PATH_MAX];
    memcpy(path,source,length+1);
    while (length>1 && path[length-1]=='/') path[--length]=0;
    int result=0;
    for (char *part=path+(*path=='/');; ++part) {
        if (*part && *part!='/') continue;
        bool leaf=!*part;
        if (!leaf && (part==path || part[-1]=='/')) continue;
        *part=0;
        if (mkdirat(directory,path,leaf?mode:0777)) {
            result=errno;
            if (result!=EEXIST) break;
            struct stat info;
            if (fstatat(directory,path,&info,0)) { result=errno;break; }
            if (!S_ISDIR(info.st_mode)) { result=ENOTDIR;break; }
            if (leaf) break;
            result=0;
        } else if (!leaf) {
            struct stat info;
            if (fstatat(directory,path,&info,0)) { result=errno;break; }
            if ((info.st_mode&0300)!=0300 &&
                fchmodat(directory,path,(info.st_mode&ALLPERMS)|0300,0)) { result=errno;break; }
        }
        if (leaf) break;
        *part='/';
    }
    errno=previous;
    return result;
}

int mkpath_np(const char *source,mode_t mode) {
    return mkpathat_np(AT_FDCWD,source,mode);
}

int mkostempsat_np(int directory,char *path,int suffix,int flags) {
    const int allowed=O_APPEND|O_CLOEXEC|O_SHLOCK|O_EXLOCK|O_SYNC|O_DSYNC;
    if (!path || suffix<0 || (flags&~allowed)) { errno=EINVAL;return -1; }
    size_t length=strlen(path);
    if ((size_t)suffix>length) { errno=EINVAL;return -1; }
    size_t end=length-suffix,start=end;
    while (start && path[start-1]=='X') --start;
    if (end-start<6 || strchr(path+end,'/')) { errno=EINVAL;return -1; }
    static const char alphabet[]="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
    for (unsigned attempt=0;attempt<128;++attempt) {
        for (size_t i=start;i<end;++i) path[i]=alphabet[arc4random_uniform(sizeof(alphabet)-1)];
        int fd=openat(directory,path,O_RDWR|O_CREAT|O_EXCL|flags,0600);
        if (fd>=0 || errno!=EEXIST) return fd;
    }
    return -1;
}

int mkstempsat_np(int directory,char *path,int suffix) {
    return mkostempsat_np(directory,path,suffix,0);
}
int mkostemps(char *path,int suffix,int flags) {
    return mkostempsat_np(AT_FDCWD,path,suffix,flags);
}
int mkstemps(char *path,int suffix) {
    return mkostempsat_np(AT_FDCWD,path,suffix,0);
}

char *mktemp(char *path) {
    if (!path) { errno = EINVAL; return NULL; }
    size_t length = strlen(path), start = length;
    while (start && path[start - 1] == 'X') --start;
    if (length - start < 6) { path[0] = 0; errno = EINVAL; return path; }
    static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
    struct stat info;
    for (unsigned attempt = 0; attempt < 128; ++attempt) {
        for (size_t i = start; i < length; ++i)
            path[i] = alphabet[arc4random_uniform(sizeof(alphabet) - 1)];
        if (lstat(path, &info) != 0) {
            if (errno != ENOENT) path[0] = 0;
            return path;
        }
    }
    path[0] = 0;
    errno = EEXIST;
    return path;
}

char *tmpnam(char *buffer) {
    static _Thread_local char storage[L_tmpnam];
    if (!buffer) buffer = storage;
    strcpy(buffer, P_tmpdir "tmp.XXXXXXXX");
    return *mktemp(buffer) ? buffer : NULL;
}
