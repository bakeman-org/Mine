// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <fstream>
#include <sstream>
#include <string>
#include <unistd.h>
namespace mine {
inline constexpr const char *sud_identity_name="mine-sud-child-v1";
inline constexpr uint64_t sud_identity_magic=0x31445553454e494dULL;
struct SudIdentity {
    uint64_t magic;
    uint32_t bytes,version;
    int32_t parent,child;
    uint64_t parent_start,child_start;
};
static_assert(sizeof(SudIdentity)==40);
inline uint64_t supervised_start_ticks(int pid) {
    if(pid<=0)return 0;
    std::ifstream file("/proc/"+std::to_string(pid)+"/stat");
    std::string record((std::istreambuf_iterator<char>(file)),{});
    auto last=record.rfind(')');if(last==std::string::npos)return 0;
    std::istringstream fields(record.substr(last+1));std::string value;
    if(!(fields>>value)||value=="Z")return 0;
    for(int i=4;i<22;++i)if(!(fields>>value))return 0;
    uint64_t start=0;fields>>start;return start;
}
}
