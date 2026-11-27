// SPDX-License-Identifier: MIT -- pinned process observation, never signal or wait/reap.
#include "dispatch_proc.hpp"
#include "../launcher/native_arena.h"
#include <cerrno>
#include <climits>
#include <mutex>
#include <new>
#include <sys/syscall.h>
#include <unistd.h>
#include <unordered_set>
#ifndef SYS_pidfd_open
#define SYS_pidfd_open 434
#endif
namespace mine {
extern thread_local int guest_errno;
int darwin_errno(int);
namespace {
std::mutex mutex;
std::unordered_set<int> owned;
uint64_t opens=0,closes=0;
int openProc(uintptr_t pid,uint64_t mask) {
    if(mask!=UINT64_C(0x80000000)) {guest_errno=45;return -1;}
    if(!pid || pid>INT_MAX) {guest_errno=22;return -1;}
    int descriptor=int(mine_native_bridge_syscall(SYS_pidfd_open,int(pid),0,0,0,0,0));
    if(descriptor<0) {guest_errno=darwin_errno(errno);return -1;}
    try {std::lock_guard lock(mutex);owned.insert(descriptor);++opens;}
    catch(const std::bad_alloc &) {::close(descriptor);guest_errno=12;return -1;}
    return descriptor;
}
int closeProc(int descriptor) {
    std::lock_guard lock(mutex);
    if(!owned.erase(descriptor)) {guest_errno=9;return -1;}
    int result=int(mine_native_bridge_syscall(SYS_close,descriptor,0,0,0,0,0));++closes;
    if(result<0) {guest_errno=darwin_errno(errno);return -1;}
    return 0;
}
int statsProc(uint64_t *out) {
    if(!out) {guest_errno=14;return -1;}
    std::lock_guard lock(mutex);out[0]=owned.size();out[1]=opens;out[2]=closes;return 0;
}
}
int dispatch_proc_open(uintptr_t pid, uint64_t mask) { return openProc(pid, mask); }
int dispatch_proc_close(int fd) { return closeProc(fd); }
uintptr_t dispatch_proc_symbol(const std::string &name) {
    if(name=="_mine_host_dispatch_proc_open")return reinterpret_cast<uintptr_t>(&openProc);
    if(name=="_mine_host_dispatch_proc_close")return reinterpret_cast<uintptr_t>(&closeProc);
    if(name=="_mine_host_dispatch_proc_stats")return reinterpret_cast<uintptr_t>(&statsProc);
    return 0;
}
}
