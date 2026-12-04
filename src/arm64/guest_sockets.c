/* SPDX-License-Identifier: MIT -- typed ARM64 socket bridge; guest-owned lists. */
#include <arpa/inet.h>
#include <errno.h>
#include <netdb.h>
#include <net/if.h>
#include <poll.h>
#include <pthread.h>
#include <stddef.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <unistd.h>
#include <fcntl.h>
_Static_assert(sizeof(struct addrinfo)==48&&offsetof(struct addrinfo,ai_addr)==32,"Darwin addrinfo pointers");
_Static_assert(sizeof(struct sockaddr_storage)==128&&sizeof(socklen_t)==4,"Darwin socket address ABI");
_Static_assert(sizeof(struct iovec)==16 && offsetof(struct iovec,iov_len)==8, "Darwin LP64 iovec");
_Static_assert(sizeof(struct msghdr)==48 && offsetof(struct msghdr,msg_namelen)==8 &&
               offsetof(struct msghdr,msg_iov)==16 && offsetof(struct msghdr,msg_iovlen)==24 &&
               offsetof(struct msghdr,msg_control)==32 && offsetof(struct msghdr,msg_controllen)==40 &&
               offsetof(struct msghdr,msg_flags)==44, "Darwin LP64 msghdr");
_Static_assert(sizeof(nfds_t)==4 && sizeof(struct pollfd)==8 &&
               offsetof(struct pollfd,events)==4 && offsetof(struct pollfd,revents)==6, "Darwin pollfd");

extern int mine_host_arm64_socket(int,int,int);
extern int mine_host_arm64_poll(struct pollfd *,nfds_t,int);
extern ssize_t mine_host_arm64_readv(int,const struct iovec *,int);
extern ssize_t mine_host_arm64_writev(int,const struct iovec *,int);
extern unsigned int mine_host_arm64_if_nametoindex(const char *);
extern int mine_host_arm64_socketpair(int,int,int,int[2]);
extern int mine_host_arm64_bind(int,const struct sockaddr *,socklen_t);
extern int mine_host_arm64_connect(int,const struct sockaddr *,socklen_t);
extern int mine_host_arm64_accept(int,struct sockaddr *,socklen_t *);
extern int mine_host_arm64_listen(int,int);
extern int mine_host_arm64_shutdown(int,int);
extern int mine_host_arm64_getsockname(int,struct sockaddr *,socklen_t *);
extern int mine_host_arm64_getpeername(int,struct sockaddr *,socklen_t *);
extern ssize_t mine_host_arm64_sendmsg(int,const struct msghdr *,int);
extern ssize_t mine_host_arm64_recvmsg(int,struct msghdr *,int);
extern ssize_t mine_host_arm64_sendto(int,const void *,size_t,int,const struct sockaddr *,socklen_t);
extern ssize_t mine_host_arm64_recvfrom(int,void *,size_t,int,struct sockaddr *,socklen_t *);
extern int mine_host_arm64_setsockopt(int,int,int,const void *,socklen_t);
extern int mine_host_arm64_getaddrinfo(const char *,const char *,const struct addrinfo *,struct addrinfo **);
extern const char *mine_host_arm64_gai_strerror(int);
extern int mine_host_arm64_getnameinfo(const struct sockaddr *,socklen_t,char *,socklen_t,char *,socklen_t,int);
extern int mine_host_arm64_inet_pton(int,const char *,void *);
extern const char *mine_host_arm64_inet_ntop(int,const void *,char *,socklen_t);

int socket(int f,int t,int p){return mine_host_arm64_socket(f,t,p);}

/* macOS sendfile(fd, socket, offset, &len, hdtr, flags): copies *len file
 * bytes starting at offset to the socket, updating *len with the count sent.
 * The header/trailer iovec layout matches the x86_64 bridge. */
struct MineSfHdtr { struct iovec *headers; int header_count;
                    struct iovec *trailers; int trailer_count; };
