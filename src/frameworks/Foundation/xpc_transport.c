/* SPDX-License-Identifier: MIT -- own Linux-hosted AF_UNIX stream backend through Mine's public socket ABI.
 * Address bytes are opaque endpoint data. Neither task-local Mach ports nor Apple wire are used.
 */
#include <mine/xpc_transport.h>
#include <CommonCrypto/CommonDigest.h>
#include <servers/bootstrap.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
static int address(const struct mine_xpc_endpoint *e,struct sockaddr_un *a){
 if(!e||e->length<2||e->length>sizeof(a->sun_path)||e->address[0]!=0){errno=EINVAL;return-1;}
 memset(a,0,sizeof(*a));a->sun_family=AF_UNIX;a->sun_len=(uint8_t)(2+e->length);memcpy(a->sun_path,e->address,e->length);return 0;
}
int mine_xpc_peer_pid(int fd,int32_t *out){if(!out){errno=EFAULT;return-1;}socklen_t n=sizeof(*out);*out=-1;if(getsockopt(fd,SOL_LOCAL,LOCAL_PEERPID,out,&n)<0)return-1;if(n!=sizeof(*out)||*out<=0){errno=ENOTCONN;return-1;}return 0;}
int mine_xpc_listen_at(const struct mine_xpc_endpoint *e){struct sockaddr_un a;if(address(e,&a))return-1;int fd=socket(AF_UNIX,SOCK_STREAM,0);if(fd<0)return-1;if(bind(fd,(struct sockaddr*)&a,a.sun_len)<0||listen(fd,16)<0){int saved=errno;close(fd);errno=saved;return-1;}return fd;}
int mine_xpc_listen(struct mine_xpc_endpoint *e){if(!e){errno=EFAULT;return-1;}memset(e,0,sizeof(*e));e->length=41;memcpy(e->address+1,"mine-nsxpc-",11);arc4random_buf(e->address+12,29);return mine_xpc_listen_at(e);}
int mine_xpc_connect(const struct mine_xpc_endpoint *e){struct sockaddr_un a;if(address(e,&a))return-1;int fd=socket(AF_UNIX,SOCK_STREAM,0);if(fd<0)return-1;if(connect(fd,(struct sockaddr*)&a,a.sun_len)<0){int saved=errno;close(fd);errno=saved;return-1;}return fd;}
int mine_xpc_accept(int fd,int32_t *pid){int peer;do peer=accept(fd,NULL,NULL);while(peer<0&&errno==EINTR);if(peer<0)return-1;if(mine_xpc_peer_pid(peer,pid)<0){int saved=errno;close(peer);errno=saved;return-1;}return peer;}
static int sendAll(int fd,const unsigned char *data,uint32_t size){while(size){ssize_t n=send(fd,data,size,MSG_NOSIGNAL);if(n<0&&errno==EINTR)continue;if(n<=0){if(!n)errno=EPIPE;return-1;}data+=n;size-=(uint32_t)n;}return 0;}
int mine_xpc_send(int fd,const void *data,uint32_t size){if(size>MINE_XPC_MAX_FRAME||(!data&&size)){errno=size>MINE_XPC_MAX_FRAME?EMSGSIZE:EFAULT;return-1;}unsigned char header[4]={size>>24,size>>16,size>>8,size};return sendAll(fd,header,4)||sendAll(fd,data,size)?-1:0;}
static int readAll(int fd,unsigned char *data,uint32_t size,int header){uint32_t total=0;while(total<size){ssize_t n=recv(fd,data+total,size-total,0);if(n<0&&errno==EINTR)continue;if(n<0)return-1;if(!n){if(!total&&header)return 0;errno=ECONNRESET;return-1;}total+=(uint32_t)n;}return 1;}
int mine_xpc_receive(int fd,void **out,uint32_t *size){if(!out||!size){errno=EFAULT;return-1;}*out=NULL;*size=0;unsigned char header[4];int result=readAll(fd,header,4,1);if(result<=0)return result;uint32_t n=(uint32_t)header[0]<<24|(uint32_t)header[1]<<16|(uint32_t)header[2]<<8|header[3];if(n>MINE_XPC_MAX_FRAME){errno=EMSGSIZE;return-1;}void *data=malloc(n?n:1);if(!data){errno=ENOMEM;return-1;}result=n?readAll(fd,data,n,0):1;if(result<0){free(data);return-1;}*out=data;*size=n;return 1;}

