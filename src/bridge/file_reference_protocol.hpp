// SPDX-License-Identifier: MIT -- host-only fixed-width local protocol.
#pragma once
#include "file_reference.hpp"
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <fstream>
#include <string>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
namespace mine::file_reference {
constexpr uint32_t magic=0x4d465231,version=1;
constexpr size_t maximum_path=8192;
enum:uint32_t { Register=1,Resolve=2,ReleaseVolume=3,CreatePath=4 };
struct Request {uint32_t magic_value=magic,version_value=version,operation=0,path_size=0;FileReferenceToken token;};
struct Response {uint32_t magic_value=magic,version_value=version;int32_t error=0;uint32_t path_size=0;FileReferenceToken token;};
static_assert(sizeof(Request)==32&&sizeof(Response)==32);
struct Descriptor {
    int fd=-1;
    Descriptor()=default;explicit Descriptor(int value):fd(value){}
    Descriptor(const Descriptor&)=delete;Descriptor&operator=(const Descriptor&)=delete;
    Descriptor(Descriptor&&v)noexcept:fd(v.fd){v.fd=-1;}
    Descriptor&operator=(Descriptor&&v)noexcept{if(fd>=0)::close(fd);fd=v.fd;v.fd=-1;return*this;}
    ~Descriptor(){if(fd>=0)::close(fd);}
    int release(){int result=fd;fd=-1;return result;}
};
inline int peer_uid(int fd,pid_t *pid=nullptr) {
    ucred value{};socklen_t size=sizeof(value);
    if(getsockopt(fd,SOL_SOCKET,SO_PEERCRED,&value,&size))return errno;
    if(size!=sizeof(value)||value.uid!=geteuid())return EACCES;
    if(pid)*pid=value.pid;return 0;
}
inline int private_directory(const std::string &path,bool create) {
    if(create&&mkdir(path.c_str(),0700)&&errno!=EEXIST)return errno;
    struct stat s{};if(lstat(path.c_str(),&s))return errno;
    if(!S_ISDIR(s.st_mode)||s.st_uid!=geteuid()||(s.st_mode&0077))return EACCES;
    return 0;
}
inline int endpoint(std::string &path) {
    std::string base;
    if(const char *test=getenv("MINE_FILE_REFERENCE_DIRECTORY"))base=test;
    else {
        base="/run/user/"+std::to_string(geteuid());
        if(int error=private_directory(base,false)) {
            if(error!=ENOENT)return error;
            base="/tmp/mine-file-reference-"+std::to_string(geteuid());
        }
    }
    if(base.empty()||base.front()!='/')return EINVAL;
    if(int error=private_directory(base,true))return error;
    std::ifstream stream("/proc/sys/kernel/random/boot_id");std::string boot;stream>>boot;
    if(boot.size()!=36||boot.find_first_not_of("0123456789abcdef-")!=std::string::npos)return EIO;
    struct stat ns{};if(stat("/proc/self/ns/mnt",&ns))return errno;
    path=base+"/mine-fileref-"+boot+"-"+std::to_string(ns.st_ino)+".sock";
    if(path.size()>=sizeof(sockaddr_un::sun_path))return ENAMETOOLONG;
    return 0;
}
inline int connect_endpoint(const std::string &path,Descriptor &fd) {
    Descriptor socket(::socket(AF_UNIX,SOCK_SEQPACKET|SOCK_CLOEXEC,0));if(socket.fd<0)return errno;
    sockaddr_un address{};address.sun_family=AF_UNIX;std::memcpy(address.sun_path,path.c_str(),path.size()+1);
    if(connect(socket.fd,reinterpret_cast<sockaddr*>(&address),sizeof(address)))return errno;
    if(int error=peer_uid(socket.fd))return error;
    timeval timeout{5,0};setsockopt(socket.fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));setsockopt(socket.fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
    fd=std::move(socket);return 0;
}
inline int read_fd_path(int fd,std::string &path) {
    char bytes[maximum_path+1];std::string proc="/proc/self/fd/"+std::to_string(fd);
    ssize_t size=readlink(proc.c_str(),bytes,maximum_path);
    if(size<0)return errno;if(size==ssize_t(maximum_path))return ENAMETOOLONG;
    path.assign(bytes,size);return path.empty()||path.front()!='/'?ENOENT:0;
}
}
