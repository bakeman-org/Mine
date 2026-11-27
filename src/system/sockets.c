/* SPDX-License-Identifier: MIT */
#include <netdb.h>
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
