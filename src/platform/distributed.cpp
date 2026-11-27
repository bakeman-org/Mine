// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/distributed_abi.h"
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <memory>
#include <new>
#include <string>
#include <sys/random.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

namespace mine {
namespace {
struct Endpoint {
    int directory = -1, fd = -1;
    char name[48]{};
    ~Endpoint() {
        if (fd >= 0)
            ::close(fd);
        if (directory >= 0) {
            if (*name)
                unlinkat(directory, name, 0);
            ::close(directory);
        }
    }
};
bool addressFor(int directory, const char *name, sockaddr_un &address, socklen_t &length) {
    address = {};
    address.sun_family = AF_UNIX;
    int n = snprintf(address.sun_path, sizeof(address.sun_path), "/proc/self/fd/%d/%s", directory,
                     name);
    if (n < 0 || static_cast<size_t>(n) >= sizeof(address.sun_path))
        return false;
    length = static_cast<socklen_t>(offsetof(sockaddr_un, sun_path) + n + 1);
    return true;
}
int receiverDirectory() {
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    bool scoped = runtime && runtime[0] == '/';
    int root = open(scoped ? runtime : "/tmp", O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (root < 0)
        return -1;
    char subdir[64];
    snprintf(subdir, sizeof(subdir), "mine-notifications-%u", static_cast<unsigned>(geteuid()));
    if (mkdirat(root, subdir, 0700) < 0 && errno != EEXIST) {
        close(root);
        return -1;
    }
    int directory = openat(root, subdir, O_DIRECTORY | O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    close(root);
    if (directory < 0)
        return -1;
    struct stat status{};
    if (fstat(directory, &status) < 0 || status.st_uid != geteuid() ||
        (status.st_mode & 077) != 0) {
        close(directory);
        return -1;
    }
    return directory;
}
uintptr_t openEndpoint() {
    std::unique_ptr<Endpoint> e(new (std::nothrow) Endpoint);
    if (!e)
        return 0;
    e->directory = receiverDirectory();
    if (e->directory < 0)
        return 0;
    e->fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    if (e->fd < 0)
        return 0;
    int on = 1;
    if (setsockopt(e->fd, SOL_SOCKET, SO_PASSCRED, &on, sizeof(on)) < 0)
        return 0;
    for (unsigned attempt = 0; attempt < 4; attempt++) {
        uint64_t salt;
        ssize_t got;
        do {
            got = getrandom(&salt, sizeof(salt), 0);
        } while (got < 0 && errno == EINTR);
        if (got != sizeof(salt))
            return 0;
        char name[sizeof(e->name)];
        snprintf(name, sizeof(name), "recv-%d-%016llx", getpid(),
                 static_cast<unsigned long long>(salt));
        sockaddr_un address;
        socklen_t length;
        if (!addressFor(e->directory, name, address, length))
            return 0;
        if (bind(e->fd, reinterpret_cast<sockaddr *>(&address), length) == 0) {
            strcpy(e->name, name);
            return reinterpret_cast<uintptr_t>(e.release());
        }
        if (errno != EADDRINUSE)
            return 0;
    }
    return 0;
}
int endpointFD(Endpoint *e) {
    return e ? e->fd : -1;
}
void closeEndpoint(Endpoint *e) {
    delete e;
}
int broadcast(Endpoint *e, const void *data, size_t size) {
    if (!e || !size || !data || size > MINE_DISTRIBUTED_PACKET_MAX)
        return -1;
    // Each concurrent traversal needs an independent directory offset.
    int fd = openat(e->directory, ".", O_RDONLY | O_CLOEXEC | O_DIRECTORY);
    if (fd < 0)
        return -1;
    DIR *peers = fdopendir(fd);
    if (!peers) {
        close(fd);
        return -1;
    }
    int sent = 0;
    while (auto *item = readdir(peers)) {
        if (strncmp(item->d_name, "recv-", 5) != 0)
            continue;
        sockaddr_un address;
        socklen_t length;
        if (!addressFor(e->directory, item->d_name, address, length))
            continue;
        ssize_t result;
        do {
            result = sendto(e->fd, data, size, MSG_DONTWAIT | MSG_NOSIGNAL,
                            reinterpret_cast<sockaddr *>(&address), length);
        } while (result < 0 && errno == EINTR);
        if (result == static_cast<ssize_t>(size))
            ++sent;
        else if (result < 0 && errno == ECONNREFUSED)
            unlinkat(e->directory, item->d_name, 0);
    }
    closedir(peers);
    return sent;
}
int receive(Endpoint *e, void *data, size_t capacity) {
    if (!e || !data || !capacity)
        return -1;
    alignas(cmsghdr) char ancillary[CMSG_SPACE(sizeof(ucred))]{};
    iovec buffer{data, capacity};
    msghdr msg{};
    msg.msg_iov = &buffer;
    msg.msg_iovlen = 1;
    msg.msg_control = ancillary;
    msg.msg_controllen = sizeof(ancillary);
    ssize_t count;
    do {
        count = recvmsg(e->fd, &msg, MSG_DONTWAIT);
    } while (count < 0 && errno == EINTR);
    if (count < 0)
        return -1;
    if (msg.msg_flags & (MSG_TRUNC | MSG_CTRUNC))
        return 0;
    for (cmsghdr *h = CMSG_FIRSTHDR(&msg); h; h = CMSG_NXTHDR(&msg, h)) {
        if (h->cmsg_level == SOL_SOCKET && h->cmsg_type == SCM_CREDENTIALS &&
            h->cmsg_len >= CMSG_LEN(sizeof(ucred))) {
            ucred who{};
            memcpy(&who, CMSG_DATA(h), sizeof(who));
            if (who.uid == geteuid())
                return static_cast<int>(count);
        }
    }
    return 0;
}
} // namespace
uintptr_t distributed_symbol(const std::string &s) {
    if (s == "_mine_host_distributed_open")
        return reinterpret_cast<uintptr_t>(openEndpoint);
    if (s == "_mine_host_distributed_fd")
        return reinterpret_cast<uintptr_t>(endpointFD);
    if (s == "_mine_host_distributed_send")
        return reinterpret_cast<uintptr_t>(broadcast);
    if (s == "_mine_host_distributed_receive")
        return reinterpret_cast<uintptr_t>(receive);
    if (s == "_mine_host_distributed_close")
        return reinterpret_cast<uintptr_t>(closeEndpoint);
    return 0;
}
} // namespace mine
