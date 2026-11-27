// SPDX-License-Identifier: MIT
#include "file_reference_protocol.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <thread>
#include <vector>
extern char **environ;
namespace mine {
namespace {
using namespace file_reference;
int start_broker() {
    std::string helper;
    if(const char *configured=getenv("MINE_FILE_REFERENCE_BROKER"))helper=configured;
    else {
        char buffer[8192];ssize_t size=readlink("/proc/self/exe",buffer,sizeof(buffer));
        if(size<0)return errno;if(size==sizeof(buffer))return ENAMETOOLONG;
        helper.assign(buffer,size);helper.resize(helper.rfind('/')+1);helper+="mine-file-reference-broker";
#ifdef MINE_FILE_REFERENCE_BROKER_PATH
        if(access(helper.c_str(),X_OK))helper=MINE_FILE_REFERENCE_BROKER_PATH;
#endif
    }
    if(helper.empty()||helper.front()!='/')return EINVAL;
    posix_spawn_file_actions_t actions;int error=posix_spawn_file_actions_init(&actions);if(error)return error;
    posix_spawnattr_t attributes;error=posix_spawnattr_init(&attributes);
    if(error){posix_spawn_file_actions_destroy(&actions);return error;}
    for(int fd=0;!error&&fd<3;++fd)error=posix_spawn_file_actions_addopen(&actions,fd,"/dev/null",fd?O_WRONLY:O_RDONLY,0);
    if(!error)error=posix_spawn_file_actions_addclosefrom_np(&actions,3);
    sigset_t empty;sigemptyset(&empty);sigset_t defaults;sigemptyset(&defaults);
    for(int signal:{SIGTERM,SIGINT,SIGHUP,SIGPIPE,SIGCHLD})sigaddset(&defaults,signal);
    if(!error)error=posix_spawnattr_setsigmask(&attributes,&empty);
    if(!error)error=posix_spawnattr_setsigdefault(&attributes,&defaults);
    if(!error)error=posix_spawnattr_setflags(&attributes,POSIX_SPAWN_SETSIGMASK|POSIX_SPAWN_SETSIGDEF);
    pid_t child=-1;char *argv[]={helper.data(),const_cast<char*>("--daemon"),nullptr};
    if(!error)error=posix_spawn(&child,helper.c_str(),&actions,&attributes,argv,environ);
    posix_spawnattr_destroy(&attributes);posix_spawn_file_actions_destroy(&actions);
    if(error)return error;
    int status;while(waitpid(child,&status,0)<0){if(errno!=EINTR)return errno;}
    return WIFEXITED(status)?WEXITSTATUS(status):EIO;
}
int transact(Request request,std::string_view path,int descriptor,Response &response,std::string &output) {
    std::string socket_path;if(int error=endpoint(socket_path))return error;
    Descriptor socket;int error=connect_endpoint(socket_path,socket);
    if(error==ENOENT||error==ECONNREFUSED) {
        if((error=start_broker()))return error;
        for(unsigned attempt=0;attempt<100;++attempt) {
            error=connect_endpoint(socket_path,socket);if(!error)break;
            if(error!=ENOENT&&error!=ECONNREFUSED)return error;
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
    }
    if(error)return error;
    std::array<iovec,2> vectors{{{&request,sizeof(request)},{const_cast<char*>(path.data()),path.size()}}};
    msghdr message{};message.msg_iov=vectors.data();message.msg_iovlen=path.empty()?1:2;
    alignas(cmsghdr)char control[CMSG_SPACE(sizeof(int))]{};
    if(descriptor>=0) {
        message.msg_control=control;message.msg_controllen=sizeof(control);
        cmsghdr *header=CMSG_FIRSTHDR(&message);header->cmsg_level=SOL_SOCKET;header->cmsg_type=SCM_RIGHTS;header->cmsg_len=CMSG_LEN(sizeof(int));std::memcpy(CMSG_DATA(header),&descriptor,sizeof(descriptor));
    }
    ssize_t sent;do{sent=sendmsg(socket.fd,&message,MSG_NOSIGNAL);}while(sent<0&&errno==EINTR);
    if(sent<0)return errno;if(size_t(sent)!=sizeof(request)+path.size())return EIO;
    std::array<char,sizeof(Response)+maximum_path> bytes{};
    ssize_t received;do{received=recv(socket.fd,bytes.data(),bytes.size(),MSG_TRUNC);}while(received<0&&errno==EINTR);
    if(received<0)return errno;
    if(size_t(received)<sizeof(Response)||size_t(received)>bytes.size())return EPROTO;
    std::memcpy(&response,bytes.data(),sizeof(response));
    if(response.magic_value!=magic||response.version_value!=version||response.path_size>maximum_path||sizeof(response)+response.path_size!=size_t(received))return EPROTO;
    if(response.error)return response.error>0?response.error:EPROTO;
    output.assign(bytes.data()+sizeof(response),response.path_size);
    if(output.find('\0')!=std::string::npos)return EPROTO;
    return 0;
}
}
int create_file_reference(std::string_view knownHostPath,FileReferenceToken *output,FileReferenceType *type) {
    if(!output||!type||knownHostPath.empty()||knownHostPath.front()!='/'||knownHostPath.find('\0')!=std::string_view::npos)return EINVAL;
    if(knownHostPath.size()>file_reference::maximum_path)return ENAMETOOLONG;
    try {
        file_reference::Request request;request.operation=file_reference::CreatePath;request.path_size=knownHostPath.size();
        file_reference::Response response;std::string payload;
        int error=transact(request,knownHostPath,-1,response,payload);
        if(error==EACCES||error==ENOTSUP||error==EINVAL) {
            // The caller's fd carries its actual filesystem authority. Keep
            // existing service identities when delegation is unavailable.
            file_reference::Descriptor descriptor(::open(std::string(knownHostPath).c_str(),
                                                         O_PATH|O_NOFOLLOW|O_CLOEXEC));
            if(descriptor.fd<0)return errno;
            struct stat status{};if(::fstat(descriptor.fd,&status))return errno;
            FileReferenceToken token;
            if((error=register_file_reference(descriptor.fd,knownHostPath,&token)))return error;
            const auto kind=S_ISDIR(status.st_mode)?FileReferenceType::Directory:
                S_ISLNK(status.st_mode)?FileReferenceType::SymbolicLink:
                S_ISREG(status.st_mode)?FileReferenceType::Regular:FileReferenceType::Other;
            *output=token;*type=kind;return 0;
        }
        if(error)return error;
        if(!response.token.link||payload.size()!=1)return EPROTO;
        FileReferenceType result;
        switch(payload[0]) {
            case 'f':result=FileReferenceType::Regular;break;
            case 'd':result=FileReferenceType::Directory;break;
            case 'l':result=FileReferenceType::SymbolicLink;break;
            case 'o':result=FileReferenceType::Other;break;
            default:return EPROTO;
        }
        *output=response.token;*type=result;return 0;
    }catch(const std::bad_alloc&){return ENOMEM;}
}
int register_file_reference(int fd,std::string_view knownHostPath,FileReferenceToken *output) {
    if(!output||fd<0||knownHostPath.empty()||knownHostPath.front()!='/'||knownHostPath.find('\0')!=std::string_view::npos)return EINVAL;
    if(knownHostPath.size()>file_reference::maximum_path)return ENAMETOOLONG;
    try {
        file_reference::Request request;request.operation=file_reference::Register;request.path_size=knownHostPath.size();
        file_reference::Response response;std::string unused;
        int error=transact(request,knownHostPath,fd,response,unused);if(error)return error;
        if(!response.token.link)return EPROTO;*output=response.token;return 0;
    }catch(const std::bad_alloc&){return ENOMEM;}
}
int resolve_file_reference(FileReferenceToken token,std::string &hostPath) {
    if(!token.link)return ENOENT;
    try {
        file_reference::Request request;request.operation=file_reference::Resolve;request.token=token;
        file_reference::Response response;std::string output;
        int error=transact(request,{},-1,response,output);if(error)return error;
        if(output.empty()||output.front()!='/')return EPROTO;hostPath=std::move(output);return 0;
    }catch(const std::bad_alloc&){return ENOMEM;}
}
int release_file_references_for_volume(uint64_t volume) {
    try {
        file_reference::Request request;request.operation=file_reference::ReleaseVolume;request.token.volume=volume;
        file_reference::Response response;std::string unused;
        return transact(request,{},-1,response,unused);
    }catch(const std::bad_alloc&){return ENOMEM;}
}
}
