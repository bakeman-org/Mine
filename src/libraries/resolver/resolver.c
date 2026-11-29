/* SPDX-License-Identifier: MIT -- own Darwin resolver config / ownership APIs. */
#include <resolv.h>
#include <mine/resolver_abi.h>
#include <pthread.h>
#include <errno.h>
#include <stdio.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
_Static_assert(sizeof(struct __res_9_state)==552,"Darwin LP64 resolver552");
_Static_assert(offsetof(struct __res_9_state,dnsrch)==72&&offsetof(struct __res_9_state,_u)==512&&offsetof(struct __res_9_state,_rnd)==544,"Darwin LP64 fields");
_Static_assert(sizeof(union res_9_sockaddr_union)==128&&sizeof(struct sockaddr_in)==16&&sizeof(struct sockaddr_in6)==28,"Darwin sockaddr values");
extern int mine_host_resolver_snapshot(struct mine_resolver_config *);
struct OwnedResolver {
    res_9_state owner;
    union res_9_sockaddr_union servers[3];
    char search[6][256];
    struct OwnedResolver *next;
};
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static struct OwnedResolver *owned;
struct __res_9_state _res={._vcsock=-1};
static struct OwnedResolver **find(res_9_state state){struct OwnedResolver**p=&owned;while(*p&&(*p)->owner!=state)p=&(*p)->next;return p;}
static void discard(res_9_state state) {
    struct OwnedResolver**p=find(state);if(*p){struct OwnedResolver*old=*p;*p=old->next;free(old);}
}
static void close_sockets(res_9_state state) {
    if (!(state->options&RES_INIT))
        return;
    if (state->_vcsock>=0) {
        close(state->_vcsock);
        state->_vcsock=-1;
        state->_flags&=~3u; /* RES_F_VC | RES_F_CONN */
    }
    for (unsigned i=0;i<state->_u._ext.nscount&&i<MAXNS;i++) {
        if (state->_u._ext.nssocks[i]>=0) {
            close(state->_u._ext.nssocks[i]);
            state->_u._ext.nssocks[i]=-1;
        }
    }
}
static int init_resolver(res_9_state state,int preserve_options) {
    if(!state){errno=EFAULT;return-1;}
    struct mine_resolver_config snapshot;
    if(mine_host_resolver_snapshot(&snapshot))return-1;
    if(snapshot.count<1||snapshot.count>3||snapshot.ndots<0||snapshot.ndots>15){errno=EINVAL;return-1;}
    struct OwnedResolver*entry=calloc(1,sizeof(*entry));if(!entry){errno=ENOMEM;return-1;}
    entry->owner=state;
    memcpy(entry->servers,snapshot.servers,sizeof(entry->servers));memcpy(entry->search,snapshot.search,sizeof(entry->search));
    pthread_mutex_lock(&lock);
    if (*find(state))
        close_sockets(state);
    if (preserve_options) {
        if (state->retrans) snapshot.retrans=state->retrans;
        if (state->retry) snapshot.retry=state->retry;
        if (state->options&RES_INIT) snapshot.options=state->options;
    }
    discard(state);
    memset(state,0,sizeof(*state));
    state->retrans=snapshot.retrans;state->retry=snapshot.retry;state->options=(unsigned long)snapshot.options|RES_INIT;state->nscount=snapshot.count;state->id=snapshot.id;state->ndots=snapshot.ndots;state->nsort=snapshot.sort_count;state->_vcsock=-1;state->_pad=9;
    for(unsigned i=0;i<3;i++){state->_u._ext.nssocks[i]=-1;if(entry->servers[i].sin.sin_family==AF_INET)state->nsaddr_list[i]=entry->servers[i].sin;}
    memcpy(state->defdname,snapshot.domain,sizeof(state->defdname));
    for(unsigned i=0;i<6;i++)if(entry->search[i][0])state->dnsrch[i]=entry->search[i];
    for(unsigned i=0;i<state->nsort;i++){state->sort_list[i].addr.s_addr=snapshot.sort[i].address;state->sort_list[i].mask=snapshot.sort[i].mask;}
    state->_u._ext.ext=(struct __res_9_state_ext *)entry;entry->next=owned;owned=entry;pthread_mutex_unlock(&lock);return 0;
}
int res_9_ninit(res_9_state state) { return init_resolver(state,0); }
int res_9_init(void) { return init_resolver(&_res,1); }
void res_9_nclose(res_9_state state) {
    if (!state)return;
    pthread_mutex_lock(&lock);
    close_sockets(state);
    pthread_mutex_unlock(&lock);
}
void res_9_close(void) { res_9_nclose(&_res); }
int res_9_getservers(res_9_state state,union res_9_sockaddr_union *set,int capacity) {
    if(!state){errno=EFAULT;return-1;}
    if(capacity>0&&!set){errno=EFAULT;return-1;}
    pthread_mutex_lock(&lock);int count=state->nscount;
    if(count<0||count>3){pthread_mutex_unlock(&lock);errno=EINVAL;return-1;}
    struct OwnedResolver*entry=*find(state);
    for(int i=0;i<count&&i<capacity;i++){
        const union res_9_sockaddr_union*address=entry?&entry->servers[i]:NULL;
        if(address&&address->sin.sin_family==AF_INET6)memcpy(&set[i].sin6,&address->sin6,sizeof(set[i].sin6));
        else if(address&&address->sin.sin_family==AF_INET)memcpy(&set[i].sin,&address->sin,sizeof(set[i].sin));
        else if(state->nsaddr_list[i].sin_family==AF_INET)memcpy(&set[i].sin,&state->nsaddr_list[i],sizeof(set[i].sin));
        else set[i].sin.sin_family=0;
    }
    pthread_mutex_unlock(&lock);return count;
}
/* DNS name decompression. Compression pointers must move backwards within
 * the message; the returned length counts only bytes from the original src. */