int mine_xpc_peer_identity(int fd,struct mine_xpc_identity *out){if(!out){errno=EFAULT;return-1;}memset(out,0,sizeof(*out));if(mine_xpc_peer_pid(fd,&out->pid))return-1;struct xucred c={0};socklen_t n=sizeof(c);if(getsockopt(fd,SOL_LOCAL,LOCAL_PEERCRED,&c,&n))return-1;if(n!=sizeof(c)||c.cr_version||c.cr_ngroups<1||c.cr_ngroups>16){errno=EINVAL;return-1;}out->uid=c.cr_uid;out->gid=c.cr_groups[0];return 0;}

static int closeWithError(int fd, int error) {
    close(fd);
    errno = error;
    return -1;
}

static int lockRegistry(int fd, int operation) {
    int result;
    do result = flock(fd, operation); while (result < 0 && errno == EINTR);
    return result;
}

static int registryDirectory(int publishing) {
    const char *base = getenv("XDG_RUNTIME_DIR");
    int flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC;
    int root = open(base && base[0] == '/' ? base : "/tmp", flags);
    if (root < 0) return -1;
    char name[32];
    snprintf(name, sizeof(name), "mine-xpc-%u", (unsigned)geteuid());
    if (publishing && mkdirat(root, name, 0700) < 0 && errno != EEXIST)
        return closeWithError(root, errno);
    int directory = openat(root, name, flags);
    if (directory < 0) return closeWithError(root, errno);
    close(root);

    struct stat info;
    if (fstat(directory, &info) < 0) return closeWithError(directory, errno);
    if (info.st_uid != geteuid() || (info.st_mode & 077))
        return closeWithError(directory, EACCES);
    if (lockRegistry(directory, publishing ? LOCK_EX : LOCK_SH) < 0)
        return closeWithError(directory, errno);
    return directory;
}

static int registryRecord(int directory, const char *service, int publishing) {
    size_t length = service ? strlen(service) : 0;
    if (!length || length >= BOOTSTRAP_MAX_NAME_LEN) {
        errno = EINVAL;
        return -1;
    }

    // Service names are byte strings. Hashing keeps them within filename limits.
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(service, (CC_LONG)length, digest);
    char path[sizeof(digest) * 2 + 1];
    const char hex[] = "0123456789abcdef";
    for (size_t i = 0; i < sizeof(digest); i++) {
        path[2 * i] = hex[digest[i] >> 4];
        path[2 * i + 1] = hex[digest[i] & 15];
    }
    path[sizeof(path) - 1] = 0;

    int flags = O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK;
    int record = openat(directory, path, flags | (publishing ? O_CREAT : 0), 0600);
    if (record < 0) return -1;
    struct stat info;
    if (fstat(record, &info) < 0) return closeWithError(record, errno);
    if (!S_ISREG(info.st_mode) || info.st_uid != geteuid() || info.st_nlink != 1 ||
        (info.st_mode & 077))
        return closeWithError(record, EACCES);
    return record;
}

int mine_xpc_publish(const char *service, const struct mine_xpc_endpoint *endpoint) {
    struct sockaddr_un socketAddress;
    if (address(endpoint, &socketAddress) < 0) return -1;
    int directory = registryDirectory(1);
    if (directory < 0) return -1;
    int record = registryRecord(directory, service, 1);
    if (record < 0) return closeWithError(directory, errno);
    if (lockRegistry(record, LOCK_EX | LOCK_NB) < 0) {
        int error = errno == EWOULDBLOCK ? EADDRINUSE : errno;
        close(directory);
        return closeWithError(record, error);
    }

    // Readers hold a shared directory lock and only use records with a live
    // owner. Keep the record lock for the entire lifetime of this listener.
    ssize_t written;
    do written = write(record, endpoint, sizeof(*endpoint)); while (written < 0 && errno == EINTR);
    if (written != sizeof(*endpoint) || ftruncate(record, sizeof(*endpoint)) < 0) {
        int error = written >= 0 && written != sizeof(*endpoint) ? EIO : errno;
        close(record);
        return closeWithError(directory, error);
    }
    close(directory);
    return record;
}

int mine_xpc_resolve(const char *service, struct mine_xpc_endpoint *endpoint) {
    int directory = registryDirectory(0);
    if (directory < 0) return -1;
    int record = registryRecord(directory, service, 0);
    if (record < 0) return closeWithError(directory, errno);

    int error = 0;
    if (lockRegistry(record, LOCK_SH | LOCK_NB) == 0) {
        error = ENOENT;
    } else if (errno != EWOULDBLOCK) {
        error = errno;
    } else {
        ssize_t count;
        do count = read(record, endpoint, sizeof(*endpoint)); while (count < 0 && errno == EINTR);
        if (count != sizeof(*endpoint)) error = count < 0 ? errno : EIO;
    }
    close(record);
    close(directory);
    if (error) {
        errno = error;
        return -1;
    }
    struct sockaddr_un socketAddress;
    return address(endpoint, &socketAddress);
}
