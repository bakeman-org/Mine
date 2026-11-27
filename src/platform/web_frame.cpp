// SPDX-License-Identifier: MIT -- browser DMA-BUF ownership stays in the Native process.
#include "web_frame.hpp"
#include "../../sdk/include/mine/web_frame_abi.h"
#include "ui_gpu.hpp"
#include <mine_gfx.h>
#include <array>
#include <algorithm>
#include <cstdio>
#include <chrono>
#include <atomic>
#include <cerrno>
#include <condition_variable>
#include <cstring>
#include <fcntl.h>
#include <memory>
#include <mutex>
#include <poll.h>
#include <sys/socket.h>
#include <thread>
#include <unordered_map>
#include <vector>
#include <unistd.h>
namespace mine {
namespace {
constexpr uint32_t framePresented=27,frameReleased=28;
// Empty UI frames must not instantiate browser bookkeeping or a worker.
std::atomic<bool> pendingPresentations{false};
bool sendBytes(int fd,const void *bytes,size_t size) {
    const char *data=static_cast<const char *>(bytes);
    while(size) {
        ssize_t count=send(fd,data,size,MSG_NOSIGNAL);
        if(count<0&&errno==EINTR)continue;
        if(count<=0)return false;
        data+=count;size-=size_t(count);
    }
    return true;
}
struct Session {
    std::mutex writer;
    int fd=-1;
    std::atomic<bool> alive{true};
    explicit Session(int socket):fd(fcntl(socket,F_DUPFD_CLOEXEC,3)){}
    ~Session(){if(fd>=0)close(fd);}
    int write(const mine_web_session_packet *packet,const void *body) {
        std::lock_guard guard(writer);
        if(!alive||fd<0)return -1;
        if(sendBytes(fd,packet,sizeof(*packet))&&sendBytes(fd,body,packet->length))return 0;
        alive=false;shutdown(fd,SHUT_RDWR);return -1;
    }
    void disconnect(){alive=false;if(fd>=0)shutdown(fd,SHUT_RDWR);}
};
struct Frame {
    std::shared_ptr<Session> session;
    mine_web_frame_wire wire{};
    std::array<int,4> planes{-1,-1,-1,-1};
    int producerFence=-1;
    unsigned references=1;
    bool drawn=false,presented=false,acknowledged=false,poisoned=false,offscreen=false;
    std::vector<int> consumerFences;
    ~Frame(){for(int fd:planes)if(fd>=0)close(fd);if(producerFence>=0)close(producerFence);for(int fd:consumerFences)close(fd);}
};
struct Registry {
    std::mutex mutex;
    std::condition_variable wake;
    std::unordered_map<int,std::shared_ptr<Session>> sessions;
    std::unordered_map<uint64_t,std::shared_ptr<Frame>> frames;
    std::unordered_map<uint64_t,std::vector<std::shared_ptr<Frame>>> pending;
    uint64_t next=0;
    bool stopping=false;
    std::thread worker;
    Registry()=default;
    ~Registry(){
        {std::lock_guard guard(mutex);stopping=true;for(auto&[fd,session]:sessions)session->disconnect();}
        wake.notify_one();if(worker.joinable())worker.join();
    }
    // Called with mutex held. Creating the waiter is reserved for a real
    // imported frame which needs an ACK or consumer-fence retirement.
    void schedule(){if(!worker.joinable())worker=std::thread([this]{run();});wake.notify_one();}
    void run() {
        std::unique_lock lock(mutex);
        for(;;) {
            if(stopping)return;
            bool waiting=false;
            std::vector<std::pair<std::shared_ptr<Session>,std::pair<uint32_t,uint64_t>>> acknowledgements;
            for(auto at=frames.begin();at!=frames.end();) {
                auto&frame=*at->second;
                for(auto fence=frame.consumerFences.begin();fence!=frame.consumerFences.end();) {
                    pollfd descriptor{*fence,POLLIN,0};int ready=poll(&descriptor,1,0);
                    if(ready>0&&(descriptor.revents&POLLIN)){close(*fence);fence=frame.consumerFences.erase(fence);}
                    else {waiting=true;++fence;}
                }
                if(frame.offscreen&&frame.consumerFences.empty())frame.presented=true;
                if(!frame.references&&!frame.drawn)frame.presented=true; // discarded before any GPU use
                if(!frame.session->alive&&!frame.references&&frame.consumerFences.empty()) {at=frames.erase(at);continue;}
                if(frame.presented&&!frame.acknowledged) {
                    acknowledgements.push_back({frame.session,{framePresented,frame.wire.serial}});
                    frame.acknowledged=true;
                }
                if(!frame.references&&frame.acknowledged&&frame.consumerFences.empty()&&!frame.poisoned) {
                    acknowledgements.push_back({frame.session,{frameReleased,frame.wire.serial}});
                    at=frames.erase(at);
                }else ++at;
            }
            if(!acknowledgements.empty()) {
                lock.unlock();
                for(auto &[session,event]:acknowledgements) {
                    mine_web_session_packet packet{event.first,0,0,sizeof(uint64_t)};
                    session->write(&packet,&event.second);
                }
                lock.lock();continue;
            }
            if(waiting)wake.wait_for(lock,std::chrono::milliseconds(5));
            else wake.wait(lock);
        }
    }
};
Registry& registry(){static Registry value;return value;}
std::shared_ptr<Session> sessionFor(int fd) {
    auto&r=registry();std::lock_guard guard(r.mutex);auto at=r.sessions.find(fd);
    return at==r.sessions.end()?nullptr:at->second;
}
int receive(int fd,mine_web_frame *out) {
    if(!out)return -1;
    *out={};
    auto session=sessionFor(fd);if(!session)return -1;
    auto frame=std::make_shared<Frame>();frame->session=session;
    std::vector<int> descriptors;
    size_t offset=0;bool valid=true;
    while(offset<sizeof(frame->wire)) {
        alignas(cmsghdr)char control[CMSG_SPACE(5*sizeof(int))]{};
        iovec vector{reinterpret_cast<char *>(&frame->wire)+offset,sizeof(frame->wire)-offset};
        msghdr message{};message.msg_iov=&vector;message.msg_iovlen=1;message.msg_control=control;message.msg_controllen=sizeof(control);
        ssize_t count=recvmsg(fd,&message,MSG_CMSG_CLOEXEC);
        if(count<0&&errno==EINTR)continue;
        if(count<=0){valid=false;break;}
        for(cmsghdr *item=CMSG_FIRSTHDR(&message);item;item=CMSG_NXTHDR(&message,item))
            if(item->cmsg_level==SOL_SOCKET&&item->cmsg_type==SCM_RIGHTS) {
                size_t size=(item->cmsg_len-CMSG_LEN(0))/sizeof(int);
                const auto *fds=reinterpret_cast<const int *>(CMSG_DATA(item));
                descriptors.insert(descriptors.end(),fds,fds+size);
            }
        if(message.msg_flags&MSG_CTRUNC){valid=false;break;}
        offset+=size_t(count);
    }
    const auto &wire=frame->wire;
    valid=valid&&wire.magic==MINE_WEB_FRAME_MAGIC&&wire.struct_size==sizeof(wire)&&wire.serial&&
        wire.planes>=1&&wire.planes<=4&&wire.flags==MINE_WEB_FRAME_HAS_FENCE&&!wire.reserved&&
        descriptors.size()==wire.planes+1&&wire.width&&wire.height&&wire.css_width&&wire.css_height&&
        wire.width<=MINE_WEB_MAX_SIDE&&wire.height<=MINE_WEB_MAX_SIDE&&
        uint64_t(wire.width)*wire.height<=MINE_WEB_MAX_PIXELS;
    if(!valid){for(int descriptor:descriptors)close(descriptor);return -1;}
    for(uint32_t i=0;i<wire.planes;++i)frame->planes[i]=descriptors[i];
    frame->producerFence=descriptors.back();
    auto&r=registry();std::lock_guard guard(r.mutex);while(!++r.next||r.frames.contains(r.next)){}
    const auto token=r.next;r.frames.emplace(token,frame);
    *out={token,wire.width,wire.height,wire.css_width,wire.css_height};return 0;
}
int retain(uint64_t token) {
    auto&r=registry();std::lock_guard guard(r.mutex);auto at=r.frames.find(token);
    if(at==r.frames.end()||!at->second->references||at->second->references==UINT32_MAX)return -1;
    ++at->second->references;return 0;
}
void release(uint64_t token) {
    auto&r=registry();std::lock_guard guard(r.mutex);auto at=r.frames.find(token);
    if(at!=r.frames.end()&&at->second->references){if(!--at->second->references)r.schedule();}
}
int draw(const struct mine_web_frame_draw *record) {
    if(!record||record->flip_y>1||record->linear>1)return -1;
    auto&r=registry();std::shared_ptr<Frame>frame;
    {std::lock_guard guard(r.mutex);auto at=r.frames.find(record->token);if(at==r.frames.end()||!at->second->references||at->second->poisoned)return -1;frame=at->second;}
    mine_gfx_dmabuf image{};image.struct_size=sizeof(image);image.width=frame->wire.width;image.height=frame->wire.height;
    image.fourcc=frame->wire.fourcc;image.plane_count=frame->wire.planes;image.modifier=frame->wire.modifier;
    for(int&fd:image.fds)fd=-1;image.sync_fd=-1;
    bool valid=true;
    for(uint32_t i=0;i<image.plane_count;++i){image.fds[i]=fcntl(frame->planes[i],F_DUPFD_CLOEXEC,3);image.offsets[i]=frame->wire.offsets[i];image.strides[i]=frame->wire.strides[i];valid=valid&&image.fds[i]>=0;}
    image.sync_fd=fcntl(frame->producerFence,F_DUPFD_CLOEXEC,3);valid=valid&&image.sync_fd>=0;
    if(!valid){for(int fd:image.fds)if(fd>=0)close(fd);if(image.sync_fd>=0)close(image.sync_fd);return -1;}
    mine_gfx_interop_info identity{sizeof(identity),1,frame->wire.render_major,frame->wire.render_minor};
    int fence=-1;char diagnostic[512]{};
    int result=ui_gpu_draw_dmabuf(record->renderer,&record->state,&image,&identity,&record->source,&record->destination,
        1,record->flip_y,record->linear,MINE_UI_IMAGE_DISPLAY_ENCODED,&fence,diagnostic,sizeof(diagnostic));
    {
        std::lock_guard guard(r.mutex);
        if(fence>=0){
            frame->consumerFences.push_back(fence);frame->drawn=true;
            frame->offscreen=!ui_gpu_has_window(record->renderer);
            if(!frame->offscreen&&!frame->presented){auto &pending=r.pending[record->renderer];
                if(std::find(pending.begin(),pending.end(),frame)==pending.end())pending.push_back(frame);
                pendingPresentations.store(true,std::memory_order_release);}
        }
        else if(fence==-2){frame->poisoned=true;frame->session->disconnect();}
        r.schedule();
    }
    if(result)std::fprintf(stderr,"mine: browser shared image unavailable: %s\n",diagnostic);
    return result;
}
}
void web_frame_session_open(int fd){auto&r=registry();std::lock_guard guard(r.mutex);r.sessions[fd]=std::make_shared<Session>(fd);}
void web_frame_session_close(int fd){auto&r=registry();std::lock_guard guard(r.mutex);auto at=r.sessions.find(fd);if(at!=r.sessions.end()){at->second->disconnect();r.sessions.erase(at);}r.wake.notify_one();}
int web_frame_session_write(int fd,const mine_web_session_packet *packet,const void*body){auto session=sessionFor(fd);return session?session->write(packet,body):-1;}
void web_frame_presented(uint64_t renderer){
    if(!pendingPresentations.load(std::memory_order_acquire))return;
    auto&r=registry();std::lock_guard guard(r.mutex);auto at=r.pending.find(renderer);
    if(at!=r.pending.end()){
        for(auto&frame:at->second){frame->presented=true;r.schedule();}
        r.pending.erase(at);pendingPresentations.store(!r.pending.empty(),std::memory_order_release);
    }
}
void web_frame_renderer_destroyed(uint64_t renderer){web_frame_presented(renderer);}
uintptr_t web_frame_symbol(const char*name){
#define ENTRY(n,fn) if(!std::strcmp(name,"_mine_host_web_frame_" #n))return reinterpret_cast<uintptr_t>(&fn)
    ENTRY(receive,receive);ENTRY(retain,retain);ENTRY(release,release);ENTRY(draw,draw);
#undef ENTRY
    return 0;
}
}
