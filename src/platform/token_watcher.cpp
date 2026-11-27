// SPDX-License-Identifier: MIT
#include <p11-kit/p11-kit.h>
#include <p11-kit/uri.h>
#include <algorithm>
#include <cerrno>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>
namespace mine {
namespace {
int snapshot(char *buffer,uint32_t capacity) {
    // p11-kit coordinates shared provider initialization across all callers in this process.
    std::vector<std::string> identifiers;
    CK_FUNCTION_LIST **modules=p11_kit_modules_load_and_initialize(0);
    if (!modules) return -EIO;
    struct Finalize { CK_FUNCTION_LIST **modules;~Finalize(){p11_kit_modules_finalize_and_release(modules);} } cleanup{modules};
    try {
        for (CK_FUNCTION_LIST **module=modules;*module;module++) {
            CK_ULONG count=0;if ((*module)->C_GetSlotList(CK_TRUE,nullptr,&count)!=CKR_OK) continue;
            std::vector<CK_SLOT_ID> slots(count);
            CK_RV status=(*module)->C_GetSlotList(CK_TRUE,slots.data(),&count);
            if (status==CKR_BUFFER_TOO_SMALL) {slots.resize(count);status=(*module)->C_GetSlotList(CK_TRUE,slots.data(),&count);}
            if (status!=CKR_OK) continue;
            for (size_t i=0;i<count;i++) {
                CK_TOKEN_INFO token{};
                if ((*module)->C_GetTokenInfo(slots[i],&token)!=CKR_OK) continue;
                P11KitUri *uri=p11_kit_uri_new();if (!uri)return -ENOMEM;
                *p11_kit_uri_get_token_info(uri)=token;char *text=nullptr;
                if (p11_kit_uri_format(uri,P11_KIT_URI_FOR_TOKEN,&text)==P11_KIT_URI_OK) {identifiers.emplace_back(text);free(text);}
                p11_kit_uri_free(uri);
            }
        }
        std::sort(identifiers.begin(),identifiers.end());
        identifiers.erase(std::unique(identifiers.begin(),identifiers.end()),identifiers.end());
        size_t size=1;for (const auto &name:identifiers) {if(name.size()>=INT_MAX-size)return -ENOMEM;size+=name.size()+1;}
        if (buffer && capacity>=size) {
            for (const auto &name:identifiers) {memcpy(buffer,name.c_str(),name.size()+1);buffer+=name.size()+1;}
            *buffer=0;
        }
        return int(size);
    } catch (const std::bad_alloc &) {return -ENOMEM;}
}
}
uintptr_t token_watcher_symbol(const std::string &name) {
    return name=="_mine_host_token_snapshot" ? reinterpret_cast<uintptr_t>(&snapshot) : 0;
}
}
