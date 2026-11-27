// SPDX-License-Identifier: MIT -- unprivileged per-user/session link anchors.
#include "file_reference_protocol.hpp"
#include <array>
#include <algorithm>
#include <map>
#include <memory>
#include <poll.h>
#include <sstream>
#include <sys/file.h>
#include <sys/inotify.h>
#include <sys/random.h>
#include <sys/statfs.h>
#include <vector>

namespace mine::file_reference {
namespace {
using DirectoryKey=std::pair<uint64_t,uint64_t>;
struct Parent {
    Descriptor fd;DirectoryKey key{};int watch=-1;size_t references=0;bool active=true;
    std::map<std::string,uint64_t,std::less<>> names;
    std::map<std::string,std::vector<uint64_t>,std::less<>> displaced;
};
struct Entry {
    Descriptor fd;FileReferenceToken token;std::shared_ptr<Parent> parent;
    std::string leaf;dev_t device=0;ino_t inode=0;bool moving=false,displaced=false;uint32_t move_cookie=0;
};
std::string parent_path(std::string_view path) {
    size_t slash=path.rfind('/');return slash==0?"/":std::string(path.substr(0,slash));
}
std::string leaf_path(std::string_view path) {return std::string(path.substr(path.rfind('/')+1));}
std::string joined(std::string_view parent,std::string_view leaf) {
    return std::string(parent)+(parent=="/"?"":"/")+std::string(leaf);
}
bool deleted_suffix(std::string_view value){return value.ends_with(" (deleted)");}
uint64_t volume(int fd,int &error) {
    struct statfs s{};if(fstatfs(fd,&s)){error=errno;return 0;}
    uint64_t result;static_assert(sizeof(result)==sizeof(s.f_fsid));std::memcpy(&result,&s.f_fsid,sizeof(result));return result;
}
struct FilesystemContext {
    std::map<std::string,std::vector<std::string>> credentials;
    std::array<DirectoryKey,3> roots{};
    bool operator==(const FilesystemContext&)const=default;
};
int filesystem_context(pid_t pid,FilesystemContext &out) {
    const std::string base="/proc/"+std::to_string(pid)+"/";
    errno=0;std::ifstream status(base+"status");if(!status)return errno?errno:EACCES;
    std::string line;
    while(std::getline(status,line)) {
        const auto separator=line.find(':');if(separator==std::string::npos)continue;
        const auto field=line.substr(0,separator);
        if(field!="Uid"&&field!="Gid"&&field!="Groups"&&field!="CapEff")continue;
        std::istringstream words(line.substr(separator+1));std::string word;auto &values=out.credentials[field];
        while(words>>word)values.push_back(std::move(word));
        if(field=="Groups")std::sort(values.begin(),values.end());
    }
    if(out.credentials.size()!=4)return EIO;
    const char *paths[]={"ns/mnt","ns/user","root"};
    for(size_t i=0;i<out.roots.size();++i) {
        struct stat s{};if(stat((base+paths[i]).c_str(),&s))return errno;
        out.roots[i]={uint64_t(s.st_dev),uint64_t(s.st_ino)};
    }
    return 0;
}
int compatible_path_peer(pid_t pid) {
    FilesystemContext expected,actual;
    if(int error=filesystem_context(getpid(),expected))return error;
    if(int error=filesystem_context(pid,actual))return error;
    return actual==expected?0:ENOTSUP;
}
class Broker {
    Descriptor notifications;
    std::map<DirectoryKey,std::shared_ptr<Parent>> parents;
    std::map<int,std::weak_ptr<Parent>> watches;
    std::map<uint64_t,std::shared_ptr<Entry>> entries;
    std::map<uint32_t,std::vector<uint64_t>> moves;
    uint64_t next=0;
    void forget_displaced(const std::shared_ptr<Entry>&entry) {
        if(!entry->displaced)return;
        auto &pending=entry->parent->displaced;
        auto found=pending.find(entry->leaf);
        if(found!=pending.end()) {
            std::erase(found->second,entry->token.link);
            if(found->second.empty())pending.erase(found);
        }
        entry->displaced=false;
    }
    void displace(const std::shared_ptr<Parent>&parent,std::string_view leaf) {
        auto named=parent->names.find(leaf);if(named==parent->names.end())return;
        auto entry=entries.at(named->second);
        // RENAME_EXCHANGE reports a second FROM after this TO. Keep the old
        // occupant separately so that FROM cannot select the new occupant.
        parent->displaced[std::string(leaf)].push_back(entry->token.link);
        parent->names.erase(named);entry->displaced=true;entry->moving=true;
    }
    bool shadow_unlinked(const std::shared_ptr<Entry>&entry) {
        std::string directory,path;
        if(read_fd_path(entry->parent->fd.fd,directory)||read_fd_path(entry->fd.fd,path))return false;
        return path==joined(directory,entry->leaf)+" (deleted)";
    }
    std::shared_ptr<Entry> move_source(const std::shared_ptr<Parent>&parent,std::string_view leaf) {
        for(;;) {
            auto pending=parent->displaced.find(leaf);
            if(pending==parent->displaced.end())break;
            auto entry=entries.at(pending->second.front());
            // A normal overwrite followed by another rename must select the
            // replacement, rather than its now-unlinked predecessor.
            if(shadow_unlinked(entry)){retire(entry->token.link);continue;}
            forget_displaced(entry);return entry;
        }
        auto named=parent->names.find(leaf);
        if(named==parent->names.end())return nullptr;
        auto entry=entries.at(named->second);std::string current;
        // The FROM half of an exchange may describe an unregistered old
        // occupant. Do not move the newly indexed entry which is still here.
        if(!validate(entry->fd.fd,parent,leaf,current))return nullptr;
        return entry;
    }
    void retire_unlinked_shadows() {
        std::vector<uint64_t> removed;
        for(auto &[id,entry]:entries)if(entry->displaced&&shadow_unlinked(entry))removed.push_back(id);
        for(auto id:removed)retire(id);
    }
    void forget_move(const std::shared_ptr<Entry>&entry) {
        if(!entry->move_cookie)return;
        auto pending=moves.find(entry->move_cookie);
        if(pending!=moves.end()) {
            std::erase(pending->second,entry->token.link);
            if(pending->second.empty())moves.erase(pending);
        }
        entry->move_cookie=0;
    }
    void discard_parent(const std::shared_ptr<Parent>&parent) {
        if(parent->references||!parent->active)return;
        parent->active=false;watches.erase(parent->watch);inotify_rm_watch(notifications.fd,parent->watch);
        auto found=parents.find(parent->key);if(found!=parents.end()&&found->second==parent)parents.erase(found);
    }
    void retire(uint64_t link) {
        auto found=entries.find(link);if(found==entries.end())return;
        auto object=found->second;auto parent=object->parent;forget_displaced(object);forget_move(object);
        auto name=parent->names.find(object->leaf);
        if(name!=parent->names.end()&&name->second==link)parent->names.erase(name);
        entries.erase(found);object->fd=Descriptor{};
        --parent->references;discard_parent(parent);
    }
    int ensure_parent(std::string_view path,std::shared_ptr<Parent>&out) {
        Descriptor fd(open(std::string(path).c_str(),O_PATH|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC));if(fd.fd<0)return errno;
        struct stat s{};if(fstat(fd.fd,&s))return errno;
        DirectoryKey key{uint64_t(s.st_dev),uint64_t(s.st_ino)};
        auto found=parents.find(key);if(found!=parents.end()){out=found->second;return 0;}
        std::string proc="/proc/self/fd/"+std::to_string(fd.fd);
        constexpr uint32_t mask=IN_DELETE|IN_MOVED_FROM|IN_MOVED_TO|IN_DELETE_SELF|IN_MOVE_SELF|IN_UNMOUNT|IN_ONLYDIR;
        int watch=inotify_add_watch(notifications.fd,proc.c_str(),mask);if(watch<0)return errno;
        try {
            auto parent=std::make_shared<Parent>();parent->fd=std::move(fd);parent->key=key;parent->watch=watch;
            parents.emplace(key,parent);
            try{watches.emplace(watch,parent);}catch(...){parents.erase(key);throw;}
            out=std::move(parent);return 0;
        }catch(...){inotify_rm_watch(notifications.fd,watch);throw;}
    }
    int validate(int fd,const std::shared_ptr<Parent>&parent,std::string_view leaf,std::string &path) {
        if(!parent->active)return ESTALE;
        std::string directory;if(int error=read_fd_path(parent->fd.fd,directory))return error;
        std::string expected=leaf.empty()&&directory=="/"?directory:joined(directory,leaf);
        if(int error=read_fd_path(fd,path))return error;
        if(path!=expected)return ENOENT; // Never strip or reinterpret a suffix.
        Descriptor current(openat(parent->fd.fd,leaf.empty()?".":std::string(leaf).c_str(),O_PATH|O_NOFOLLOW|O_CLOEXEC));if(current.fd<0)return errno;
        struct stat a{},b{};if(fstat(fd,&a)||fstat(current.fd,&b))return errno;
        if(a.st_dev!=b.st_dev||a.st_ino!=b.st_ino||((a.st_mode^b.st_mode)&S_IFMT))return ENOENT;
        return 0;
    }
    int adopt(const std::shared_ptr<Entry>&entry,const std::shared_ptr<Parent>&parent,std::string leaf) {
        ++parent->references; // Keep a destination watch through replacement.
        auto occupied=parent->names.find(leaf);
        // Prepare insertion before removing the original registration.
        try{
            if(occupied!=parent->names.end()&&occupied->second!=entry->token.link)displace(parent,leaf);
            parent->names.insert_or_assign(leaf,entry->token.link);
        }
        catch(...){--parent->references;discard_parent(parent);throw;}
        auto old=entry->parent;
        if(old!=parent||entry->leaf!=leaf) {
            auto found=old->names.find(entry->leaf);
            if(found!=old->names.end()&&found->second==entry->token.link)old->names.erase(found);
        }
        if(old!=parent){--old->references;entry->parent=parent;discard_parent(old);}
        else --parent->references;
        forget_move(entry);entry->leaf=std::move(leaf);entry->moving=false;return 0;
    }
public:
    int initialize() {
        notifications=Descriptor(inotify_init1(IN_CLOEXEC|IN_NONBLOCK));if(notifications.fd<0)return errno;
        ssize_t size;do{size=getrandom(&next,sizeof(next),0);}while(size<0&&errno==EINTR);
        if(size!=sizeof(next))return size<0?errno:EIO;
        next|=uint64_t{1}<<63;if(next==UINT64_MAX)--next;return 0;
    }
    int notification_fd()const{return notifications.fd;}
    void drain() {
        alignas(inotify_event)std::array<char,65536> buffer{};
        for(;;) {
            ssize_t bytes=read(notifications.fd,buffer.data(),buffer.size());
            if(bytes<0){if(errno==EINTR)continue;retire_unlinked_shadows();return;}if(!bytes)return;
            for(size_t offset=0;offset+sizeof(inotify_event)<=size_t(bytes);) {
                auto *event=reinterpret_cast<const inotify_event*>(buffer.data()+offset);offset+=sizeof(*event)+event->len;
                if(event->mask&IN_Q_OVERFLOW){while(!entries.empty())retire(entries.begin()->first);moves.clear();continue;}
                auto watched=watches.find(event->wd);if(watched==watches.end())continue;
                auto parent=watched->second.lock();if(!parent)continue;
                if(event->mask&(IN_DELETE_SELF|IN_UNMOUNT|IN_IGNORED)) {
                    std::vector<uint64_t> ids;for(auto &[id,entry]:entries)if(entry->parent==parent)ids.push_back(id);
                    for(auto id:ids)retire(id);continue;
                }
                std::string name=event->len?std::string(event->name,strnlen(event->name,event->len)):std::string{};
                auto named=parent->names.find(name);
                if(event->mask&IN_DELETE){if(named!=parent->names.end())retire(named->second);continue;}
                if(event->mask&IN_MOVED_FROM) {
                    if(auto entry=move_source(parent,name)) {
                        uint64_t id=entry->token.link;
                        auto current=parent->names.find(name);
                        if(current!=parent->names.end()&&current->second==id)parent->names.erase(current);
                        forget_move(entry);entry->moving=true;entry->move_cookie=event->cookie;moves[event->cookie].push_back(id);
                    }
                    continue;
                }
                if(event->mask&IN_MOVED_TO) {
                    auto pending=moves.find(event->cookie);
                    if(pending!=moves.end()) {
                        auto ids=std::move(pending->second);moves.erase(pending);
                        for(auto id:ids){auto entry=entries.find(id);if(entry!=entries.end()&&adopt(entry->second,parent,name))retire(id);}
                    }else if(named!=parent->names.end()) {
                        std::string current;auto entry=entries.at(named->second);
                        if(validate(entry->fd.fd,parent,name,current))displace(parent,name);
                    }
                }
            }
        }
    }
    int create(Descriptor fd,std::string_view known,FileReferenceToken &token) {
        if(known.empty()||known.front()!='/'||known.find('\0')!=std::string_view::npos)return EINVAL;
        int flags=fcntl(fd.fd,F_GETFL);if(flags<0)return errno;if(!(flags&O_PATH)||!(flags&O_NOFOLLOW))return EINVAL;
        std::string directory=known=="/"?"/":parent_path(known),leaf=known=="/"?"":leaf_path(known);
        if(directory.empty()||(!leaf.empty()&&(leaf=="."||leaf=="..")))return EINVAL;
        std::shared_ptr<Parent> parent;if(int error=ensure_parent(directory,parent))return error;
        drain();std::string path;
        if(!parent->displaced.empty()){discard_parent(parent);return EAGAIN;}
        if(int error=validate(fd.fd,parent,leaf,path)){discard_parent(parent);return error;}
        auto found=parent->names.find(leaf);
        if(found!=parent->names.end()) {
            auto existing=entries.at(found->second);std::string previous;struct stat a{},b{};
            if(!validate(existing->fd.fd,parent,leaf,previous)&&!fstat(existing->fd.fd,&a)&&!fstat(fd.fd,&b)&&a.st_dev==b.st_dev&&a.st_ino==b.st_ino){token=existing->token;return 0;}
            retire(existing->token.link);
            if(!parent->active){if(int error=ensure_parent(directory,parent))return error;}
        }
        drain();if(int error=validate(fd.fd,parent,leaf,path)){discard_parent(parent);return error;}
        struct stat status{};if(fstat(fd.fd,&status)){discard_parent(parent);return errno;}
        int error=0;uint64_t filesystem=volume(fd.fd,error);if(error){discard_parent(parent);return error;}
        if(next==UINT64_MAX){discard_parent(parent);return ENOSPC;}
        auto entry=std::make_shared<Entry>();entry->fd=std::move(fd);entry->token={filesystem,++next};entry->parent=parent;entry->leaf=leaf;entry->device=status.st_dev;entry->inode=status.st_ino;
        entries.emplace(entry->token.link,entry);
        try{parent->names.emplace(leaf,entry->token.link);}catch(...){entries.erase(entry->token.link);discard_parent(parent);throw;}
        ++parent->references;token=entry->token;return 0;
    }
    int create_path(std::string_view known,FileReferenceToken &token,char &type) {
        if(known.empty()||known.front()!='/'||known.find('\0')!=std::string_view::npos)return EINVAL;
        const std::string directory=known=="/"?"/":parent_path(known),leaf=known=="/"?"":leaf_path(known);
        if(directory.empty()||leaf=="."||leaf=="..")return EINVAL;
        std::shared_ptr<Parent> parent;if(int error=ensure_parent(directory,parent))return error;
        try {
            drain();if(!parent->active){discard_parent(parent);return ESTALE;}
            Descriptor fd(openat(parent->fd.fd,leaf.empty()?".":leaf.c_str(),O_PATH|O_NOFOLLOW|O_CLOEXEC));
            if(fd.fd<0){int error=errno;discard_parent(parent);return error;}
            struct stat s{};if(fstat(fd.fd,&s)){int error=errno;discard_parent(parent);return error;}
            int error=create(std::move(fd),known,token);discard_parent(parent);
            if(error)return error;
            type=S_ISDIR(s.st_mode)?'d':S_ISLNK(s.st_mode)?'l':S_ISREG(s.st_mode)?'f':'o';
            return 0;
        }catch(...){discard_parent(parent);throw;}
    }
    int resolve(FileReferenceToken token,std::string &path) {
        drain();auto found=entries.find(token.link);if(found==entries.end()||found->second->token.volume!=token.volume)return ENOENT;
        auto entry=found->second;std::string current;
        if(entry->displaced)return EAGAIN;
        int error=entry->moving?ESTALE:validate(entry->fd.fd,entry->parent,entry->leaf,current);
        if(error) {
            if((error=read_fd_path(entry->fd.fd,current)))return error;
            // A non-suffixed kernel path proves this retained dentry is linked.
            // Unknown-parent moves to a suffixed name remain fail-closed; the
            // public fd API cannot disambiguate that unobserved history.
            if(deleted_suffix(current)){retire(token.link);return ESTALE;}
            std::shared_ptr<Parent> parent;if((error=ensure_parent(parent_path(current),parent)))return error;
            std::string leaf=leaf_path(current),checked;
            if((error=validate(entry->fd.fd,parent,leaf,checked))){discard_parent(parent);return error;}
            if((error=adopt(entry,parent,std::move(leaf))))return error;
            current=std::move(checked);
        }
        drain();if(!entries.contains(token.link))return ENOENT;
        if((error=validate(entry->fd.fd,entry->parent,entry->leaf,path)))return error;
        return 0;
    }
    void release_volume(uint64_t filesystem) {
        std::vector<uint64_t> ids;for(auto &[id,entry]:entries)if(entry->token.volume==filesystem)ids.push_back(id);
        for(auto id:ids)retire(id);
    }
};

void serve(int socket,Broker &broker) {
    pid_t peer=0;if(peer_uid(socket,&peer))return;
    std::array<char,sizeof(Request)+maximum_path> bytes{};
    alignas(cmsghdr)char ancillary[CMSG_SPACE(sizeof(int)*16)]{};
    iovec data{bytes.data(),bytes.size()};msghdr message{};message.msg_iov=&data;message.msg_iovlen=1;message.msg_control=ancillary;message.msg_controllen=sizeof(ancillary);
    ssize_t size;do{size=recvmsg(socket,&message,MSG_CMSG_CLOEXEC|MSG_TRUNC);}while(size<0&&errno==EINTR);
    std::array<Descriptor,16> descriptors;size_t descriptor_count=0;
    for(cmsghdr *header=CMSG_FIRSTHDR(&message);header;header=CMSG_NXTHDR(&message,header)) {
        if(header->cmsg_level==SOL_SOCKET&&header->cmsg_type==SCM_RIGHTS&&header->cmsg_len>=CMSG_LEN(0)) {
            size_t count=(header->cmsg_len-CMSG_LEN(0))/sizeof(int);auto *fds=reinterpret_cast<const int*>(CMSG_DATA(header));
            for(size_t i=0;i<count;++i) {
                if(descriptor_count<descriptors.size())descriptors[descriptor_count++]=Descriptor(fds[i]);
                else close(fds[i]);
            }
        }
    }
    Response response;std::string path;
    try {
        if(size<ssize_t(sizeof(Request))||size>ssize_t(bytes.size())||(message.msg_flags&(MSG_TRUNC|MSG_CTRUNC)))response.error=EPROTO;
        else {
            Request request;std::memcpy(&request,bytes.data(),sizeof(request));
            if(request.magic_value!=magic||request.version_value!=version||request.path_size>maximum_path||size_t(size)!=sizeof(request)+request.path_size)response.error=EPROTO;
            else if(request.operation==Register) {
                if(descriptor_count!=1)response.error=EINVAL;
                else response.error=broker.create(std::move(descriptors.front()),std::string_view(bytes.data()+sizeof(request),request.path_size),response.token);
            }else if(request.operation==CreatePath&&!descriptor_count) {
                response.error=compatible_path_peer(peer);
                if(!response.error) {
                    char type=0;response.error=broker.create_path(std::string_view(bytes.data()+sizeof(request),request.path_size),response.token,type);
                    if(!response.error)path.assign(1,type);
                }
            }else if(request.operation==Resolve&&!descriptor_count&&!request.path_size)response.error=broker.resolve(request.token,path);
            else if(request.operation==ReleaseVolume&&!descriptor_count&&!request.path_size)broker.release_volume(request.token.volume);
            else response.error=EINVAL;
        }
    }catch(const std::bad_alloc&){response.error=ENOMEM;path.clear();}
    response.path_size=response.error?0:path.size();
    iovec output[2]{{&response,sizeof(response)},{path.data(),response.path_size}};msghdr reply{};reply.msg_iov=output;reply.msg_iovlen=response.path_size?2:1;
    ssize_t sent;do{sent=sendmsg(socket,&reply,MSG_NOSIGNAL);}while(sent<0&&errno==EINTR);
}
}
int broker_main(bool daemon) {
    std::string path;if(int error=endpoint(path))return error;
    Descriptor lock(open((path+".lock").c_str(),O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0600));if(lock.fd<0)return errno;
    struct stat lock_status{};if(fstat(lock.fd,&lock_status))return errno;
    if(!S_ISREG(lock_status.st_mode)||lock_status.st_uid!=geteuid()||(lock_status.st_mode&0077))return EACCES;
    if(flock(lock.fd,LOCK_EX|LOCK_NB))return errno==EWOULDBLOCK?0:errno;
    struct stat stale{};
    if(!lstat(path.c_str(),&stale)) {
        if(!S_ISSOCK(stale.st_mode)||stale.st_uid!=geteuid())return EACCES;
        if(unlink(path.c_str()))return errno;
    }else if(errno!=ENOENT)return errno;
    // Bind in the persistent process so SO_PEERCRED reports its actual PID,
    // while the short posix_spawn launcher is synchronously reaped by client.
    if(daemon) {
        pid_t child=fork();if(child<0)return errno;if(child>0)return 0;if(setsid()<0)return errno;
    }
    Descriptor listener(socket(AF_UNIX,SOCK_SEQPACKET|SOCK_CLOEXEC,0));if(listener.fd<0)return errno;
    sockaddr_un address{};address.sun_family=AF_UNIX;std::memcpy(address.sun_path,path.c_str(),path.size()+1);
    mode_t previous=umask(0077);int bound=bind(listener.fd,reinterpret_cast<sockaddr*>(&address),sizeof(address));int bind_error=errno;umask(previous);
    if(bound)return bind_error;if(listen(listener.fd,32))return errno;
    Broker broker;if(int error=broker.initialize())return error;
    for(;;) {
        pollfd events[2]{{listener.fd,POLLIN,0},{broker.notification_fd(),POLLIN,0}};
        int result;do{result=poll(events,2,-1);}while(result<0&&errno==EINTR);if(result<0)return errno;
        if(events[1].revents&POLLIN)broker.drain();
        if(events[0].revents&POLLIN) {
            Descriptor client(accept4(listener.fd,nullptr,nullptr,SOCK_CLOEXEC));if(client.fd<0)continue;
            timeval timeout{5,0};setsockopt(client.fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));setsockopt(client.fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
            serve(client.fd,broker);
        }
    }
}
}
int main(int argc,char **argv){return mine::file_reference::broker_main(argc==2&&!std::strcmp(argv[1],"--daemon"));}
