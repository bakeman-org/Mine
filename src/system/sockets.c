/* SPDX-License-Identifier: MIT */
#include <netdb.h>
#include <sys/uio.h>
#include <errno.h>
#include <unistd.h>
#include <string.h>
#include <arpa/inet.h>
#include <pthread.h>
extern int mine_host_socket(int family, int type, int proto);
int socket(int family, int type, int proto) {
    return mine_host_socket(family, type, proto);
}
extern int mine_host_bind(int fd, const struct sockaddr *addr, socklen_t size);
int bind(int fd, const struct sockaddr *addr, socklen_t size) {
    return mine_host_bind(fd, addr, size);
}
extern int mine_host_connect(int fd, const struct sockaddr *addr, socklen_t size);
int connect(int fd, const struct sockaddr *addr, socklen_t size) {
    return mine_host_connect(fd, addr, size);
}
extern int mine_host_accept(int fd, struct sockaddr *addr, socklen_t *size);
int accept(int fd, struct sockaddr *addr, socklen_t *size) {
    pthread_testcancel();
    int r = mine_host_accept(fd, addr, size);
    if (r < 0) pthread_testcancel();
    return r;
}
extern int mine_host_listen(int fd, int backlog);
int listen(int fd, int backlog) {
    return mine_host_listen(fd, backlog);
}
extern int mine_host_shutdown(int fd, int how);
int shutdown(int fd, int how) {
    return mine_host_shutdown(fd, how);
}
extern int mine_host_getpeername(int fd, struct sockaddr *addr, socklen_t *size);
int getpeername(int fd, struct sockaddr *addr, socklen_t *size) {
    return mine_host_getpeername(fd, addr, size);
}
extern int mine_host_getsockname(int fd, struct sockaddr *addr, socklen_t *size);
int getsockname(int fd, struct sockaddr *addr, socklen_t *size) {
    return mine_host_getsockname(fd, addr, size);
}
extern ssize_t mine_host_sendto(int fd, const void *buf, size_t size, int flags,
                                const struct sockaddr *addr, socklen_t len);
ssize_t sendto(int fd, const void *buf, size_t size, int flags, const struct sockaddr *addr,
               socklen_t len) {
    pthread_testcancel();
    ssize_t r = mine_host_sendto(fd, buf, size, flags, addr, len);
    if (r < 0) pthread_testcancel();
    return r;
}
extern ssize_t mine_host_recvfrom(int fd, void *buf, size_t size, int flags, struct sockaddr *addr,
                                  socklen_t *len);
ssize_t recvfrom(int fd, void *buf, size_t size, int flags, struct sockaddr *addr, socklen_t *len) {
    pthread_testcancel();
    ssize_t r = mine_host_recvfrom(fd, buf, size, flags, addr, len);
    if (r < 0) pthread_testcancel();
    return r;
}
ssize_t send(int fd, const void *buf, size_t size, int flags) {
    return sendto(fd, buf, size, flags, 0, 0);
}
ssize_t recv(int fd, void *buf, size_t size, int flags) {
    return recvfrom(fd, buf, size, flags, 0, 0);
}
extern int mine_host_setsockopt(int fd, int level, int option, const void *buf, socklen_t size);
int setsockopt(int fd, int level, int option, const void *buf, socklen_t size) {
    return mine_host_setsockopt(fd, level, option, buf, size);
}
extern int mine_host_getaddrinfo(const char *host, const char *port, const struct addrinfo *hints,
                                 struct addrinfo **out);
int getaddrinfo(const char *host, const char *port, const struct addrinfo *hints,
                struct addrinfo **out) {
    return mine_host_getaddrinfo(host, port, hints, out);
}
extern void mine_host_freeaddrinfo(struct addrinfo *);
void freeaddrinfo(struct addrinfo *info) {
    mine_host_freeaddrinfo(info);
}
extern const char *mine_host_gai_strerror(int code);
const char *gai_strerror(int code) {
    return mine_host_gai_strerror(code);
}
extern int mine_host_getnameinfo(const struct sockaddr *addr, socklen_t len, char *host,
                                 socklen_t hostlen, char *port, socklen_t portlen, int flags);
int getnameinfo(const struct sockaddr *addr, socklen_t len, char *host, socklen_t hostlen,
                char *port, socklen_t portlen, int flags) {
    return mine_host_getnameinfo(addr, len, host, hostlen, port, portlen, flags);
}

