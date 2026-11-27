// SPDX-License-Identifier: MIT -- host kernel facts in the Darwin utsname ABI.
#include "process.hpp"
#include <cerrno>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <string>
#include <sys/utsname.h>
namespace mine {
extern thread_local int guest_errno;
int darwin_errno(int);
namespace {
static_assert(sizeof(DarwinUname)==1280 && offsetof(DarwinUname,fields)==0);
int identity(DarwinUname *out) {
    if(!out){guest_errno=14;return -1;}
    struct utsname native;
    if(::uname(&native)){guest_errno=darwin_errno(errno);return -1;}
    DarwinUname result{};
    const char *values[]={native.sysname,native.nodename,native.release,native.version,native.machine};
    for(unsigned i=0;i<5;i++)std::snprintf(result.fields[i],sizeof(result.fields[i]),"%s",values[i]);
    *out=result;return 0;
}
}
uintptr_t kernel_identity_symbol(const std::string &name) {
    return name=="_mine_host_kernel_uname"?reinterpret_cast<uintptr_t>(&identity):0;
}
}
