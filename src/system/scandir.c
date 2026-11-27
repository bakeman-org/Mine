/* SPDX-License-Identifier: MIT -- own Darwin INODE64 enumeration and guest-only typed sorting. */
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef int (*DirectoryOrder)(const struct dirent **,const struct dirent **);
static int compareEntries(struct dirent **entries,size_t a,size_t b,DirectoryOrder order){
    return order((const struct dirent **)(void*)(entries+a),(const struct dirent **)(void*)(entries+b));
}
static void exchangeEntries(struct dirent **entries,size_t a,size_t b){
    struct dirent *entry=entries[a];entries[a]=entries[b];entries[b]=entry;
}
static void siftEntries(struct dirent **entries,size_t root,size_t count,DirectoryOrder order){
    while(root<count/2){
        size_t child=root*2+1;
        if(child+1<count&&compareEntries(entries,child,child+1,order)<0)child++;
        if(compareEntries(entries,root,child,order)>=0)return;
        exchangeEntries(entries,root,child);root=child;
    }
}
static void orderEntries(struct dirent **entries,size_t count,DirectoryOrder order){
    if(!order||count<2)return;
    for(size_t n=count/2;n;n--)siftEntries(entries,n-1,count,order);
    for(size_t n=count;n>1;n--){exchangeEntries(entries,0,n-1);siftEntries(entries,0,n-1,order);}
}
int alphasort(const struct dirent **a,const struct dirent **b){return strcoll((*a)->d_name,(*b)->d_name);}
int scandir(const char *path,struct dirent ***out,int (*selectEntry)(const struct dirent *),DirectoryOrder order){
    if(!path||!out){errno=EINVAL;return -1;}
    DIR *directory=opendir(path);if(!directory)return -1;
    size_t count=0,capacity=32;struct dirent **entries=malloc(capacity*sizeof(*entries));
    int error=entries?0:ENOMEM;
    while(!error){
        errno=0;struct dirent *entry=readdir(directory);
        if(!entry){error=errno;break;}
        if(selectEntry&&!selectEntry(entry))continue;
        if(count==INT_MAX){error=EOVERFLOW;break;}
        if(count==capacity){
            size_t next=capacity>INT_MAX/2?(size_t)INT_MAX:capacity*2;
            if(next<=capacity||next>SIZE_MAX/sizeof(*entries)){error=ENOMEM;break;}
            struct dirent **grown=realloc(entries,next*sizeof(*entries));
            if(!grown){error=ENOMEM;break;}entries=grown;capacity=next;
        }
        struct dirent *copy=malloc(sizeof(*copy));if(!copy){error=ENOMEM;break;}
        // readdir has already converted the native entry to the guest ABI.
        // The copied object remains independently owned after closedir.
        memcpy(copy,entry,sizeof(*copy));entries[count++]=copy;
    }
    if(error){closedir(directory);for(size_t n=0;n<count;n++)free(entries[n]);free(entries);errno=error;return -1;}
    orderEntries(entries,count,order);int saved=errno;closedir(directory);errno=saved;
    *out=entries;return (int)count;
}

#ifdef __arm64__
// Mach-O ARM64 callers use the unadorned 64-bit directory ABI names.
int arm64_alphasort(const struct dirent **, const struct dirent **) __asm("_alphasort");
int arm64_alphasort(const struct dirent **left, const struct dirent **right) {
    return alphasort(left, right);
}
int arm64_scandir(const char *, struct dirent ***, int (*)(const struct dirent *),
                   DirectoryOrder) __asm("_scandir");
int arm64_scandir(const char *path, struct dirent ***entries,
                   int (*selectEntry)(const struct dirent *), DirectoryOrder order) {
    return scandir(path, entries, selectEntry, order);
}
#endif
