// SPDX-License-Identifier: MIT -- actual Linux DRM identity, no driver operation.
#pragma once
#include <algorithm>
#include <charconv>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <optional>
#include <string>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <vector>

namespace mine::decode_devices {
struct Device {
    std::string path, physical;
    uint32_t vendor=0, device_major=0, device_minor=0;
    bool boot=false;
};
inline std::string line(const std::filesystem::path &path) {
    std::ifstream stream(path);std::string value;std::getline(stream,value);return value;
}
inline bool number(const std::string &text,uint32_t &out,int base=10) {
    if(text.empty())return false;
    const char *start=text.data(),*end=start+text.size();
    if(base==16&&text.size()>2&&text[0]=='0'&&(text[1]=='x'||text[1]=='X'))start+=2;
    if(start==end)return false;
    auto parsed=std::from_chars(start,end,out,base);
    return parsed.ec==std::errc{}&&parsed.ptr==end;
}
inline bool vendor_number(const std::string &text,uint32_t &out) {
    int base=text.size()>2&&text[0]=='0'&&(text[1]=='x'||text[1]=='X')?16:
             text.size()>1&&text[0]=='0'?8:10;
    return number(text,out,base);
}
inline bool render_name(const std::string &name) {
    return name.size()>7&&name.compare(0,7,"renderD")==0&&
        std::all_of(name.begin()+7,name.end(),[](unsigned char c){return c>='0'&&c<='9';});
}
inline bool character_device(const std::filesystem::path &path,uint32_t &device_major,uint32_t &device_minor) {
    struct stat info{};
    if(::stat(path.c_str(),&info)||!S_ISCHR(info.st_mode))return false;
    device_major=major(info.st_rdev);device_minor=minor(info.st_rdev);return true;
}
template<class Stat>
std::vector<Device> enumerate(const std::filesystem::path &sys,const std::filesystem::path &dev,Stat stat) {
    std::vector<Device> result;std::error_code error;
    for(std::filesystem::directory_iterator i(sys,error),end;i!=end&&!error;i.increment(error)) {
        const auto &entry=*i;std::string name=entry.path().filename().string();
        if(!render_name(name))continue;
        uint32_t device_major=0,device_minor=0;
        if(!stat(dev/name,device_major,device_minor))continue;
        auto pair=line(entry.path()/"dev");auto colon=pair.find(':');uint32_t sys_major=0,sys_minor=0;
        if(colon==std::string::npos||!number(pair.substr(0,colon),sys_major)||
           !number(pair.substr(colon+1),sys_minor)||device_major!=sys_major||device_minor!=sys_minor)continue;
        auto physical=std::filesystem::canonical(entry.path()/"device",error);
        if(error){error.clear();continue;}
        uint32_t vendor=0;auto vendor_text=line(entry.path()/"device/vendor");
        if(!vendor_text.empty()&&!number(vendor_text,vendor,16))continue;
        result.push_back({(dev/name).string(),physical.string(),vendor,device_major,device_minor,
                          line(entry.path()/"device/boot_vga")=="1"});
    }
    return result;
}
inline std::vector<Device> enumerate() {
    return enumerate("/sys/class/drm","/dev/dri",character_device);
}
inline std::optional<std::string> physical_node(const std::string &path,
                                               const std::filesystem::path &sys_dev="/sys/dev/char") {
    uint32_t device_major=0,device_minor=0;
    if(!character_device(path,device_major,device_minor))return std::nullopt;
    std::error_code error;
    auto physical=std::filesystem::canonical(sys_dev/(std::to_string(device_major)+":"+
                                                    std::to_string(device_minor))/"device",error);
    if(error)return std::nullopt;
    return physical.string();
}
inline std::vector<Device> ordered(std::vector<Device> candidates,
                                   const std::optional<std::string> &physical,uint32_t vendor) {
    candidates.erase(std::remove_if(candidates.begin(),candidates.end(),[&](const Device &d){
        return (physical&&d.physical!=*physical)||(vendor&&d.vendor!=vendor);
    }),candidates.end());
    std::sort(candidates.begin(),candidates.end(),[](const Device &a,const Device &b){
        if(a.boot!=b.boot)return a.boot>b.boot;
        if(a.device_major!=b.device_major)return a.device_major<b.device_major;
        if(a.device_minor!=b.device_minor)return a.device_minor<b.device_minor;
        return a.path<b.path;
    });
    return candidates;
}
} // namespace mine::decode_devices

namespace mine {
// Retains already observed CGL identity. It does not create/query an EGL device.
void decode_note_renderer_device(const char *node,bool window);
void decode_note_egl_display(void *display,bool window);
}
