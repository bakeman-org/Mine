/* SPDX-License-Identifier: MIT -- Darwin x86_64 fd-set and UNIX2003 entry. */
#pragma once
#include <stdint.h>
#include <string.h>
#include <sys/time.h>
#ifndef FD_SETSIZE
#define FD_SETSIZE 1024
#endif
typedef int32_t fd_mask;
typedef struct fd_set { int32_t fds_bits[(FD_SETSIZE+31)/32]; } fd_set;
#ifdef __cplusplus
extern "C" {
#endif
int __darwin_check_fd_set_overflow(int,const void *,int);
#if defined(_DARWIN_UNLIMITED_SELECT) || defined(_DARWIN_C_SOURCE)
int select(int,fd_set *,fd_set *,fd_set *,struct timeval *) __asm("_select$DARWIN_EXTSN");
#else
int select(int,fd_set *,fd_set *,fd_set *,struct timeval *) __asm("_select$1050");
#endif
#ifdef __cplusplus
}
#endif
static inline int mine_fd_valid(int fd,const fd_set *set) {
#if defined(_DARWIN_UNLIMITED_SELECT) || defined(_DARWIN_C_SOURCE)
    return __darwin_check_fd_set_overflow(fd,set,1);
#else
    return __darwin_check_fd_set_overflow(fd,set,0);
#endif
}
#define FD_ZERO(set) memset((set),0,sizeof(*(set)))
#define FD_COPY(source,target) memcpy((target),(source),sizeof(*(source)))
#define FD_SET(fd,set) do {int mine_fd=(fd);fd_set *mine_set=(set);if(mine_fd_valid(mine_fd,mine_set))mine_set->fds_bits[(unsigned)mine_fd/32] |= (int32_t)(1u<<((unsigned)mine_fd%32));}while(0)
#define FD_CLR(fd,set) do {int mine_fd=(fd);fd_set *mine_set=(set);if(mine_fd_valid(mine_fd,mine_set))mine_set->fds_bits[(unsigned)mine_fd/32] &= (int32_t)~(1u<<((unsigned)mine_fd%32));}while(0)
static inline int mine_fd_isset(int fd,const fd_set *set) {return mine_fd_valid(fd,set) && ((uint32_t)set->fds_bits[(unsigned)fd/32]&(1u<<((unsigned)fd%32)))!=0;}
#define FD_ISSET(fd,set) mine_fd_isset((fd),(set))