extern ssize_t mine_host_sendmsg(int, const struct msghdr *, int);
ssize_t sendmsg(int fd, const struct msghdr *message, int flags) {
    pthread_testcancel();
    ssize_t r = mine_host_sendmsg(fd, message, flags);
    if (r < 0) pthread_testcancel();
    return r;
}
extern ssize_t mine_host_recvmsg(int, struct msghdr *, int);
ssize_t recvmsg(int fd, struct msghdr *message, int flags) {
    pthread_testcancel();
    ssize_t r = mine_host_recvmsg(fd, message, flags);
    if (r < 0) pthread_testcancel();
    return r;
}

extern const char *mine_host_inet_ntop(int,const void *,char *,socklen_t);
const char *inet_ntop(int family,const void *address,char *buffer,socklen_t size) {
    return mine_host_inet_ntop(family,address,buffer,size);
}

/* macOS sendfile(fd, socket, offset, &len, hdtr, flags): copies *len file
 * bytes starting at offset to the socket, updating *len with the count sent. */
struct MineSfHdtr { struct iovec *headers; int header_count;
                    struct iovec *trailers; int trailer_count; };
int sendfile(int fd,int s,off_t offset,off_t *len,struct MineSfHdtr *hdtr,int flags) {
    (void)flags;
    if (!len) {errno=EINVAL;return -1;}
    off_t remaining=*len,sent=0;
    char buffer[65536];
    if (hdtr&&hdtr->header_count) {
        ssize_t wrote=writev(s,hdtr->headers,hdtr->header_count);
        if (wrote<0)return -1;
    }
    if (lseek(fd,offset,SEEK_SET)<0)return -1;
    while (remaining>0) {
        ssize_t got=read(fd,buffer,remaining<(off_t)sizeof(buffer)?(size_t)remaining:sizeof(buffer));
        if (got<0){if(sent&&errno==EINTR)break;return -1;}
        if (!got)break;
        ssize_t put=0;
        while (put<got) {
            ssize_t wrote=write(s,buffer+put,(size_t)(got-put));
            if (wrote<0){if(sent&&errno==EINTR)break;return -1;}
            put+=wrote;sent+=wrote;
        }
        if (put<got)break;
        remaining-=got;
    }
    if (hdtr&&hdtr->trailer_count) {
        if (writev(s,hdtr->trailers,hdtr->trailer_count)<0)return -1;
    }
    *len=sent;
    return 0;
}

/* Apple's extended gather socket I/O. The guest sends or receives the
 * messages one at a time through the regular bridge and reports how many
 * completed, matching the count semantics of theDarwin interface. */
struct MineMsghdrX { void *msg_name; socklen_t msg_namelen; struct iovec *msg_iov;
                     int msg_iovlen; void *msg_control; socklen_t msg_controllen; int msg_flags; };
ssize_t sendmsg_x(int s,struct MineMsghdrX *messages,unsigned int count,int flags) {
    ssize_t completed=0;
    for (unsigned int i=0;i<count;i++) {
        struct msghdr message;
        memset(&message,0,sizeof(message));
        message.msg_name=messages[i].msg_name;
        message.msg_namelen=messages[i].msg_namelen;
        message.msg_iov=messages[i].msg_iov;
        message.msg_iovlen=(size_t)messages[i].msg_iovlen;
        message.msg_control=messages[i].msg_control;
        message.msg_controllen=messages[i].msg_controllen;
        message.msg_flags=messages[i].msg_flags;
        pthread_testcancel();
        ssize_t result=mine_host_sendmsg(s,&message,flags);
        if (result<0){if(!completed)return -1;break;}
        pthread_testcancel();
        completed++;
    }
    return completed;
}
ssize_t recvmsg_x(int s,struct MineMsghdrX *messages,unsigned int count,int flags) {
    ssize_t completed=0;
    for (unsigned int i=0;i<count;i++) {
        struct msghdr message;
        memset(&message,0,sizeof(message));
        message.msg_name=messages[i].msg_name;
        message.msg_namelen=messages[i].msg_namelen;
        message.msg_iov=messages[i].msg_iov;
        message.msg_iovlen=(size_t)messages[i].msg_iovlen;
        message.msg_control=messages[i].msg_control;
        message.msg_controllen=messages[i].msg_controllen;
        message.msg_flags=0;
        pthread_testcancel();
        ssize_t result=mine_host_recvmsg(s,&message,flags);
        pthread_testcancel();
        if (result<0){if(!completed)return -1;break;}
        messages[i].msg_flags=message.msg_flags;
        completed++;
    }
    return completed;
}