int sendfile(int fd,int s,off_t offset,off_t *len,struct MineSfHdtr *hdtr,int flags) {
    (void)flags;
    if (!len) { errno=EINVAL; return -1; }
    off_t remaining=*len,sent=0;
    char buffer[65536];
    if (hdtr && hdtr->header_count) {
        ssize_t wrote=writev(s,hdtr->headers,hdtr->header_count);
        if (wrote<0) return -1;
    }
    if (lseek(fd,offset,SEEK_SET)<0) return -1;
    while (remaining>0) {
        size_t chunk=remaining<(off_t)sizeof(buffer)?(size_t)remaining:sizeof(buffer);
        ssize_t got=read(fd,buffer,chunk);
        if (got<0) { if (sent && errno==EINTR) break; return -1; }
        if (!got) break;
        ssize_t put=0;
        while (put<got) {
            ssize_t wrote=write(s,buffer+put,(size_t)(got-put));
            if (wrote<0) { if (sent && errno==EINTR) break; return -1; }
            put+=wrote; sent+=wrote;
        }
        if (put<got) break;
        remaining-=got;
    }
    if (hdtr && hdtr->trailer_count) {
        if (writev(s,hdtr->trailers,hdtr->trailer_count)<0) return -1;
    }
    *len=sent;
    return 0;
}
int poll(struct pollfd *fds,nfds_t count,int timeout) {
    pthread_testcancel();
    int result=mine_host_arm64_poll(fds,count,timeout);
    pthread_testcancel();
    return result;
}
ssize_t readv(int fd,const struct iovec *vectors,int count){return mine_host_arm64_readv(fd,vectors,count);}
ssize_t writev(int fd,const struct iovec *vectors,int count){return mine_host_arm64_writev(fd,vectors,count);}
unsigned int if_nametoindex(const char *name){return mine_host_arm64_if_nametoindex(name);}
int socketpair(int f,int t,int p,int out[2]){return mine_host_arm64_socketpair(f,t,p,out);}
int bind(int fd,const struct sockaddr *p,socklen_t n){return mine_host_arm64_bind(fd,p,n);}
int connect(int fd,const struct sockaddr *p,socklen_t n){return mine_host_arm64_connect(fd,p,n);}
int accept(int fd,struct sockaddr *p,socklen_t *n){return mine_host_arm64_accept(fd,p,n);}
int listen(int fd,int n){return mine_host_arm64_listen(fd,n);}
int shutdown(int fd,int how){return mine_host_arm64_shutdown(fd,how);}
int getsockname(int fd,struct sockaddr *p,socklen_t *n){return mine_host_arm64_getsockname(fd,p,n);}
int getpeername(int fd,struct sockaddr *p,socklen_t *n){return mine_host_arm64_getpeername(fd,p,n);}
ssize_t sendmsg(int fd,const struct msghdr *message,int flags){return mine_host_arm64_sendmsg(fd,message,flags);}
ssize_t recvmsg(int fd,struct msghdr *message,int flags){return mine_host_arm64_recvmsg(fd,message,flags);}
ssize_t sendto(int fd,const void *p,size_t n,int f,const struct sockaddr *a,socklen_t z){return mine_host_arm64_sendto(fd,p,n,f,a,z);}
ssize_t recvfrom(int fd,void *p,size_t n,int f,struct sockaddr *a,socklen_t *z){return mine_host_arm64_recvfrom(fd,p,n,f,a,z);}
ssize_t send(int fd,const void *p,size_t n,int f){return sendto(fd,p,n,f,NULL,0);}
ssize_t recv(int fd,void *p,size_t n,int f){return recvfrom(fd,p,n,f,NULL,NULL);}
int setsockopt(int fd,int l,int o,const void *p,socklen_t n){return mine_host_arm64_setsockopt(fd,l,o,p,n);}
int getaddrinfo(const char *h,const char *s,const struct addrinfo *p,struct addrinfo **out){return mine_host_arm64_getaddrinfo(h,s,p,out);}
void freeaddrinfo(struct addrinfo *p){
    while(p){struct addrinfo *next=p->ai_next;free(p->ai_canonname);free(p->ai_addr);free(p);p=next;}
}
const char *gai_strerror(int e){return mine_host_arm64_gai_strerror(e);}
int getnameinfo(const struct sockaddr *a,socklen_t n,char *h,socklen_t z,char *s,socklen_t w,int f){return mine_host_arm64_getnameinfo(a,n,h,z,s,w,f);}
int inet_pton(int f,const char *s,void *p){return mine_host_arm64_inet_pton(f,s,p);}
const char *inet_ntop(int f,const void *p,char *s,socklen_t n){return mine_host_arm64_inet_ntop(f,p,s,n);}
const struct in6_addr in6addr_any=IN6ADDR_ANY_INIT;
const struct in6_addr in6addr_loopback=IN6ADDR_LOOPBACK_INIT;

