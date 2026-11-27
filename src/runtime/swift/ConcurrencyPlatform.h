/* SPDX-License-Identifier: MIT -- private platform utility, no public System substitute. */
#pragma once
#include <stddef.h>
/* Used by Swift StackAllocator only to erase an analysis metadata pointer before free. */
static inline int mine_swift_memset_s(void *target,size_t capacity,int byte,size_t count){
    if(!target)return 22;
    const size_t written=count>capacity?capacity:count;
    volatile unsigned char *p=(volatile unsigned char*)target;
    for(size_t i=0;i<written;i++)p[i]=(unsigned char)byte;
    return count>capacity?22:0;
}
#define memset_s mine_swift_memset_s

#ifndef __STRING
#define __STRING(x) #x
#endif
