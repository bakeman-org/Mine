// SPDX-License-Identifier: MIT
#pragma once
#include <string>
#include <string_view>
#include <vector>
namespace mine {
// GUI bundle launches inherit the caller's search order. Missing Darwin system
// directories follow it; an explicitly empty PATH is an intentional empty value.
inline std::vector<std::string> initial_app_environment(char *const *environment) {
    std::vector<std::string> result;
    bool found=false;
    for(char *const *item=environment;item && *item;++item) {
        std::string entry=*item;
        if(!found && entry.starts_with("PATH=")) {
            found=true;
            const std::string inherited=entry.substr(5);
            if(!inherited.empty()) {
                for(const char *directory:{"/usr/bin","/bin","/usr/sbin","/sbin"}) {
                    bool present=false;
                    for(std::string_view remaining(inherited);;) {
                        auto colon=remaining.find(':');
                        if(remaining.substr(0,colon)==directory){present=true;break;}
                        if(colon==remaining.npos)break;
                        remaining.remove_prefix(colon+1);
                    }
                    if(!present){entry+=':';entry+=directory;}
                }
            }
        }
        result.push_back(std::move(entry));
    }
    if(!found)result.emplace_back("PATH=/usr/bin:/bin:/usr/sbin:/sbin");
    return result;
}
}
