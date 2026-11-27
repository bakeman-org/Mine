// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/status_abi.h"
#include <cerrno>
#include "../launcher/exec_signals.hpp"
#include <csignal>
#include <cstring>
#include <filesystem>
#include <fcntl.h>
#include <memory>
#include <spawn.h>
#include <string>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
extern char **environ;
namespace mine {
namespace {
struct Peer {
    pid_t pid=-1;
    int fd=-1;
    ~Peer(){
        // A guest reader may own a duplicate of the same socket. shutdown,
        // unlike close alone, wakes that blocking reader before we reap Qt.
        if(fd>=0) { shutdown(fd,SHUT_RDWR); close(fd); }
        if(pid>0) {
            kill(pid,SIGTERM);
            while(waitpid(pid,nullptr,0)<0 && errno==EINTR) {}
        }
    }
};
Peer *openPeer(){
    std::error_code ec;
    auto exe=std::filesystem::read_symlink("/proc/self/exe",ec);
    if(ec) return nullptr;
    auto path=exe.parent_path()/"mine-status-item";
    auto peer=std::make_unique<Peer>();
    int pair[2];
    if(socketpair(AF_UNIX,SOCK_SEQPACKET|SOCK_CLOEXEC,0,pair)<0) return nullptr;
    peer->fd=pair[0];
    ExecSpawn spawn(3);
    posix_spawn_file_actions_t actions;
    if(posix_spawn_file_actions_init(&actions)){close(pair[1]);return nullptr;}
    int error=posix_spawn_file_actions_adddup2(&actions,pair[1],STDIN_FILENO);
    if(!error) error=spawn.prepare(&actions);
    if(!error) error=posix_spawn_file_actions_addclosefrom_np(&actions,spawn.close_from());
    char *args[]={const_cast<char*>(path.c_str()),nullptr};
    pid_t child=-1;
    if(!error) error=spawn.spawn(&child,path.c_str(),&actions,nullptr,args,environ);
    posix_spawn_file_actions_destroy(&actions); close(pair[1]);
    if(error) return nullptr;
    peer->pid=child;return peer.release();
}
// Passing the snapshot as an fd allows a long playlist submenu to travel as one
// atomic update without blocking the guest UI on the helper's socket buffer.
int update(Peer *peer,const void *data,size_t length) {
    if(!peer || !data || !length) return -1;
    int file=memfd_create("mine-status-item",MFD_CLOEXEC);
    if(file<0) return -1;
    size_t offset=0;
    while(offset<length){
        ssize_t n=write(file,static_cast<const char*>(data)+offset,length-offset);
        if(n<0 && errno==EINTR) continue;
        if(n<=0){close(file);return -1;}
        offset+=static_cast<size_t>(n);
    }
    char tag='S'; iovec buf{&tag,1};
    alignas(cmsghdr) char control[CMSG_SPACE(sizeof(file))]{};
    msghdr msg{};msg.msg_iov=&buf;msg.msg_iovlen=1;msg.msg_control=control;msg.msg_controllen=sizeof(control);
    auto *c=CMSG_FIRSTHDR(&msg);c->cmsg_level=SOL_SOCKET;c->cmsg_type=SCM_RIGHTS;c->cmsg_len=CMSG_LEN(sizeof(file));memcpy(CMSG_DATA(c),&file,sizeof(file));
    ssize_t n;
    do {n=sendmsg(peer->fd,&msg,MSG_NOSIGNAL|MSG_DONTWAIT);} while(n<0 && errno==EINTR);
    int result=n==1 ? 1 : (errno==EAGAIN ? 0 : -1);
    close(file);return result;
}
int event(Peer *peer,int64_t *value){
    ssize_t n;
    do {n=recv(peer->fd,value,sizeof(*value),MSG_DONTWAIT);} while(n<0 && errno==EINTR);
    return n==sizeof(*value) ? 1 : (n<0 && errno==EAGAIN ? 0 : -1);
}
int eventFD(Peer *peer){
    return peer ? fcntl(peer->fd,F_DUPFD_CLOEXEC,3) : -1;
}
void closePeer(Peer *peer){delete peer;}
}
uintptr_t status_symbol(const std::string &s){
    if(s=="_mine_host_status_open")return reinterpret_cast<uintptr_t>(openPeer);
    if(s=="_mine_host_status_update")return reinterpret_cast<uintptr_t>(update);
    if(s=="_mine_host_status_event")return reinterpret_cast<uintptr_t>(event);
    if(s=="_mine_host_status_event_fd")return reinterpret_cast<uintptr_t>(eventFD);
    if(s=="_mine_host_status_close")return reinterpret_cast<uintptr_t>(closePeer);
    return 0;
}
}
