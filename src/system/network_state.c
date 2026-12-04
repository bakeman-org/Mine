/* SPDX-License-Identifier: MIT */
#include <mine/network_state_abi.h>
#include <mine/resolver_abi.h>
extern int mine_host_resolver_snapshot(struct mine_resolver_config *);
int mine_resolver_snapshot(struct mine_resolver_config *out) { return mine_host_resolver_snapshot(out); }
extern int mine_host_network_primary_ipv4(struct mine_primary_ipv4 *);
int mine_network_primary_ipv4(struct mine_primary_ipv4 *out) {return mine_host_network_primary_ipv4(out);}
#include <sys/select.h>
#include <sys/resource.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <errno.h>
#include <dnsinfo.h>
#include <arpa/inet.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(sizeof(dns_resolver_t)==96 && sizeof(dns_config_t)==48,"Darwin dnsinfo sizes");
_Static_assert(offsetof(dns_resolver_t,nameserver)==12 && offsetof(dns_resolver_t,search)==28 &&
               offsetof(dns_config_t,resolver)==4 && offsetof(dns_config_t,generation)==24,
               "Darwin dnsinfo packed pointer offsets");

static pthread_mutex_t resolverVersionLock=PTHREAD_MUTEX_INITIALIZER;
static pthread_once_t resolverVersionOnce=PTHREAD_ONCE_INIT;
static struct mine_resolver_config previousResolver;
static uint64_t resolverGeneration;
static int resolverVersionKnown, previousResolverValid;
static void resolverPrepareFork(void) {pthread_mutex_lock(&resolverVersionLock);}
static void resolverFinishFork(void) {pthread_mutex_unlock(&resolverVersionLock);}
static void resolverInitializeVersion(void) {
    pthread_atfork(resolverPrepareFork,resolverFinishFork,resolverFinishFork);
}
int mine_resolver_snapshot_version(struct mine_resolver_config *out,uint64_t *generation) {
    struct mine_resolver_config value={0};
    int status=mine_resolver_snapshot(&value),saved=errno;
    /* res_ninit chooses a new query ID at each read; it is not configuration.
     * The bridge zeroes padding and unused slots before encoding its values. */
    value.id=0;
    pthread_once(&resolverVersionOnce,resolverInitializeVersion);
    pthread_mutex_lock(&resolverVersionLock);
    int valid=status==0;
    if(!resolverVersionKnown || valid!=previousResolverValid ||
       (valid && memcmp(&value,&previousResolver,sizeof(value)))) {
        if(!++resolverGeneration)++resolverGeneration;
        previousResolver=value;
        previousResolverValid=valid;
        resolverVersionKnown=1;
    }
    if(generation)*generation=resolverGeneration;
    pthread_mutex_unlock(&resolverVersionLock);
    if(!status && out)*out=value;
    errno=saved;
    return status;
}

/* One allocation owns the complete public graph. This is the actual host
 * namespace's default resolver, not a fabricated macOS service or mDNS entry. */
struct MineDNSConfiguration {
    dns_config_t config;
    dns_resolver_t resolver;
    dns_resolver_t *resolvers[1];
    struct sockaddr *servers[3];
    union { uint64_t alignment; unsigned char bytes[128]; } addresses[3];
    char *search[7];
    dns_sortaddr_t *sort[10],sortStorage[10];
    char domain[256],searchStorage[6][256],options[128];
};
const char *dns_configuration_notify_key(void) {
    return "com.apple.system.SystemConfiguration.dns_configuration";
}
dns_config_t *dns_configuration_copy(void) {
    struct mine_resolver_config snapshot;
    uint64_t generation;
    if(mine_resolver_snapshot_version(&snapshot,&generation))return NULL;
    if(snapshot.count<1 || snapshot.count>3 || snapshot.sort_count<0 || snapshot.sort_count>10) {
        errno=EINVAL;return NULL;
    }
    struct MineDNSConfiguration *value=calloc(1,sizeof(*value));
    if(!value)return NULL;
    value->config.n_resolver=1;
    value->config.resolver=value->resolvers;
    value->config.generation=generation;
    value->config.version=DNSINFO_VERSION;
    value->resolvers[0]=&value->resolver;
    value->resolver.n_nameserver=snapshot.count;
    value->resolver.nameserver=value->servers;
    value->resolver.search_order=DEFAULT_SEARCH_ORDER;
    value->resolver.flags=DNS_RESOLVER_FLAGS_REQUEST_ALL_RECORDS;
    value->resolver.timeout=snapshot.retrans>0 ? (uint32_t)snapshot.retrans : 0;
    for(int i=0;i<snapshot.count;i++) {
        struct sockaddr *address=(struct sockaddr *)snapshot.servers[i];
        size_t length=address->sa_family==AF_INET ? sizeof(struct sockaddr_in) :
            address->sa_family==AF_INET6 ? sizeof(struct sockaddr_in6) : 0;
        if(!length || address->sa_len!=length) {free(value);errno=EAFNOSUPPORT;return NULL;}
        memcpy(value->addresses[i].bytes,address,length);
        value->servers[i]=(struct sockaddr *)value->addresses[i].bytes;
    }
    /* Both sockaddr families place the network-order port at byte two. */
    uint16_t port;
    memcpy(&port,snapshot.servers[0]+2,sizeof(port));
    value->resolver.port=ntohs(port);
    memcpy(value->domain,snapshot.domain,sizeof(value->domain));
    if(value->domain[0])value->resolver.domain=value->domain;
    memcpy(value->searchStorage,snapshot.search,sizeof(value->searchStorage));
    for(int i=0;i<6 && value->searchStorage[i][0];i++)
        value->search[value->resolver.n_search++]=value->searchStorage[i];
    if(value->resolver.n_search)value->resolver.search=value->search;
    value->resolver.n_sortaddr=snapshot.sort_count;
    for(int i=0;i<snapshot.sort_count;i++) {
        value->sortStorage[i].address.s_addr=snapshot.sort[i].address;
        value->sortStorage[i].mask.s_addr=snapshot.sort[i].mask;
        value->sort[i]=&value->sortStorage[i];
    }
    if(snapshot.sort_count)value->resolver.sortaddr=value->sort;
    snprintf(value->options,sizeof(value->options),"ndots:%d timeout:%d attempts:%d%s%s",
        snapshot.ndots,snapshot.retrans,snapshot.retry,
        snapshot.options&0x4000 ? " rotate" : "",snapshot.options&0x40000000ULL ? " edns0" : "");
    value->resolver.options=value->options;
    return &value->config;
}
void dns_configuration_free(dns_config_t *value) {free(value);}