// Reuse the existing normalized snapshots and guest-allocation list builder.
// Host handles are never exposed as ifaddrs pointers, and no host node/string
// address is returned to the translated guest.
#define mine_host_ifaddrs_create mine_host_arm64_ifaddrs_create
#define mine_host_ifaddrs_copy mine_host_arm64_ifaddrs_copy
#define mine_host_ifaddrs_release mine_host_arm64_ifaddrs_release
#define mine_host_ifaddrs_live_snapshots mine_host_arm64_ifaddrs_live_snapshots
#include "../system/ifaddrs.c"

#include <stdlib.h>
#include <string.h>
int h_errno;
static __thread struct hostent hostRecord;
static __thread char *hostCanonical,**hostAddresses;
static __thread char *hostAliases[1];
static void clearHost(void) {
    if(hostAddresses){for(char **ip=hostAddresses;*ip;ip++)free(*ip);free(hostAddresses);hostAddresses=NULL;}
    free(hostCanonical);hostCanonical=NULL;
}
struct hostent *gethostbyname2(const char *name,int family){
    if(!name || (family!=AF_INET && family!=AF_INET6)){h_errno=NO_RECOVERY;return NULL;}
    struct addrinfo hints={.ai_flags=AI_CANONNAME,.ai_family=family,.ai_socktype=SOCK_STREAM},*entries=NULL;
    int error=getaddrinfo(name,NULL,&hints,&entries);
    if(error){h_errno=error==EAI_AGAIN?TRY_AGAIN:error==EAI_NONAME?HOST_NOT_FOUND:NO_RECOVERY;return NULL;}
    size_t count=0,used=0,bytes=family==AF_INET?4u:16u;
    for(struct addrinfo *it=entries;it;it=it->ai_next)if(it->ai_family==family)count++;
    clearHost();hostAddresses=calloc(count+1,sizeof(char *));
    hostCanonical=strdup(entries && entries->ai_canonname?entries->ai_canonname:name);
    if(hostAddresses && hostCanonical)for(struct addrinfo *it=entries;it;it=it->ai_next){
        if(it->ai_family!=family||!it->ai_addr)continue;
        const void *ip=family==AF_INET?(const void *)&((struct sockaddr_in *)it->ai_addr)->sin_addr:
                                      (const void *)&((struct sockaddr_in6 *)it->ai_addr)->sin6_addr;
        size_t i=0;while(i<used&&memcmp(hostAddresses[i],ip,bytes))i++;
        if(i!=used)continue;
        char *copy=malloc(bytes);if(!copy){clearHost();break;}
        memcpy(copy,ip,bytes);hostAddresses[used++]=copy;
    }
    freeaddrinfo(entries);
    if(!used||!hostCanonical||!hostAddresses){clearHost();h_errno=NO_DATA;return NULL;}
    hostRecord=(struct hostent){hostCanonical,hostAliases,family,(int)bytes,hostAddresses};h_errno=0;return &hostRecord;
}
struct hostent *gethostbyname(const char *name){return gethostbyname2(name,AF_INET);}
