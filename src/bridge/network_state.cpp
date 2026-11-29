// SPDX-License-Identifier: MIT -- authored Linux snapshot/Darwin ABI bridge.
#include "../../sdk/include/mine/network_state_abi.h"
#include "../../sdk/include/mine/wifi_abi.h"
#include "../launcher/supervisor.hpp"
#include "../system/threads.hpp"
#include <cerrno>
#include <algorithm>
#include <array>
#include <map>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <net/route.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <cstddef>
#include <cstdio>
#include <new>
#include <poll.h>
#include <sys/resource.h>
#include <vector>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <limits>
#include <sstream>
#include <string>
namespace mine {
extern thread_local int guest_errno;
namespace {
static_assert(sizeof(mine_primary_ipv4)==24 && offsetof(mine_primary_ipv4,interface_name)==8);
int primaryIPv4(mine_primary_ipv4 *out) {
    if(!out){guest_errno=14;return -1;}
    errno=0;std::ifstream routes("/proc/net/route");
    if(!routes){guest_errno=darwin_errno(errno?errno:ENOENT);return -1;}
    std::string line;std::getline(routes,line);
    mine_primary_ipv4 result{};unsigned best=std::numeric_limits<unsigned>::max();bool found=false;
    while(std::getline(routes,line)) {
        std::istringstream fields(line);std::string name;unsigned destination,gateway,flags,refs,use,metric,mask;
        if(!(fields>>name>>std::hex>>destination>>gateway>>flags>>std::dec>>refs>>use>>metric>>std::hex>>mask))continue;
        if(destination || mask || !(flags&1) || (found && metric>=best))continue;
        if(name.empty() || name.size()>=sizeof(result.interface_name)){guest_errno=84;return -1;}
        result={};std::memcpy(result.interface_name,name.c_str(),name.size()+1);
        // Linux /proc route words are host-endian IPv4 values on this x86_64 backend.
        result.gateway_network_order=gateway;
        if((flags&2) && gateway)result.flags=MINE_PRIMARY_HAS_GATEWAY;
        best=metric;found=true;
    }
    if(!found){guest_errno=2;return -1;}
    *out=result;return 0;
}

static_assert(sizeof(mine_network_path)==24 && sizeof(mine_network_interface)==24);
struct PathInterface {mine_network_interface value{};unsigned flags=0;bool ipv4=false,ipv6=false;};
uint32_t interfaceType(const std::string& name,unsigned flags) {
    if(flags&IFF_LOOPBACK)return MINE_NETWORK_TYPE_LOOPBACK;
    struct stat st{};
    if(!::stat(("/sys/class/net/"+name+"/wireless").c_str(),&st))return MINE_NETWORK_TYPE_WIFI;
    std::ifstream event("/sys/class/net/"+name+"/uevent");std::string property;
    while(std::getline(event,property))if(property=="DEVTYPE=wwan")return MINE_NETWORK_TYPE_CELLULAR;
    // The sysfs hardware type is kernel metadata, not an interface-name guess.
    std::ifstream type("/sys/class/net/"+name+"/type");unsigned hardware=0;type>>hardware;
    if(hardware==1)return MINE_NETWORK_TYPE_WIRED; // ARPHRD_ETHER, includes virtual Ethernet.
    return MINE_NETWORK_TYPE_OTHER; // No invented cellular classification.
}
int pathSnapshot(mine_network_path *out,mine_network_interface *interfaces,uint32_t capacity) {
    if(!out || (capacity && !interfaces)){guest_errno=14;return -1;}
    ifaddrs *list=nullptr;if(::getifaddrs(&list)){guest_errno=darwin_errno(errno);return -1;}
    struct Scope{ifaddrs*p;~Scope(){::freeifaddrs(p);}} scope{list};
    try {
        std::map<std::string,PathInterface> available;
        for(auto a=list;a;a=a->ifa_next) {
            if(!a->ifa_name || !(a->ifa_flags&IFF_UP))continue;
            std::string name=a->ifa_name;if(name.size()>=16){guest_errno=84;return -1;}
            auto [item,inserted]=available.try_emplace(name);auto& i=item->second;
            i.flags=a->ifa_flags;
            if(inserted) {
                i.value.index=::if_nametoindex(name.c_str());
                if(i.value.index) {
                    i.value.type=interfaceType(name,a->ifa_flags);
                    std::memcpy(i.value.name,name.c_str(),name.size()+1);
                }
            }
            if(!i.value.index)continue;
            if(!a->ifa_addr)continue;
            if(a->ifa_addr->sa_family==AF_INET) {
                auto addr=reinterpret_cast<sockaddr_in*>(a->ifa_addr)->sin_addr.s_addr;
                if(addr!=INADDR_ANY)i.ipv4=true;
            }else if(a->ifa_addr->sa_family==AF_INET6) {
                auto addr=reinterpret_cast<sockaddr_in6*>(a->ifa_addr)->sin6_addr;
                if(!IN6_IS_ADDR_UNSPECIFIED(&addr))i.ipv6=true;
            }
        }
        mine_network_path result{MINE_NETWORK_PATH_VERSION,0,0,0,0,0};
        std::vector<mine_network_interface> values;
        for(const auto&[name,i]:available)if(i.value.index)values.push_back(i.value);
        std::sort(values.begin(),values.end(),[](const auto&a,const auto&b){return a.index<b.index;});
        if(values.size()>MINE_NETWORK_INTERFACE_LIMIT){guest_errno=34;return -1;}
        result.count=uint32_t(values.size());
        unsigned best4=std::numeric_limits<unsigned>::max(),best6=best4;
        uint32_t types4=0,types6=0;
        auto route=[&](const std::string& name,bool ipv6,unsigned metric){
            auto i=available.find(name);
            if(i==available.end() || !i->second.value.index || !(i->second.flags&IFF_RUNNING) || (i->second.flags&IFF_LOOPBACK))return;
            if(ipv6?!i->second.ipv6:!i->second.ipv4)return;
            auto& best=ipv6?best6:best4;auto& types=ipv6?types6:types4;
            if(metric>best)return;
            if(metric<best){best=metric;types=0;}
            types|=1u<<i->second.value.type;
        };
        std::ifstream routes("/proc/net/route");
        if(!routes){guest_errno=darwin_errno(errno?errno:EIO);return -1;}
        std::string line;std::getline(routes,line);
        while(std::getline(routes,line)) {
            std::istringstream fields(line);std::string name;unsigned dst,gw,flags,refs,use,metric,mask;
            if(fields>>name>>std::hex>>dst>>gw>>flags>>std::dec>>refs>>use>>metric>>std::hex>>mask)
                if(!dst && !mask && (flags&RTF_UP) && !(flags&RTF_REJECT))route(name,false,metric);
        }
        std::ifstream v6("/proc/net/ipv6_route");
        while(std::getline(v6,line)) {
            std::istringstream fields(line);std::string dst,src,gw,name;unsigned plen,slen,metric,refs,use,flags;
            if(fields>>dst>>std::hex>>plen>>src>>slen>>gw>>metric>>refs>>use>>flags>>name)
                if(dst==std::string(32,'0') && !plen && (flags&RTF_UP) && !(flags&RTF_REJECT))route(name,true,metric);
        }
        result.used_types=types4|types6;result.satisfied=result.used_types!=0;
        if(types4)result.capabilities|=MINE_NETWORK_IPV4;
        if(types6)result.capabilities|=MINE_NETWORK_IPV6;
        if(result.satisfied) {
            std::ifstream config("/etc/resolv.conf");
            while(std::getline(config,line)) {
                std::istringstream fields(line);std::string key,address;if(!(fields>>key>>address) || key!="nameserver")continue;
                in_addr a4{};in6_addr a6{};
                if(::inet_pton(AF_INET,address.c_str(),&a4)==1 || ::inet_pton(AF_INET6,address.c_str(),&a6)==1){result.capabilities|=MINE_NETWORK_DNS;break;}
            }
        }
        *out=result;
        if(capacity<values.size()){guest_errno=34;return -1;}
        if(!values.empty())std::memcpy(interfaces,values.data(),values.size()*sizeof(*interfaces));
        return 0;
    }catch(const std::bad_alloc&){guest_errno=12;return -1;}
}
int eventsOpen() {
    int fd=::socket(AF_NETLINK,SOCK_RAW|SOCK_NONBLOCK|SOCK_CLOEXEC,NETLINK_ROUTE);
    if(fd<0){guest_errno=darwin_errno(errno);return -1;}
    sockaddr_nl address{};address.nl_family=AF_NETLINK;
    address.nl_groups=RTMGRP_LINK|RTMGRP_IPV4_IFADDR|RTMGRP_IPV6_IFADDR|RTMGRP_IPV4_ROUTE|RTMGRP_IPV6_ROUTE;
    if(::bind(fd,reinterpret_cast<sockaddr*>(&address),sizeof(address))) {
        int error=errno;::close(fd);guest_errno=darwin_errno(error);return -1;
    }
    return fd;
}
int eventsDrain(int fd) {
    std::array<char,65536> bytes{};int changed=0;
    while(changed<32) {
        auto n=::recv(fd,bytes.data(),bytes.size(),MSG_DONTWAIT);
        if(n<0){if(errno==EINTR)continue;if(errno==EAGAIN || errno==EWOULDBLOCK)return changed;guest_errno=darwin_errno(errno);return -1;}
        if(!n){guest_errno=5;return -1;}
        // The socket is bound only to relevant kernel groups. ENOBUFS above is
        // surfaced as an error, and caller still refreshes the full snapshot.
        ++changed;
    }
    return changed;
}
struct GuestTimeval {int64_t seconds;int32_t micros;int32_t pad;};
static_assert(sizeof(GuestTimeval)==16);
int fail(int error){guest_errno=darwin_errno(error);return -1;}
bool setbit(const uint32_t *set,int fd){return set && (set[unsigned(fd)/32]&(1u<<(unsigned(fd)%32)));}
int selectDescriptors(int count,uint32_t *readers,uint32_t *writers,uint32_t *exceptions,const GuestTimeval *time) {
    if(count<0 || (time && (time->seconds<0 || time->micros<0 || time->micros>=1000000)))return fail(EINVAL);
    rlimit limit;if(!getrlimit(RLIMIT_NOFILE,&limit) && uint64_t(count)>limit.rlim_cur)return fail(EINVAL);
    try {
        std::vector<pollfd> native;std::vector<uint8_t> requests;
        for(int fd=0;fd<count;fd++) {
            uint8_t wanted=(setbit(readers,fd)?1:0)|(setbit(writers,fd)?2:0)|(setbit(exceptions,fd)?4:0);
            if(!wanted)continue;
            short events=(wanted&1?POLLIN:0)|(wanted&2?POLLOUT:0)|(wanted&4?POLLPRI:0);
            native.push_back({fd,events,0});requests.push_back(wanted);
        }
        sigset_t saved{},wait{};bool immediate=time && !time->seconds && !time->micros;
        int guarded=immediate?0:thread_poll_wait_begin(&saved,&wait);if(guarded<0)return fail(-guarded);
        struct Scope {int active;const sigset_t*saved;~Scope(){if(active)thread_poll_wait_end(saved);}} scope{guarded,&saved};
        if(thread_cancel_pending())return fail(EINTR);
        timespec duration{time?time->seconds:0,time?time->micros*1000L:0};
        int ready=::ppoll(native.data(),native.size(),time?&duration:nullptr,guarded?&wait:nullptr);
        if(thread_cancel_pending())return fail(EINTR);
        if(ready<0)return fail(errno);
        for(const auto &fd:native)if(fd.revents&POLLNVAL)return fail(EBADF);
        size_t bytes=(size_t(count)+31)/32*4;
        if(readers)std::memset(readers,0,bytes);if(writers)std::memset(writers,0,bytes);if(exceptions)std::memset(exceptions,0,bytes);
        int bits=0;
        for(size_t i=0;i<native.size();i++) {
            auto event=native[i].revents;unsigned fd=native[i].fd;uint32_t bit=1u<<(fd%32);
            if((requests[i]&1) && (event&(POLLIN|POLLHUP|POLLERR))){readers[fd/32]|=bit;bits++;}
            if((requests[i]&2) && (event&(POLLOUT|POLLERR))){writers[fd/32]|=bit;bits++;}
            if((requests[i]&4) && (event&POLLPRI)){exceptions[fd/32]|=bit;bits++;}
        }
        return bits;
    }catch(const std::bad_alloc&){return fail(ENOMEM);}
}
int priority(int which,unsigned who,int value) {
    if(which<0||which>2)return fail(EINVAL);
    int result=::setpriority(which,who,value);return result<0?fail(errno):result;
}
int get_priority(int which,unsigned who) {
    if(which<0||which>2)return fail(EINVAL);
    errno=0;
    int result=::getpriority(which,who);return result<0&&errno?fail(errno):result;
}
}
uintptr_t network_state_symbol(const std::string &name) {
    if (name == "_mine_host_wifi_interfaces") return reinterpret_cast<uintptr_t>(&mine_host_wifi_interfaces);
    if(name=="_mine_host_network_path_snapshot")return reinterpret_cast<uintptr_t>(&pathSnapshot);
    if(name=="_mine_host_network_events_open")return reinterpret_cast<uintptr_t>(&eventsOpen);
    if(name=="_mine_host_network_events_drain")return reinterpret_cast<uintptr_t>(&eventsDrain);
    if(name=="_mine_host_network_primary_ipv4")return reinterpret_cast<uintptr_t>(&primaryIPv4);
    if(name=="_mine_host_network_select")return reinterpret_cast<uintptr_t>(&selectDescriptors);
    if(name=="_mine_host_network_setpriority")return reinterpret_cast<uintptr_t>(&priority);
    if(name=="_mine_host_network_getpriority")return reinterpret_cast<uintptr_t>(&get_priority);
    return 0;
}
}
