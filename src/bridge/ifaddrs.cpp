// SPDX-License-Identifier: MIT -- Linux enumeration, explicit Darwin translation.
#include "../../sdk/include/mine/ifaddrs_abi.h"
#include "ifaddrs.hpp"
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_arp.h>
#include <netpacket/packet.h>
#include <netinet/in.h>
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <climits>
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>
namespace mine {
int darwin_errno(int);
namespace {
struct Failure{int error;};
void need(bool value,int error){if(!value)throw Failure{error};}
template<class F> int guard(F f)noexcept{try{f();return 0;}catch(const Failure&e){return darwin_errno(e.error);}catch(const std::bad_alloc&){return darwin_errno(ENOMEM);}catch(...){return darwin_errno(EIO);}}
std::atomic<uint64_t> live{};
struct Snapshot {
 std::vector<mine_ifaddr_record> records;std::string names;
 Snapshot(){live++;}~Snapshot(){live--;}
};
std::mutex mutex;std::unordered_map<uint64_t,std::shared_ptr<Snapshot>> snapshots;uint64_t next=1;
std::shared_ptr<Snapshot> lookup(uint64_t h){std::lock_guard lock(mutex);auto p=snapshots.find(h);need(p!=snapshots.end(),EINVAL);return p->second;}
uint32_t flags(unsigned native){
 uint32_t out=0;
 const std::pair<unsigned,uint32_t> map[]={{IFF_UP,1},{IFF_BROADCAST,2},{IFF_DEBUG,4},{IFF_LOOPBACK,8},{IFF_POINTOPOINT,16},{IFF_NOTRAILERS,32},{IFF_RUNNING,64},{IFF_NOARP,128},{IFF_PROMISC,256},{IFF_ALLMULTI,512},{IFF_MULTICAST,32768}};
 for(auto [source,target]:map)if(native&source)out|=target;return out;
}
uint32_t linkAddress(const char *name, unsigned index, uint8_t type, const unsigned char *bytes,
                     size_t byteCount, unsigned char out[MINE_IFADDR_ADDRESS_MAX]) {
    const size_t nameLength = std::strlen(name);
    need(index <= UINT16_MAX && nameLength <= UINT8_MAX && byteCount <= UINT8_MAX, EOVERFLOW);
    const size_t length = std::max(size_t(20), 8 + nameLength + byteCount);
    need(length <= MINE_IFADDR_ADDRESS_MAX, EOVERFLOW);
    const uint16_t shortIndex = index;
    out[0] = length;
    out[1] = 18; // Darwin AF_LINK.
    std::memcpy(out + 2, &shortIndex, sizeof(shortIndex));
    out[4] = type;
    out[5] = nameLength;
    out[6] = byteCount;
    out[7] = 0;
    std::memcpy(out + 8, name, nameLength);
    if (byteCount) std::memcpy(out + 8 + nameLength, bytes, byteCount);
    return length;
}
uint32_t address(const sockaddr *source,const char *name,unsigned char out[128]){
 if(!source)return 0;
 if(source->sa_family==AF_INET){const auto *p=reinterpret_cast<const sockaddr_in*>(source);out[0]=16;out[1]=2;std::memcpy(out+2,&p->sin_port,2);std::memcpy(out+4,&p->sin_addr,4);return 16;}
 if(source->sa_family==AF_INET6){const auto *p=reinterpret_cast<const sockaddr_in6*>(source);out[0]=28;out[1]=30;std::memcpy(out+2,&p->sin6_port,2);std::memcpy(out+4,&p->sin6_flowinfo,4);std::memcpy(out+8,&p->sin6_addr,16);std::memcpy(out+24,&p->sin6_scope_id,4);return 28;}
 if (source->sa_family == AF_PACKET) {
    const auto *p = reinterpret_cast<const sockaddr_ll *>(source);
    const unsigned index = p->sll_ifindex > 0 ? unsigned(p->sll_ifindex) : ::if_nametoindex(name);
    const uint8_t type = p->sll_hatype == ARPHRD_ETHER ? 6 : p->sll_hatype == ARPHRD_LOOPBACK ? 24 : 1;
    need(p->sll_halen <= sizeof(p->sll_addr), EOVERFLOW);
    return linkAddress(name, index, type, p->sll_addr, p->sll_halen, out);
 }
 // No Linux sockaddr/statistics layout is exposed as a Darwin struct.
 return 0;
}
int create(uint64_t *out,mine_ifaddrs_info *info){if(out)*out=0;return guard([&]{need(out&&info&&info->struct_size==sizeof(*info),EINVAL);ifaddrs *raw=nullptr;int result=::getifaddrs(&raw);if(result)throw Failure{errno};std::unique_ptr<ifaddrs,decltype(&::freeifaddrs)> source(raw,::freeifaddrs);auto snapshot=std::make_shared<Snapshot>();
 for (auto *p = raw; p; p = p->ifa_next) {
    need(p->ifa_name, EIO);
    mine_ifaddr_record record{};
    record.flags = flags(p->ifa_flags);
    record.addr_length = address(p->ifa_addr, p->ifa_name, record.addr);
    record.netmask_length = address(p->ifa_netmask, p->ifa_name, record.netmask);
    record.dst_length = address(p->ifa_dstaddr, p->ifa_name, record.dst);
    if (!p->ifa_addr && !p->ifa_netmask && !p->ifa_dstaddr) {
        // Linux omits the link sockaddr when RTM_NEWLINK supplies no hardware
        // address. Darwin's AF_LINK still carries the interface name and index.
        if (const unsigned index = ::if_nametoindex(p->ifa_name))
            record.addr_length = linkAddress(p->ifa_name, index, 1, nullptr, 0, record.addr);
    }
    record.name_offset = snapshot->names.size();
    snapshot->names.append(p->ifa_name);
    snapshot->names.push_back(0);
    snapshot->records.push_back(record);
 }
 if(std::getenv("MINE_TRACE_IFADDRS"))std::fprintf(stderr,"mine: getifaddrs records=%zu name_bytes=%zu\n",snapshot->records.size(),snapshot->names.size());
 mine_ifaddrs_info value{sizeof(value),0,snapshot->records.size(),snapshot->names.size()};std::lock_guard lock(mutex);need(next!=0,EOVERFLOW);uint64_t handle=next++;snapshots.emplace(handle,std::move(snapshot));*out=handle;*info=value;
 });}
int copy(uint64_t handle,mine_ifaddr_record *records,size_t capacity,char *names,size_t bytes){return guard([&]{auto value=lookup(handle);need(capacity>=value->records.size()&&bytes>=value->names.size(),ERANGE);need((records||value->records.empty())&&(names||value->names.empty()),EINVAL);if(!value->records.empty())std::memcpy(records,value->records.data(),value->records.size()*sizeof(*records));if(!value->names.empty())std::memcpy(names,value->names.data(),value->names.size());});}
int release(uint64_t h){return guard([&]{std::shared_ptr<Snapshot> old;{std::lock_guard lock(mutex);auto p=snapshots.find(h);need(p!=snapshots.end(),EINVAL);old=std::move(p->second);snapshots.erase(p);}});}
uint64_t liveSnapshots(){return live.load();}
}
int guest_ifaddrs_create(uint64_t *handle,mine_ifaddrs_info *info){return create(handle,info);}
int guest_ifaddrs_copy(uint64_t handle,mine_ifaddr_record *records,size_t count,char *names,size_t bytes){return copy(handle,records,count,names,bytes);}
int guest_ifaddrs_release(uint64_t handle){return release(handle);}
uintptr_t ifaddrs_symbol(const std::string &name){
#define ENTRY(s,f) if(name=="_mine_host_ifaddrs_" s)return reinterpret_cast<uintptr_t>(&f)
 ENTRY("create",create);ENTRY("copy",copy);ENTRY("release",release);ENTRY("live_snapshots",liveSnapshots);
#undef ENTRY
 return 0;
}
}
