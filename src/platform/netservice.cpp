// SPDX-License-Identifier: MIT
// Authored against Avahi's public client API. No copied implementation code.
#include "../../sdk/include/mine/netservice_abi.h"
#include <avahi-client/client.h>
#include <avahi-client/lookup.h>
#include <avahi-client/publish.h>
#include <avahi-common/alternative.h>
#include <avahi-common/domain.h>
#include <avahi-common/error.h>
#include <avahi-common/malloc.h>
#include <avahi-common/simple-watch.h>
#include <avahi-common/strlst.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <vector>
#include <cstddef>
#include <unordered_set>
#include <utility>

namespace {
using Clock=std::chrono::steady_clock;
bool domainSearch(uint32_t mode) {
    return mode == MINE_DNSSD_BROWSE_DOMAINS || mode == MINE_DNSSD_REGISTRATION_DOMAINS;
}
AvahiProtocol avahiProtocol(uint32_t p) {
    return p==4 ? AVAHI_PROTO_INET : p==6 ? AVAHI_PROTO_INET6 : AVAHI_PROTO_UNSPEC;
}
uint32_t wireProtocol(AvahiProtocol p) {
    return p==AVAHI_PROTO_INET ? 4 : p==AVAHI_PROTO_INET6 ? 6 : 0;
}
std::string undotted(const char *text) {
    std::string result=text ? text : "";
    if(!result.empty() && result.back()=='.')result.pop_back();
    return result;
}
template<size_t N> bool copy(char (&out)[N],const char *in) {
    if(!in) {out[0]=0;return true;}
    size_t n=std::strlen(in);if(n>=N)return false;
    std::memcpy(out,in,n+1);return true;
}
int publicationError(int error) {
    switch(error) {
    case AVAHI_ERR_COLLISION: return MINE_DNSSD_COLLISION;
    case AVAHI_ERR_INVALID_ARGUMENT:
    case AVAHI_ERR_INVALID_DOMAIN_NAME:
    case AVAHI_ERR_INVALID_PORT:
    case AVAHI_ERR_INVALID_SERVICE_NAME:
    case AVAHI_ERR_INVALID_SERVICE_TYPE: return MINE_DNSSD_BAD_ARGUMENT;
    default: return error;
    }
}
using TXTList = std::unique_ptr<AvahiStringList, decltype(&avahi_string_list_free)>;
bool parseTXT(const void *bytes, uint32_t length, TXTList &out) {
    if(length > sizeof(mine_dnssd_event::txt) || (length && !bytes)) return false;
    AvahiStringList *list = nullptr;
    const bool parsed = !length || avahi_string_list_parse(bytes, length, &list) >= 0;
    out.reset(list);
    return parsed;
}
struct Operation {
    AvahiSimplePoll *poll=nullptr;
    AvahiClient *client=nullptr;
    AvahiServiceBrowser *browser=nullptr;
    AvahiDomainBrowser *domainBrowser=nullptr;
    AvahiRecordBrowser *txtBrowser=nullptr;
    AvahiEntryGroup *publisher=nullptr;
    TXTList publicationTXT{nullptr, avahi_string_list_free};
    TXTList pendingTXT{nullptr, avahi_string_list_free};
    std::mutex txtMutex;
    bool txtChanged=false;
    bool noAutoRename=false, renamePending=false, committed=false;
    uint16_t publicationPort=0;
    std::vector<AvahiServiceResolver *> resolvers;
    std::unordered_set<AvahiServiceResolver *> failedResolvers;
    unsigned expectedResolvers=0,creationFailures=0;
    std::atomic<bool> cancelled{false};
    std::deque<std::vector<uint8_t>> events;
    std::string type,domain,name;
    uint32_t mode=0,protocol=0;
    int32_t interfaceIndex=-1;
    bool started=false,done=false,found=false;
    Clock::time_point deadline=Clock::time_point::max();
    static std::vector<uint8_t> packet(const mine_dnssd_event &event) {
        const auto *bytes=reinterpret_cast<const uint8_t *>(&event);
        return {bytes,bytes+offsetof(mine_dnssd_event,txt)+event.txt_length};
    }
    ~Operation() {
        for(auto *resolver:resolvers)avahi_service_resolver_free(resolver);
        if(browser)avahi_service_browser_free(browser);
        if(domainBrowser)avahi_domain_browser_free(domainBrowser);
        if(txtBrowser)avahi_record_browser_free(txtBrowser);
        if(publisher)avahi_entry_group_free(publisher);
        if(client)avahi_client_free(client);
        if(poll)avahi_simple_poll_free(poll);
    }
    void fail(int error) {
        if(done)return;
        done=true;mine_dnssd_event event{};
        event.kind=MINE_DNSSD_ERROR;event.error=error;events.push_back(packet(event));
    }
    bool identity(mine_dnssd_event &e,int index,AvahiProtocol proto,
                  const char *n,const char *t,const char *d) {
        e.interface_index=index;e.protocol=wireProtocol(proto);
        if(!copy(e.name,n)||!copy(e.type,t)||!copy(e.domain,d)) {fail(MINE_DNSSD_OVERFLOW);return false;}
        return true;
    }
    void enqueue(const mine_dnssd_event &event) {
        if(events.size()>=1024) {events.clear();fail(MINE_DNSSD_OVERFLOW);return;}
        events.push_back(packet(event));
    }
    void browseResult(AvahiIfIndex index, AvahiProtocol proto, AvahiBrowserEvent kind,
                      const char *n, const char *t, const char *d, AvahiLookupResultFlags flags) {
        if(cancelled.load() || done)return;
        if(kind==AVAHI_BROWSER_FAILURE) {fail(avahi_client_errno(client));return;}
        if(kind==AVAHI_BROWSER_CACHE_EXHAUSTED)return;
        mine_dnssd_event e{};
        e.kind=kind==AVAHI_BROWSER_NEW ? MINE_DNSSD_ADD : kind==AVAHI_BROWSER_REMOVE ?
            MINE_DNSSD_REMOVE : MINE_DNSSD_BATCH;
        e.flags=flags;
        if(identity(e,index,proto,n,t,d))enqueue(e);
    }
    static void browse(AvahiServiceBrowser *,AvahiIfIndex index,AvahiProtocol proto,
                       AvahiBrowserEvent kind,const char *n,const char *t,const char *d,
                       AvahiLookupResultFlags flags,void *opaque) {
        static_cast<Operation *>(opaque)->browseResult(index,proto,kind,n,t,d,flags);
    }
    static void browseDomains(AvahiDomainBrowser *, AvahiIfIndex index, AvahiProtocol proto,
                              AvahiBrowserEvent kind, const char *domain,
                              AvahiLookupResultFlags flags, void *opaque) {
        static_cast<Operation *>(opaque)->browseResult(index,proto,kind,nullptr,nullptr,domain,flags);
    }
    static void browseTXT(AvahiRecordBrowser *, AvahiIfIndex index, AvahiProtocol proto,
                          AvahiBrowserEvent kind, const char *, uint16_t, uint16_t,
                          const void *data, size_t size, AvahiLookupResultFlags flags, void *opaque) {
        auto &self = *static_cast<Operation *>(opaque);
        if (self.cancelled.load() || self.done) return;
        if (kind == AVAHI_BROWSER_FAILURE) {
            self.fail(avahi_client_errno(self.client));
            return;
        }
        // The browser removes the previous record when its replacement is
        // announced. Only NEW carries the current TXT record for the delegate.
        if (kind != AVAHI_BROWSER_NEW) return;
        mine_dnssd_event event{};
        event.kind = MINE_DNSSD_TXT_UPDATE;
        if (size > sizeof(event.txt)) {self.fail(MINE_DNSSD_OVERFLOW); return;}
        event.txt_length = uint32_t(size);
        event.flags = flags;
        if (size) std::memcpy(event.txt, data, size);
        if (self.identity(event, index, proto, self.name.c_str(), self.type.c_str(),
                          self.domain.c_str()))
            self.enqueue(event);
    }
    static void resolve(AvahiServiceResolver *resolver,AvahiIfIndex index,AvahiProtocol proto,
                        AvahiResolverEvent kind,const char *n,const char *t,const char *d,
                        const char *host,const AvahiAddress *address,uint16_t port,
                        AvahiStringList *txt,AvahiLookupResultFlags flags,void *opaque) {
        auto &self=*static_cast<Operation *>(opaque);
        if(self.cancelled.load()||self.done)return;
        if(kind==AVAHI_RESOLVER_FAILURE) {
            self.failedResolvers.insert(resolver);
            if(!self.found && self.failedResolvers.size()+self.creationFailures>=self.expectedResolvers)
                self.fail(avahi_client_errno(self.client));
            return;
        }
        mine_dnssd_event e{};e.kind=MINE_DNSSD_RESOLVED;e.flags=flags;e.port=port;
        if(!address||!self.identity(e,index,proto,n,t,d)||!copy(e.host,host)) {
            self.fail(MINE_DNSSD_INVALID);return;
        }
        e.address_family=wireProtocol(address->proto);
        if(e.address_family==4)std::memcpy(e.address,&address->data.ipv4.address,4);
        else if(e.address_family==6)std::memcpy(e.address,address->data.ipv6.address,16);
        else {self.fail(MINE_DNSSD_INVALID);return;}
        size_t length=avahi_string_list_serialize(txt,nullptr,0);
        if(length>sizeof(e.txt)) {self.fail(MINE_DNSSD_OVERFLOW);return;}
        e.txt_length=uint32_t(length);
        if(length && avahi_string_list_serialize(txt,e.txt,sizeof(e.txt))!=length) {
            self.fail(MINE_DNSSD_INVALID);return;
        }
        self.enqueue(e);self.found=true;
    }
    static void publishState(AvahiEntryGroup *group,AvahiEntryGroupState state,void *opaque) {
        auto &self=*static_cast<Operation *>(opaque);
        if(self.cancelled.load() || self.done)return;
        if(state==AVAHI_ENTRY_GROUP_ESTABLISHED) {
            mine_dnssd_event event{};
            event.kind=MINE_DNSSD_PUBLISHED;
            auto *client = avahi_entry_group_get_client(group);
            const char *domain = self.domain.empty() ? avahi_client_get_domain_name(client) : self.domain.c_str();
            if(self.identity(event, self.interfaceIndex, avahiProtocol(self.protocol),
                             self.name.c_str(), self.type.c_str(), domain))
                self.enqueue(event);
        } else if(state==AVAHI_ENTRY_GROUP_COLLISION) {
            self.handleCollision();
        } else if(state==AVAHI_ENTRY_GROUP_FAILURE) {
            self.fail(publicationError(avahi_client_errno(avahi_entry_group_get_client(group))));
        }
    }
    void handleCollision() {
        if(noAutoRename) fail(MINE_DNSSD_COLLISION);
        else renamePending=true;
    }
    void publish(AvahiClient *client) {
        if(!publisher)
            publisher=avahi_entry_group_new(client,publishState,this);
        if(!publisher) {fail(avahi_client_errno(client));return;}
        int result=avahi_entry_group_add_service_strlst(publisher,interfaceIndex,avahiProtocol(protocol),
            AVAHI_PUBLISH_NO_COOKIE,name.c_str(),type.c_str(),domain.empty()?nullptr:domain.c_str(),
            nullptr,publicationPort,publicationTXT.get());
        if(result>=0)result=avahi_entry_group_commit(publisher);
        committed=result>=0;
        if(result==AVAHI_ERR_COLLISION) handleCollision();
        else if(result<0) fail(publicationError(result));
    }
    void updatePublication() {
        TXTList replacement{nullptr, avahi_string_list_free};
        bool changed;
        {
            std::lock_guard lock(txtMutex);
            changed=std::exchange(txtChanged, false);
            replacement=std::move(pendingTXT);
        }
        if(changed) {
            if(committed && !renamePending) {
                int result=avahi_entry_group_update_service_txt_strlst(
                    publisher,interfaceIndex,avahiProtocol(protocol),AVAHI_PUBLISH_NO_COOKIE,
                    name.c_str(),type.c_str(),domain.empty()?nullptr:domain.c_str(),replacement.get());
                if(result<0) {fail(publicationError(result));return;}
            }
            publicationTXT=std::move(replacement);
        }
        if(!renamePending || !started) return;
        renamePending=false;
        std::unique_ptr<char, decltype(&avahi_free)> alternative(
            avahi_alternative_service_name(name.c_str()), avahi_free);
        if(!alternative) {fail(AVAHI_ERR_NO_MEMORY);return;}
        int result=avahi_entry_group_reset(publisher);
        committed=false;
        if(result<0) {fail(publicationError(result));return;}
        name=alternative.get();
        publish(client);
    }
    static void state(AvahiClient *client,AvahiClientState state,void *opaque) {
        auto &self=*static_cast<Operation *>(opaque);self.client=client;
        if(self.cancelled.load()||self.done)return;
        if(state==AVAHI_CLIENT_FAILURE) {self.fail(avahi_client_errno(client));return;}
        if(self.mode==MINE_DNSSD_PUBLISH &&
           (state==AVAHI_CLIENT_S_REGISTERING || state==AVAHI_CLIENT_S_COLLISION)) {
            if(self.publisher) {
                int result=avahi_entry_group_reset(self.publisher);
                if(result<0)self.fail(result);
            }
            self.started=false;
            self.committed=false;
            self.renamePending=false;
            return;
        }
        if(state!=AVAHI_CLIENT_S_RUNNING || self.started)return;
        self.started=true;
        mine_dnssd_event ready{};
        ready.kind=MINE_DNSSD_READY;
        if(domainSearch(self.mode)) {
            const auto mode = self.mode == MINE_DNSSD_BROWSE_DOMAINS
                                  ? AVAHI_DOMAIN_BROWSER_BROWSE : AVAHI_DOMAIN_BROWSER_REGISTER;
            self.domainBrowser=avahi_domain_browser_new(client,self.interfaceIndex,avahiProtocol(self.protocol),
                nullptr,mode,AvahiLookupFlags(0),browseDomains,&self);
            if(!self.domainBrowser) {self.fail(avahi_client_errno(client));return;}
            self.enqueue(ready);
            const char *local = avahi_client_get_domain_name(client);
            if(local && *local)
                self.browseResult(AVAHI_IF_UNSPEC,AVAHI_PROTO_UNSPEC,AVAHI_BROWSER_NEW,
                                  nullptr,nullptr,local,AvahiLookupResultFlags(0));
            return;
        }
        self.enqueue(ready);
        if(self.mode==MINE_DNSSD_PUBLISH) {self.publish(client);return;}
        if (self.mode == MINE_DNSSD_MONITOR_TXT) {
            const char *domain = self.domain.empty() ? avahi_client_get_domain_name(client) : self.domain.c_str();
            char fullName[AVAHI_DOMAIN_NAME_MAX];
            if (!domain || avahi_service_name_join(fullName, sizeof(fullName), self.name.c_str(),
                                                   self.type.c_str(), domain) < 0) {
                self.fail(MINE_DNSSD_BAD_ARGUMENT);
                return;
            }
            self.txtBrowser = avahi_record_browser_new(client, self.interfaceIndex, avahiProtocol(self.protocol),
                fullName, AVAHI_DNS_CLASS_IN, AVAHI_DNS_TYPE_TXT, AvahiLookupFlags(0), browseTXT, &self);
            if (!self.txtBrowser) self.fail(avahi_client_errno(client));
            return;
        }
        if(self.mode==MINE_DNSSD_BROWSE)
            self.browser=avahi_service_browser_new(client,self.interfaceIndex,avahiProtocol(self.protocol),
                self.type.c_str(),self.domain.empty()?nullptr:self.domain.c_str(),AvahiLookupFlags(0),browse,&self);
        else {
            self.expectedResolvers=self.protocol?1:2;
            for(unsigned i=0;i<self.expectedResolvers;i++) {
                AvahiProtocol family=self.protocol?avahiProtocol(self.protocol):i?AVAHI_PROTO_INET6:AVAHI_PROTO_INET;
                auto *resolver=avahi_service_resolver_new(client,self.interfaceIndex,AVAHI_PROTO_UNSPEC,
                    self.name.c_str(),self.type.c_str(),self.domain.empty()?nullptr:self.domain.c_str(),
                    family,AvahiLookupFlags(0),resolve,&self);
                if(resolver)self.resolvers.push_back(resolver);else self.creationFailures++;
            }
        }
        if(!self.browser && self.resolvers.empty())self.fail(avahi_client_errno(client));
    }
};
uintptr_t start(std::unique_ptr<Operation> op) {
    op->poll=avahi_simple_poll_new();
    if(!op->poll)return 0;
    int error=0;
    auto client=avahi_client_new(avahi_simple_poll_get(op->poll),AvahiClientFlags(0),Operation::state,op.get(),&error);
    if(!client)op->fail(error);else op->client=client;
    return reinterpret_cast<uintptr_t>(op.release());
}
}
extern "C" uintptr_t mine_dnssd_open(uint32_t mode,const char *type,const char *domain,
                                    const char *name,int32_t index,uint32_t proto,uint32_t timeout) {
    const bool named = mode == MINE_DNSSD_RESOLVE || mode == MINE_DNSSD_MONITOR_TXT;
    if((mode!=MINE_DNSSD_BROWSE && !named && !domainSearch(mode))||
       (!domainSearch(mode) && (!type||!*type))||
       (named && (!name||!*name))||(proto!=0 && proto!=4 && proto!=6))return 0;
    try {
        auto op=std::make_unique<Operation>();op->mode=mode;op->type=undotted(type);
        op->domain=undotted(domain);op->name=name?name:"";op->interfaceIndex=index;
        op->protocol=proto;
        if(mode==MINE_DNSSD_RESOLVE && timeout)op->deadline=Clock::now()+std::chrono::milliseconds(timeout);
        return start(std::move(op));
    } catch(const std::bad_alloc &) {return 0;}
}
extern "C" uintptr_t mine_dnssd_publish(const char *type,const char *domain,const char *name,
                                       uint16_t port,const void *txt,uint32_t length) {
    return mine_dnssd_publish_with_options(type,domain,name,port,txt,length,MINE_DNSSD_NO_AUTO_RENAME);
}
extern "C" uintptr_t mine_dnssd_publish_with_options(const char *type,const char *domain,const char *name,
                                                    uint16_t port,const void *txt,uint32_t length,uint32_t flags) {
    if(!type || !*type || !name || !*name || (flags & ~MINE_DNSSD_NO_AUTO_RENAME))return 0;
    try {
        auto op=std::make_unique<Operation>();
        op->mode=MINE_DNSSD_PUBLISH;
        op->type=undotted(type);
        op->domain=undotted(domain);
        op->name=name;
        op->publicationPort=port;
        op->noAutoRename=flags & MINE_DNSSD_NO_AUTO_RENAME;
        if(!parseTXT(txt,length,op->publicationTXT))return 0;
        return start(std::move(op));
    } catch(const std::bad_alloc &) {return 0;}
}
extern "C" int mine_dnssd_update_txt(uintptr_t handle,const void *txt,uint32_t length) {
    auto *op=reinterpret_cast<Operation *>(handle);
    if(!op || op->mode!=MINE_DNSSD_PUBLISH || op->cancelled.load())return 0;
    TXTList replacement{nullptr, avahi_string_list_free};
    if(!parseTXT(txt,length,replacement))return 0;
    {
        std::lock_guard lock(op->txtMutex);
        op->pendingTXT=std::move(replacement);
        op->txtChanged=true;
    }
    avahi_simple_poll_wakeup(op->poll);
    return 1;
}
extern "C" int mine_dnssd_next(uintptr_t handle,int timeout,mine_dnssd_event *event) {
    auto *op=reinterpret_cast<Operation *>(handle);if(!op||!event)return -1;
    if(op->cancelled.load(std::memory_order_acquire))return 0;
    if(op->mode==MINE_DNSSD_PUBLISH && !op->done)op->updatePublication();
    if(op->events.empty()&&!op->done) {
        auto left=std::chrono::duration_cast<std::chrono::milliseconds>(op->deadline-Clock::now()).count();
        int wait=std::clamp(timeout,0,1000);
        if(op->mode==MINE_DNSSD_RESOLVE)wait=int(std::min<int64_t>(wait,std::max<int64_t>(0,left)));
        if(avahi_simple_poll_iterate(op->poll,wait)<0)op->fail(MINE_DNSSD_INVALID);
        if(op->mode==MINE_DNSSD_PUBLISH && !op->done && !op->cancelled.load())op->updatePublication();
        if(op->mode==MINE_DNSSD_RESOLVE && !op->done && Clock::now()>=op->deadline) {
            if(!op->found)op->fail(MINE_DNSSD_TIMEOUT);
            else {mine_dnssd_event end{};end.kind=MINE_DNSSD_FINISHED;op->enqueue(end);op->done=true;}
        }
    }
    if(op->cancelled.load(std::memory_order_acquire))return 0;
    if(op->events.empty())return op->done?2:0;
    const auto &packet=op->events.front();std::memcpy(event,packet.data(),packet.size());op->events.pop_front();return 1;
}
extern "C" void mine_dnssd_cancel(uintptr_t handle) {
    auto *op=reinterpret_cast<Operation *>(handle);if(!op)return;
    op->cancelled.store(true,std::memory_order_release);avahi_simple_poll_wakeup(op->poll);
}
extern "C" void mine_dnssd_close(uintptr_t handle) {delete reinterpret_cast<Operation *>(handle);}

namespace mine {
uintptr_t dnssd_symbol(const std::string &name) {
    if(name=="_mine_host_dnssd_open")return reinterpret_cast<uintptr_t>(&mine_dnssd_open);
    if(name=="_mine_host_dnssd_publish")return reinterpret_cast<uintptr_t>(&mine_dnssd_publish);
    if(name=="_mine_host_dnssd_publish_with_options")return reinterpret_cast<uintptr_t>(&mine_dnssd_publish_with_options);
    if(name=="_mine_host_dnssd_update_txt")return reinterpret_cast<uintptr_t>(&mine_dnssd_update_txt);
    if(name=="_mine_host_dnssd_next")return reinterpret_cast<uintptr_t>(&mine_dnssd_next);
    if(name=="_mine_host_dnssd_cancel")return reinterpret_cast<uintptr_t>(&mine_dnssd_cancel);
    if(name=="_mine_host_dnssd_close")return reinterpret_cast<uintptr_t>(&mine_dnssd_close);
    return 0;
}
}
