/* SPDX-License-Identifier: MIT -- Darwin LP64 resolver ABI declarations. */
#pragma once
#include <netinet/in.h>
#include <stdint.h>
#define MAXNS 3
#define MAXDNSRCH 6
#define MAXRESOLVSORT 10
#define RES_INIT 1UL
#define RES_RECURSE 0x40UL
#define RES_DEFNAMES 0x80UL
#define RES_DNSRCH 0x200UL
struct __res_9_state_ext;
struct __res_9_state {
    int retrans,retry;
    unsigned long options;
    int nscount;
    struct sockaddr_in nsaddr_list[3];
    unsigned short id;
    char *dnsrch[7];
    char defdname[256];
    unsigned long pfcode;
    unsigned ndots:4,nsort:4;
    char unused[3];
    struct { struct in_addr addr;uint32_t mask; } sort_list[10];
    void *qhook,*rhook;
    int res_h_errno,_vcsock;
    unsigned _flags,_pad;
    union {
        char pad[72-4*sizeof(int)-3*sizeof(void*)];
        struct { uint16_t nscount,nstimes[3];int nssocks[3];struct __res_9_state_ext *ext; } _ext;
    } _u;
    unsigned char *_rnd;
};
typedef struct __res_9_state *res_9_state;
union res_9_sockaddr_union { struct sockaddr_in sin;struct sockaddr_in6 sin6;int32_t align;char space[128]; };
#define __res_state __res_9_state
#define res_state res_9_state
#define res_sockaddr_union res_9_sockaddr_union
#define res_init res_9_init
#define res_close res_9_close
#define res_ninit res_9_ninit
#define res_nclose res_9_nclose
#define res_getservers res_9_getservers
#define res_ndestroy res_9_ndestroy
#define res_dn_expand res_9_dn_expand
#define res_setservers res_9_setservers
#define res_mkquery res_9_mkquery
#define res_nmkquery res_9_nmkquery
#define res_nsend res_9_nsend
#define res_nquery res_9_nquery
#define res_nquerydomain res_9_nquerydomain
#define res_nsearch res_9_nsearch
#ifdef __cplusplus
extern "C" {
#endif
extern struct __res_9_state _res;
int res_9_init(void);
void res_9_close(void);
int res_9_ninit(res_9_state);
void res_9_nclose(res_9_state);
int res_9_getservers(res_9_state,union res_9_sockaddr_union *,int);
int res_9_setservers(res_9_state,const union res_9_sockaddr_union *,int);
int res_9_dn_expand(const unsigned char *,const unsigned char *,const unsigned char *,char *,int);
int res_9_mkquery(int,const char *,int,int,const unsigned char *,int,const unsigned char *,unsigned char *,int);
int res_9_nmkquery(res_9_state,int,int,const char *,int,const unsigned char *,int,unsigned char *,int);
int res_9_nsend(res_9_state,const unsigned char *,int,unsigned char *,int);
int res_9_nquery(res_9_state,const char *,int,int,unsigned char *,int);
int res_9_nquerydomain(res_9_state,const char *,const char *,int,int,unsigned char *,int);
int res_9_nsearch(res_9_state,const char *,int,int,unsigned char *,int);
void res_9_ndestroy(res_9_state);
#ifdef __cplusplus
}
#endif