extern int mine_host_network_select(int,fd_set *,fd_set *,fd_set *,const struct timeval *);
extern int mine_host_network_setpriority(int,unsigned int,int);
extern int mine_host_network_getpriority(int,unsigned int);
int select(int count,fd_set *readers,fd_set *writers,fd_set *exceptions,struct timeval *timeout) {
    pthread_testcancel();
    if(count>1024){errno=EINVAL;return -1;}
    int result=mine_host_network_select(count,readers,writers,exceptions,timeout);pthread_testcancel();return result;
}
int mine_select_extended(int,fd_set *,fd_set *,fd_set *,struct timeval *) __asm("_select$DARWIN_EXTSN");
int mine_select_extended(int count,fd_set *readers,fd_set *writers,fd_set *exceptions,struct timeval *timeout) {
    pthread_testcancel();int result=mine_host_network_select(count,readers,writers,exceptions,timeout);pthread_testcancel();return result;
}
int mine_select_extended_nocancel(int,fd_set *,fd_set *,fd_set *,struct timeval *) __asm("_select$DARWIN_EXTSN$NOCANCEL");
int mine_select_extended_nocancel(int count,fd_set *readers,fd_set *writers,fd_set *exceptions,struct timeval *timeout) {
    if(count>1024){errno=EINVAL;return -1;}
    return mine_host_network_select(count,readers,writers,exceptions,timeout);
}
int mine_select_legacy(int,fd_set *,fd_set *,fd_set *,struct timeval *) __asm("_select");
int mine_select_legacy(int n,fd_set*r,fd_set*w,fd_set*x,struct timeval*t) {return select(n,r,w,x,t);}
int setpriority(int which,unsigned int who,int priority) {return mine_host_network_setpriority(which,who,priority);}
int getpriority(int which, unsigned int who);
int nice(int increment) { return setpriority(PRIO_PROCESS, 0, getpriority(PRIO_PROCESS, 0) + increment); }
int getpriority(int which,unsigned int who) {return mine_host_network_getpriority(which,who);}
int __darwin_check_fd_set_overflow(int fd,const void *pointer,int unlimited) {
    if(fd<0){fputs("mine: FD_SET negative descriptor\n",stderr);return 0;}
    if(fd<FD_SETSIZE || unlimited)return 1;
    uintptr_t top=(uintptr_t)pthread_get_stackaddr_np(pthread_self()),address=(uintptr_t)pointer;
    size_t size=pthread_get_stacksize_np(pthread_self());
    if(size>=sizeof(fd_set) && address>=top-size && address<=top-sizeof(fd_set)) {
        fputs("mine: FD_SET stack capacity exceeded\n",stderr);return 0;
    }
    return 1;
}

extern int mine_host_network_path_snapshot(struct mine_network_path *,struct mine_network_interface *,uint32_t);
extern int mine_host_network_events_open(void);
extern int mine_host_network_events_drain(int);
int mine_network_path_snapshot(struct mine_network_path *p,struct mine_network_interface *i,uint32_t c){return mine_host_network_path_snapshot(p,i,c);}
int mine_network_events_open(void){return mine_host_network_events_open();}
int mine_network_events_drain(int fd){return mine_host_network_events_drain(fd);}
