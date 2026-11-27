// SPDX-License-Identifier: MIT
#pragma once
#include <mine_gfx.h>
#include <cstdio>
#include <filesystem>
#include <string>

namespace mine {
inline uint64_t registryForPhysical(const std::string &node) {
    unsigned domain=0,bus=0,slot=0,function=0;char extra=0;
    if(std::sscanf(std::filesystem::path(node).filename().c_str(),"%x:%x:%x.%x%c",
                   &domain,&bus,&slot,&function,&extra)!=4||domain>0xffff||bus>0xff||slot>31||function>7)return 0;
    mine_gfx_pci_info info{};
    return mine_gfx_pci_device(domain,bus,slot,function,&info)?info.registry_id:0;
}
} // namespace mine
