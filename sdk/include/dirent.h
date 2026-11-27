/* SPDX-License-Identifier: MIT -- Darwin x86_64 INODE64 ABI. */
#ifndef MINE_DIRENT_H
#define MINE_DIRENT_H
#include <sys/types.h>
struct dirent {
    ino_t d_ino;
    unsigned long long d_seekoff;
    unsigned short d_reclen, d_namlen;
    unsigned char d_type;
    char d_name[1024];
};
typedef struct {
    int __dd_fd;
    size_t __dd_loc, __dd_size;
    char *__dd_buf;
    int __dd_len;
    long __dd_seek, __padding;
    int __dd_flags;
    pthread_mutex_t __dd_lock;
    void *__dd_td;
} DIR;
#define DT_UNKNOWN 0
#define DT_FIFO 1
#define DT_CHR 2
#define DT_DIR 4
#define DT_BLK 6
#define DT_REG 8
#define DT_LNK 10
#define DT_SOCK 12
#define DT_WHT 14
/* Public directory policy bits; no internal read-all/skip-read cache state. */
#define DTF_HIDEW 1
#define DTF_NODUP 2
#define DTF_REWIND 4
#ifdef __cplusplus
extern "C" {
#endif
DIR *__opendir2(const char *,int) __asm("___opendir2$INODE64");
DIR *opendir(const char *) __asm("_opendir$INODE64");
DIR *fdopendir(int) __asm("_fdopendir$INODE64");
struct dirent *readdir(DIR *) __asm("_readdir$INODE64");
int readdir_r(DIR *, struct dirent *, struct dirent **) __asm("_readdir_r$INODE64");
int alphasort(const struct dirent **,const struct dirent **) __asm("_alphasort$INODE64");
int scandir(const char *,struct dirent ***,int (*)(const struct dirent *),
            int (*)(const struct dirent **,const struct dirent **)) __asm("_scandir$INODE64");
int closedir(DIR *);
void rewinddir(DIR *) __asm("_rewinddir$INODE64");
long telldir(DIR *);
void seekdir(DIR *, long);
int dirfd(DIR *);
#ifdef __cplusplus
}
#endif
#endif