int res_9_dn_expand(const unsigned char *message,const unsigned char *end,
                    const unsigned char *source,char *destination,int capacity) {
    if(!message||!end||!source||!destination||capacity<1||source>=end){errno=EINVAL;return-1;}
    const unsigned char *cursor=source;
    int consumed=0,written=0,jumped=0;
    for(;;) {
        if(cursor>=end)return-1;
        int length=*cursor++;
        if(!jumped)++consumed;
        if(!length)break;
        if(length&0xC0) {
            if((length&0xC0)!=0xC0||cursor>=end)return-1;
            int offset=((length&0x3F)<<8)|*cursor++;
            if(!jumped)++consumed;
            const unsigned char *target=message+offset;
            if(target>=cursor||target<message||target>=end)return-1;
            jumped=1;cursor=target;continue;
        }
        if(length>63||cursor+length>end||written+length+1>capacity)return-1;
        if(!jumped)consumed+=length;
        memcpy(destination+written,cursor,(size_t)length);
        written+=length;destination[written++]='.';
        cursor+=length;
    }
    if(written)destination[written-1]='\0';
    else destination[0]='\0';
    return consumed;
}
int res_9_setservers(res_9_state state,const union res_9_sockaddr_union *set,int count) {
    if(!state||count<0||count>MAXNS||(count&&!set)){errno=EINVAL;return -1;}
    pthread_mutex_lock(&lock);
    struct OwnedResolver *entry=*find(state);
    if(!entry){pthread_mutex_unlock(&lock);errno=EINVAL;return -1;}
    for(int i=0;i<count;++i)entry->servers[i]=set[i];
    state->nscount=count;
    for(int i=0;i<MAXNS;++i) {
        if(i<count&&entry->servers[i].sin.sin_family==AF_INET)state->nsaddr_list[i]=entry->servers[i].sin;
        else memset(&state->nsaddr_list[i],0,sizeof(state->nsaddr_list[i]));
    }
    if(entry->owner->_u._ext.nscount)entry->owner->_u._ext.nscount=(unsigned short)count;
    pthread_mutex_unlock(&lock);
    return 0;
}
void res_9_ndestroy(res_9_state state) {
    if(!state)return;
    pthread_mutex_lock(&lock);
    close_sockets(state);
    discard(state);state->_u._ext.ext=NULL;state->_u._ext.nscount=0;
    for(unsigned i=0;i<3;i++)state->_u._ext.nssocks[i]=-1;
    for(unsigned i=0;i<7;i++)state->dnsrch[i]=NULL;
    state->_vcsock=-1;state->_flags=0;state->_rnd=NULL;state->options&=~RES_INIT;
    pthread_mutex_unlock(&lock);
}

/* Dynamic callers also probe the Unix spellings. Their nclose releases the
 * resolver allocations as well as any open sockets. */
#undef res_init
#undef res_ninit
#undef res_nclose
int res_init(void) { return res_9_init(); }
int __res_init(void) { return res_9_init(); }
int res_ninit(res_9_state state) { return res_9_ninit(state); }
int __res_ninit(res_9_state state) { return res_9_ninit(state); }
void res_nclose(res_9_state state) { res_9_ndestroy(state); }
void __res_nclose(res_9_state state) { res_9_ndestroy(state); }

#define QUERY 0
#define C_IN 1
static unsigned short nextId(res_9_state state) {
    pthread_mutex_lock(&lock);
    unsigned short id=++state->id;
    pthread_mutex_unlock(&lock);
    return id;
}
static int put16(unsigned char *buffer,int position,unsigned value) {
    if(position<0||position+2>65535)return -1;
    buffer[position]=(unsigned char)(value>>8);buffer[position+1]=(unsigned char)value;return position+2;
}
static int encodeName(const char *name,unsigned char *buffer,int position,int limit) {
    if(!name||!*name)return -1;
    const unsigned char *cursor=(const unsigned char *)name;
    while(*cursor) {
        const unsigned char *start=cursor;
        while(*cursor&&*cursor!='.')++cursor;
        size_t length=(size_t)(cursor-start);
        if(!length||length>63||position+1+(int)length>=limit)return -1;
        buffer[position++]=(unsigned char)length;
        memcpy(buffer+position,start,length);position+=(int)length;
        if(*cursor=='.')++cursor;
    }
    if(position+1>=limit)return -1;
    buffer[position++]=0;return position;
}
int res_9_nmkquery(res_9_state state,int op,int class,const char *dname,
                   int type,const unsigned char *data,int datalen,unsigned char *buffer,int buflen) {
    if(!state||!dname||!buffer||buflen<12||datalen<0){errno=EINVAL;return -1;}
    memset(buffer,0,(size_t)buflen);
    int at=put16(buffer,0,nextId(state));
    if(at<0)return -1;
    put16(buffer,2,(unsigned)(QUERY<<11)|((state->options&RES_RECURSE)?0x100u:0x100u));
    at=encodeName(dname,buffer,12,buflen);
    if(at<0){errno=EINVAL;return -1;}
    at=put16(buffer,at,(unsigned)type);
    at=put16(buffer,at,(unsigned)class);
    put16(buffer,4,1);
    if(data&&datalen>0&&at+datalen<=buflen){memcpy(buffer+at,data,(size_t)datalen);at+=datalen;put16(buffer,6,(unsigned)datalen);}
    return at;
}
int res_9_mkquery(int op,const char *dname,int class,int type,
                  const unsigned char *data,int datalen,const unsigned char *newrr,
                  unsigned char *buffer,int buflen) {
    (void)newrr;
    struct __res_9_state initial={.id=(unsigned short)getpid(),.options=RES_INIT|RES_RECURSE};
    return res_9_nmkquery(&initial,op,class,dname,type,data,datalen,buffer,buflen);
}
int res_9_nsend(res_9_state state,const unsigned char *message,int length,unsigned char *answer,int capacity) {
    if(!state||!message||!answer||length<12||length>65535||capacity<12){errno=EINVAL;return -1;}
    union res_9_sockaddr_union servers[MAXNS];
    int count=res_9_getservers(state,servers,MAXNS);
    if(count<0)return -1;
    int timeout=state->retrans>0?state->retrans:5;
    int attempts=state->retry>0?state->retry:2;
    int result=-1;
    for(int attempt=0;attempt<attempts;++attempt) {
        for(int index=0;index<count;++index) {
            struct sockaddr_in *address=servers[index].sin.sin_family==AF_INET?&servers[index].sin:NULL;
            if(!address)continue;
            int fd=socket(AF_INET,SOCK_DGRAM,0);
            if(fd<0)return -1;
            struct timeval limit={.tv_sec=timeout};
            setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&limit,sizeof(limit));
            setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&limit,sizeof(limit));
            if(sendto(fd,message,(size_t)length,0,(struct sockaddr *)address,sizeof(*address))==length) {
                ssize_t received=recvfrom(fd,answer,(size_t)capacity,0,NULL,NULL);
                if(received>=12 && !memcmp(message,answer,2)) result=(int)received;
            }
            close(fd);
            if(result>=0) {state->res_h_errno=0;return result;}
        }
    }
    state->res_h_errno=3;
    errno=ETIMEDOUT;
    return -1;
}
int res_9_nquery(res_9_state state,const char *name,int class,int type,unsigned char *answer,int capacity) {
    unsigned char query[65535];
    int length=res_9_nmkquery(state,QUERY,class,name,type,NULL,0,query,sizeof(query));
    if(length<0)return -1;
    return res_9_nsend(state,query,length,answer,capacity);
}
int res_9_nquerydomain(res_9_state state,const char *name,const char *domain,
                       int class,int type,unsigned char *answer,int capacity) {
    if(domain&&*domain) {
        size_t length=strlen(name)+strlen(domain)+2;
        char *full=malloc(length);
        if(!full){errno=ENOMEM;return -1;}
        snprintf(full,length,"%s.%s",name,domain);
        int result=res_9_nquery(state,full,class,type,answer,capacity);
        free(full);
        return result;
    }
    return res_9_nquery(state,name,class,type,answer,capacity);
}
int res_9_nsearch(res_9_state state,const char *name,int class,int type,unsigned char *answer,int capacity) {
    if(!state||!name){errno=EINVAL;return -1;}
    if(strchr(name,'.'))return res_9_nquery(state,name,class,type,answer,capacity);
    for(int i=0;i<7&&state->dnsrch[i];++i) {
        int result=res_9_nquerydomain(state,name,state->dnsrch[i],class,type,answer,capacity);
        if(result>=0)return result;
    }
    return res_9_nquery(state,name,class,type,answer,capacity);
}
