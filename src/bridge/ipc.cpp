// SPDX-License-Identifier: MIT
#include "ipc.hpp"
#include "bootstrap_channel.hpp"
#include "../../sdk/include/mach/notify.h"
#include "../../sdk/include/servers/bootstrap.h"
#include "../system/threads.hpp"
#include <atomic>
#include <array>
#include <sys/eventfd.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <mutex>
#include <climits>
#include <cerrno>
#include <algorithm>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <variant>
#include <vector>
namespace mine {
extern thread_local int guest_errno;
int darwin_errno(int);
bool ipc_copy_memory(uintptr_t source, void *destination, size_t size) {
    iovec local{destination, size}, remote{reinterpret_cast<void *>(source), size};
    ssize_t copied;
    do copied = process_vm_readv(getpid(), &local, 1, &remote, 1, 0); while (copied < 0 && errno == EINTR);
    return copied == static_cast<ssize_t>(size);
}
namespace {
void traceMessage(const char *stage, const mach_msg_header_t &header, size_t size) {
    static std::atomic<unsigned> count{0};
    if (!std::getenv("MINE_TRACE_IPC") || count.fetch_add(1) >= 512) return;
    std::fprintf(stderr,
                 "mine: ipc %s pid=%d bits=%#x size=%u actual=%zu id=%#x remote=%#x local=%#x voucher=%#x\n",
                 stage, getpid(), header.msgh_bits, header.msgh_size, size, header.msgh_id,
                 header.msgh_remote_port, header.msgh_local_port, header.msgh_voucher_port);
}
// A watch owns descriptors only, never a Mach right. All operations below use
// the existing namespace mutex, including changes to level readiness.
struct ReceiveWatch {
    int reader=-1, writer=-1;
    bool signaled=false;
    ~ReceiveWatch() { if(writer>=0)::close(writer);if(reader>=0)::close(reader); }
};
using MessageAttachment = std::variant<BootstrapRef, BootstrapDescriptor>;
struct Message {
    Message(const uint8_t *begin,const uint8_t *end) : bytes(begin,end) {}
    std::vector<uint8_t> bytes;
    std::vector<MessageAttachment> attachments;
    size_t oolBytes = 0;
    audit_token_t sender{};
    uint8_t *data(){return bytes.data();}
    const uint8_t *data()const{return bytes.data();}
    size_t size()const{return bytes.size();}
};
struct Port {
    mach_port_urefs_t send_refs = 0, dead_refs = 0;
    mach_port_urefs_t inFlightMoves = 0;
    bool receive=true, is_set=false, send_once=false;
    mach_port_mscount_t make_send_count = 0;
    mach_port_t dead_name_notify = MACH_PORT_NULL;
    mach_port_t no_senders_notify = MACH_PORT_NULL;
    mach_port_t local_once_destination = MACH_PORT_NULL;
    uint32_t queue_limit = MACH_PORT_QLIMIT_DEFAULT;
    mach_port_context_t context = 0;
    mach_port_seqno_t sequence = 0;
    const void *domain=nullptr;
    std::shared_ptr<void> owner;
    std::deque<Message> messages;
    size_t oolBytes = 0;
    BootstrapRef remote, transferListener, transferSender;
    std::vector<BootstrapRef> listeners;
    std::vector<std::weak_ptr<ReceiveWatch>> watches;
    std::shared_ptr<ReceiveWatch> interruptWatch;
    std::unordered_set<mach_port_t> links;
};
std::mutex mutex;
std::condition_variable changed;
std::unordered_map<mach_port_t, Port> ports;
struct ExceptionRegistration {
    mach_port_t port = MACH_PORT_NULL;
    exception_behavior_t behavior = 0;
    thread_state_flavor_t flavor = 0;
};
// Index zero is unused; Mach exception types are one-based. Each non-null
// entry owns one send right in addition to the caller's right.
std::array<ExceptionRegistration, 14> taskExceptionPorts;
std::unordered_multimap<mach_port_t, mach_port_t> localSendOnceNames;
void invalidateSemaphore(Port &port);
mach_port_t next_name = 0x104;
std::unordered_map<int,std::shared_ptr<ReceiveWatch>> receiveWatches;
uint64_t watchWrites=0,watchClears=0,watchDeaths=0;

struct SendWatch {
    int fd;
    bool terminal;
};
std::unordered_multimap<mach_port_t, SendWatch> sendWatches;
std::atomic<size_t> externalWatchCount{0};

// Called with the namespace lock. A watch does not retain a send or receive right.
void finishSendWatches(mach_port_t name, SendRightEvent event) {
    auto [first, last] = sendWatches.equal_range(name);
    for (auto it = first; it != last; ++it) {
        auto &watch = it->second;
        if (watch.terminal) continue;
        uint64_t value = static_cast<uint64_t>(event);
        ssize_t rc;
        do { rc = ::write(watch.fd, &value, sizeof(value)); } while (rc < 0 && errno == EINTR);
        if (rc == sizeof(value)) watch.terminal = true;
    }
}

int attachSendWatch(mach_port_t name, bool already_dead) {
    int fd = ::eventfd(already_dead ? static_cast<unsigned>(SendRightEvent::dead) : 0,
                       EFD_NONBLOCK | EFD_CLOEXEC);
    if (fd < 0) { guest_errno = darwin_errno(errno); return -1; }
    try {
        sendWatches.emplace(name, SendWatch{fd, already_dead});
    } catch (const std::bad_alloc &) {
        ::close(fd); guest_errno = 12; return -1;
    }
    if (!ipc_name(name)) externalWatchCount.fetch_add(1, std::memory_order_relaxed);
    return fd;
}

int openSendWatch(uintptr_t handle) {
    if (handle > UINT32_MAX) { guest_errno = 22; return -1; }
    mach_port_t name = static_cast<mach_port_t>(handle);
    if (!ipc_name(name)) return thread_open_send_watch(name);
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end() || (!it->second.send_refs && !it->second.dead_refs)) {
        guest_errno = 2; return -1;
    }
    return attachSendWatch(name, it->second.dead_refs != 0);
}

int closeSendWatch(mach_port_t name, int fd) {
    std::lock_guard lock(mutex);
    auto [first, last] = sendWatches.equal_range(name);
    for (auto it = first; it != last; ++it) {
        if (it->second.fd == fd) {
            sendWatches.erase(it);
            if (!ipc_name(name)) externalWatchCount.fetch_sub(1, std::memory_order_relaxed);
            return ::close(fd);
        }
    }
    guest_errno = 9;
    return -1;
}
mach_port_t readyPort(mach_port_t name, const Port &port) {
    if (port.receive)
        return port.messages.empty() ? MACH_PORT_NULL : name;
    if (port.is_set)
        for (auto member : port.links)
            if (!ports.at(member).messages.empty())
                return member;
    return MACH_PORT_NULL;
}
void updateReceiveWatches(mach_port_t name, Port &port, bool dead = false) {
    auto &watches=port.watches;
    if (watches.empty()) return;
    bool ready = !dead && readyPort(name, port);
    if (std::getenv("MINE_TRACE_IPC"))
        std::fprintf(stderr, "mine: ipc watch-update pid=%d name=%#x watches=%zu ready=%d dead=%d queued=%zu set=%d links=%zu\n",
                     getpid(), name, watches.size(), ready, dead, port.messages.size(), port.is_set, port.links.size());
    for(auto it=watches.begin();it!=watches.end();) {
        auto watch=it->lock();
        if(!watch) { it=watches.erase(it);continue; }
        ++it;
        if(dead) {
            if(watch->writer>=0) { ::close(watch->writer);watch->writer=-1;++watchDeaths; }
        } else if(ready && !watch->signaled && watch->writer>=0) {
            const char byte=1;ssize_t rc;
            do { rc=::write(watch->writer,&byte,1); }while(rc<0 && errno==EINTR);
            if (std::getenv("MINE_TRACE_IPC"))
                std::fprintf(stderr, "mine: ipc watch-write pid=%d name=%#x reader=%d writer=%d rc=%zd errno=%d\n",
                             getpid(), name, watch->reader, watch->writer, rc, errno);
            // The pipe carries at most one byte, with a live reader owned by this watch.
            if(rc==1) {watch->signaled=true;++watchWrites;}
        } else if(!ready && watch->signaled) {
            char byte;ssize_t rc;
            do {rc=::read(watch->reader,&byte,1);}while(rc<0 && errno==EINTR);
            if(rc==1) {watch->signaled=false;++watchClears;}
        }
    }
}
void updateMemberWatches(mach_port_t name, Port &port) {
    updateReceiveWatches(name, port);
    for (auto set : port.links)
        updateReceiveWatches(set, ports.at(set));
}

constexpr size_t kernelQueueLimit = 65534;

// The receiver and any member set use the same queue/readiness path as mach_msg.
// These messages already have the receiving header, and are sent by the kernel.
void queueNotification(mach_port_t destination, mach_msg_id_t id, natural_t argument = 0) {
    if (!destination) return;
    auto it = ports.find(destination);
    if (it == ports.end() || !it->second.receive || it->second.messages.size() >= kernelQueueLimit)
        return;
    constexpr auto payloadSize = offsetof(mach_dead_name_notification_t, trailer);
    static_assert(payloadSize == offsetof(mach_no_senders_notification_t, trailer));
    const size_t size = id == MACH_NOTIFY_SEND_ONCE ? sizeof(mach_msg_header_t) : payloadSize;
    const mach_dead_name_notification_t notification{
        {MACH_MSGH_BITS(0, MACH_MSG_TYPE_MOVE_SEND_ONCE), static_cast<mach_msg_size_t>(size),
         MACH_PORT_NULL, destination, MACH_PORT_NULL, id},
        {0, 0, 0, 0, NDR_INT_LITTLE_ENDIAN, NDR_CHAR_ASCII, NDR_FLOAT_IEEE, 0}, argument, {}};
    const auto *bytes = reinterpret_cast<const uint8_t *>(&notification);
    try {
        it->second.messages.emplace_back(bytes, bytes + size);
    } catch (const std::bad_alloc &) {
        return;
    }
    updateMemberWatches(destination, it->second);
    changed.notify_all();
}

void notifyDeadName(mach_port_t name, Port &port) {
    const auto notify = std::exchange(port.dead_name_notify, MACH_PORT_NULL);
    if (!notify) return;
    if (port.dead_refs != UINT32_MAX) ++port.dead_refs;
    queueNotification(notify, MACH_NOTIFY_DEAD_NAME, name);
}

void notifyNoSenders(mach_port_t name, Port &port) {
    const auto destination = std::exchange(port.no_senders_notify, MACH_PORT_NULL);
    if (std::getenv("MINE_TRACE_IPC"))
        std::fprintf(stderr,
                     "mine: ipc no-senders pid=%d name=%#x destination=%#x send_refs=%u make_send_count=%u\n",
                     getpid(), name, destination, port.send_refs, port.make_send_count);
    queueNotification(destination, MACH_NOTIFY_NO_SENDERS, port.make_send_count);
}

// A registered notification owns a send-once capability. Only materialize a
// name when it is copied back out to the task or explicitly extracted.
kern_return_t makeLocalSendOnce(mach_port_t destination, mach_port_t *out) {
    if (!next_name) return KERN_NO_SPACE;
    try {
        auto [alias, inserted] = ports.try_emplace(next_name);
        if (!inserted) return KERN_NO_SPACE;
        alias->second.receive = false;
        alias->second.send_once = true;
        alias->second.send_refs = 1;
        alias->second.local_once_destination = destination;
        try {
            localSendOnceNames.emplace(destination, next_name);
        } catch (const std::bad_alloc &) {
            ports.erase(alias);
            throw;
        }
    } catch (const std::bad_alloc &) {
        return KERN_RESOURCE_SHORTAGE;
    }
    *out = next_name;
    next_name += 2;
    return KERN_SUCCESS;
}

void removeLocalSendOnce(mach_port_t name, const Port &port, bool unused) {
    auto [first, last] = localSendOnceNames.equal_range(port.local_once_destination);
    for (auto it = first; it != last; ++it) {
        if (it->second == name) {
            localSendOnceNames.erase(it);
            break;
        }
    }
    if (unused) queueNotification(port.local_once_destination, MACH_NOTIFY_SEND_ONCE);
    queueNotification(port.dead_name_notify, MACH_NOTIFY_PORT_DELETED, name);
    finishSendWatches(name, SendRightEvent::deleted);
    ports.erase(name);
    changed.notify_all();
}

void notifyReceiveDeath(mach_port_t name, Port &port) {
    if (port.no_senders_notify)
        queueNotification(std::exchange(port.no_senders_notify, MACH_PORT_NULL), MACH_NOTIFY_SEND_ONCE);
    auto [first, last] = localSendOnceNames.equal_range(name);
    for (auto it = first; it != last; ++it) {
        const auto alias = it->second;
        auto &right = ports.at(alias);
        right.local_once_destination = MACH_PORT_NULL;
        right.send_once = false;
        right.send_refs = 0;
        right.dead_refs = 1;
        notifyDeadName(alias, right);
        finishSendWatches(alias, SendRightEvent::dead);
    }
    localSendOnceNames.erase(first, last);
}

kern_return_t requestNotification(task_t task, mach_port_t name, mach_msg_id_t id,
                                  mach_port_mscount_t sync, mach_port_t notify,
                                  mach_msg_type_name_t disposition, mach_port_t *previous) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!MACH_PORT_VALID(name) || !previous) return KERN_INVALID_ARGUMENT;
    if (notify == MACH_PORT_DEAD) return KERN_INVALID_CAPABILITY;
    if (id == MACH_NOTIFY_PORT_DESTROYED || id == MACH_NOTIFY_SEND_POSSIBLE) return KERN_NOT_SUPPORTED;
    if (id != MACH_NOTIFY_DEAD_NAME && id != MACH_NOTIFY_NO_SENDERS) return KERN_INVALID_VALUE;
    if (notify && disposition != MACH_MSG_TYPE_MAKE_SEND_ONCE && disposition != MACH_MSG_TYPE_MOVE_SEND_ONCE)
        return KERN_INVALID_VALUE;

    std::lock_guard lock(mutex);
    auto watched = ports.find(name);
    if (watched == ports.end()) return KERN_INVALID_NAME;
    auto &port = watched->second;
    if (std::getenv("MINE_TRACE_IPC"))
        std::fprintf(stderr,
                     "mine: ipc request-notify pid=%d name=%#x id=%#x sync=%u notify=%#x disposition=%u send_refs=%u make_send_count=%u previous=%#x\n",
                     getpid(), name, id, sync, notify, disposition, port.send_refs,
                     port.make_send_count,
                     id == MACH_NOTIFY_DEAD_NAME ? port.dead_name_notify : port.no_senders_notify);
    if (id == MACH_NOTIFY_DEAD_NAME && !notify && !port.dead_name_notify) {
        *previous = MACH_PORT_NULL;
        return KERN_SUCCESS;
    }
    if (port.remote || port.domain) return KERN_NOT_SUPPORTED;
    if (id == MACH_NOTIFY_NO_SENDERS ? !port.receive : port.is_set) return KERN_INVALID_RIGHT;
    if (port.dead_refs && (!sync || !notify)) return KERN_INVALID_ARGUMENT;
    if (port.dead_refs == UINT32_MAX) return KERN_UREFS_OVERFLOW;

    mach_port_t destination = MACH_PORT_NULL;
    if (notify) {
        auto right = ports.find(notify);
        if (right == ports.end()) return KERN_INVALID_NAME;
        if (right->second.dead_refs) return KERN_INVALID_CAPABILITY;
        if (disposition == MACH_MSG_TYPE_MAKE_SEND_ONCE) {
            if (!right->second.receive) return KERN_INVALID_RIGHT;
            destination = notify;
        } else {
            destination = right->second.local_once_destination;
            if (!destination || name == notify) return KERN_INVALID_RIGHT;
        }
    }

    auto &slot = id == MACH_NOTIFY_DEAD_NAME ? port.dead_name_notify : port.no_senders_notify;
    mach_port_t old = MACH_PORT_NULL;
    if (slot) {
        auto recipient = ports.find(slot);
        if (recipient == ports.end() || !recipient->second.receive) {
            old = MACH_PORT_DEAD;
        } else if (auto result = makeLocalSendOnce(slot, &old); result != KERN_SUCCESS) {
            return result;
        }
    }
    if (notify && disposition == MACH_MSG_TYPE_MOVE_SEND_ONCE)
        removeLocalSendOnce(notify, ports.at(notify), false);

    slot = destination;
    *previous = old;
    if (id == MACH_NOTIFY_DEAD_NAME && port.dead_refs)
        notifyDeadName(name, port);
    if (id == MACH_NOTIFY_NO_SENDERS && destination && !port.send_refs && port.listeners.empty() &&
        sync <= port.make_send_count)
        notifyNoSenders(name, port);
    return KERN_SUCCESS;
}

void unlinkPort(mach_port_t name, Port &port) {
    for (auto peer : port.links) {
        auto &other = ports.at(peer);
        other.links.erase(name);
        if (other.is_set)
            updateReceiveWatches(peer, other);
    }
    port.links.clear();
}
int validateReceiveWatch(uintptr_t handle) {
    std::lock_guard lock(mutex);
    if(handle>UINT32_MAX || !ports.contains(mach_port_t(handle))) {guest_errno=2;return -1;}
    const auto &port=ports.at(mach_port_t(handle));
    if(!port.receive || port.domain) {guest_errno=45;return -1;}
    return 0;
}
std::shared_ptr<ReceiveWatch> newReceiveWatch(mach_port_t name, Port &port) {
    auto watch = std::make_shared<ReceiveWatch>();
    int pair[2];
    if (::pipe2(pair, O_CLOEXEC | O_NONBLOCK) < 0) return {};
    watch->reader = pair[0];
    watch->writer = pair[1];
    port.watches.push_back(watch);
    updateReceiveWatches(name, port);
    return watch;
}
int openReceiveWatch(uint32_t name, bool allowSet = false) {
    std::lock_guard lock(mutex);
    auto it=ports.find(name);
    if(it==ports.end()) {errno=ENOENT;guest_errno=2;return -1;}
    if ((!it->second.receive && !(allowSet && it->second.is_set)) || it->second.domain) {
        errno = ENOTSUP;
        guest_errno = 45;
        return -1;
    }
    try {
        auto watch = newReceiveWatch(name, it->second);
        if (!watch) { guest_errno = darwin_errno(errno); return -1; }
        if (std::getenv("MINE_TRACE_IPC"))
            std::fprintf(stderr, "mine: ipc watch-open pid=%d name=%#x fd=%d signaled=%d links=%zu\n",
                         getpid(), name, watch->reader, watch->signaled, it->second.links.size());
        int fd = watch->reader;
        receiveWatches.emplace(fd, std::move(watch));
        return fd;
    } catch(const std::bad_alloc &) {errno=ENOMEM;guest_errno=12;return -1;}
}
int closeReceiveWatch(int descriptor) {
    std::lock_guard lock(mutex);
    if(!receiveWatches.erase(descriptor)) {guest_errno=9;return -1;}
    return 0;
}
int receiveWatchStats(uint64_t *output) {
    if(!output) {guest_errno=14;return -1;}
    std::lock_guard lock(mutex);
    output[0]=receiveWatches.size();output[1]=watchWrites;output[2]=watchClears;output[3]=watchDeaths;
    return 0;
}

kern_return_t allocatePort(mach_port_right_t right, mach_port_urefs_t sendRefs,
                           uint32_t queueLimit, mach_port_context_t context, mach_port_t *out) {
    std::lock_guard lock(mutex);
    if (!next_name)
        return KERN_NO_SPACE;
    try {
        auto &port = ports.try_emplace(next_name).first->second;
        port.send_refs = sendRefs;
        port.make_send_count = sendRefs;
        port.queue_limit = queueLimit;
        port.context = context;
        port.receive = right == MACH_PORT_RIGHT_RECEIVE;
        port.is_set = right == MACH_PORT_RIGHT_PORT_SET;
        if (right == MACH_PORT_RIGHT_DEAD_NAME) {
            port.dead_refs = 1;
        }
    } catch (const std::bad_alloc &) {
        return KERN_RESOURCE_SHORTAGE;
    }
    *out = next_name;
    next_name += 2;
    return KERN_SUCCESS;
}
kern_return_t allocate(task_t task, mach_port_right_t right, mach_port_t *out) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!out) return KERN_INVALID_ARGUMENT;
    if (right != MACH_PORT_RIGHT_RECEIVE && right != MACH_PORT_RIGHT_DEAD_NAME &&
        right != MACH_PORT_RIGHT_PORT_SET)
        return KERN_NOT_SUPPORTED;
    return allocatePort(right, 0, MACH_PORT_QLIMIT_DEFAULT, 0, out);
}
kern_return_t changeMembership(task_t task, mach_port_t name, mach_port_t set, bool add) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!MACH_PORT_VALID(name) || !MACH_PORT_VALID(set)) return KERN_INVALID_RIGHT;
    std::lock_guard lock(mutex);
    auto port = ports.find(name), group = ports.find(set);
    if (port == ports.end() || group == ports.end()) return KERN_INVALID_NAME;
    if (!port->second.receive || !group->second.is_set) return KERN_INVALID_RIGHT;
    if (add) {
        try {
            if (!group->second.links.insert(name).second) return KERN_ALREADY_IN_SET;
            try {
                port->second.links.insert(set);
            } catch (const std::bad_alloc &) {
                group->second.links.erase(name);
                throw;
            }
        } catch (const std::bad_alloc &) { return KERN_RESOURCE_SHORTAGE; }
    } else {
        if (!group->second.links.erase(name)) return KERN_NOT_IN_SET;
        port->second.links.erase(set);
    }
    if (std::getenv("MINE_TRACE_IPC"))
        std::fprintf(stderr, "mine: ipc watch-member pid=%d name=%#x set=%#x add=%d links=%zu watches=%zu\n",
                     getpid(), name, set, add, group->second.links.size(), group->second.watches.size());
    updateReceiveWatches(set, group->second);
    changed.notify_all();
    return KERN_SUCCESS;
}
kern_return_t insertMember(task_t task, mach_port_t name, mach_port_t set) {
    return changeMembership(task, name, set, true);
}
kern_return_t extractMember(task_t task, mach_port_t name, mach_port_t set) {
    return changeMembership(task, name, set, false);
}
kern_return_t peekPort(task_t task, mach_port_t name, mach_msg_trailer_type_t trailerType,
                       mach_port_seqno_t *sequence, mach_msg_size_t *size, mach_msg_id_t *id,
                       mach_msg_trailer_info_t trailer, mach_msg_type_number_t *trailerSize) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!sequence || !size || !id || !trailer || !trailerSize) return KERN_INVALID_ARGUMENT;
    if (trailerType || *trailerSize < sizeof(mach_msg_trailer_t)) return KERN_INVALID_VALUE;
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end()) return KERN_INVALID_NAME;
    if (!it->second.receive) return KERN_INVALID_RIGHT;
    const auto &port = it->second;
    mach_port_seqno_t offset = *sequence ? *sequence - port.sequence : 0;
    if (offset >= port.messages.size()) return KERN_FAILURE;
    mach_msg_header_t header{};
    std::memcpy(&header, port.messages[offset].data(), sizeof(header));
    *sequence = port.sequence + offset;
    *size = header.msgh_size;
    *id = header.msgh_id;
    mach_msg_trailer_t base{0, sizeof(base)};
    std::memcpy(trailer, &base, sizeof(base));
    *trailerSize = sizeof(base);
    return KERN_SUCCESS;
}
kern_return_t construct(task_t task, const mach_port_options_t *options, mach_port_context_t context,
                        mach_port_t *out) {
    static_assert(sizeof(mach_port_options_t) == 24 && offsetof(mach_port_options_t, reserved) == 8);
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!options || !out) return KERN_INVALID_ARGUMENT;
    constexpr uint32_t supported = MPO_QLIMIT | MPO_INSERT_SEND_RIGHT;
    if (options->flags & ~supported) return KERN_NOT_SUPPORTED;
    uint32_t limit = options->flags & MPO_QLIMIT ? options->mpl.mpl_qlimit : MACH_PORT_QLIMIT_DEFAULT;
    if (limit > MACH_PORT_QLIMIT_MAX) return KERN_INVALID_VALUE;
    return allocatePort(MACH_PORT_RIGHT_RECEIVE, bool(options->flags & MPO_INSERT_SEND_RIGHT),
                        limit, context, out);
}
kern_return_t getContext(task_t task, mach_port_t name, mach_port_context_t *out) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!out) return KERN_INVALID_ARGUMENT;
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end()) return KERN_INVALID_NAME;
    if (!it->second.receive) return KERN_INVALID_RIGHT;
    *out = it->second.context;
    return KERN_SUCCESS;
}
kern_return_t setContext(task_t task, mach_port_t name, mach_port_context_t context) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end()) return KERN_INVALID_NAME;
    if (!it->second.receive) return KERN_INVALID_RIGHT;
    it->second.context = context;
    return KERN_SUCCESS;
}
kern_return_t insert(task_t task, mach_port_t name, mach_port_t source, unsigned disposition) {
    if (task != current_task_port)
        return KERN_INVALID_TASK;
    if (!MACH_PORT_VALID(name))
        return KERN_INVALID_VALUE;
    std::lock_guard lock(mutex);
    auto it = ports.find(source);
    if (it == ports.end())
        return KERN_INVALID_RIGHT;
    if (disposition != MACH_MSG_TYPE_MAKE_SEND && disposition != MACH_MSG_TYPE_COPY_SEND)
        return KERN_NOT_SUPPORTED;
    auto &refs = it->second.send_refs;
    if(disposition==MACH_MSG_TYPE_MAKE_SEND && !it->second.receive)
        return KERN_INVALID_RIGHT;
    if (disposition == MACH_MSG_TYPE_COPY_SEND && (!refs || it->second.send_once))
        return KERN_INVALID_RIGHT;
    if (name != source)
        return KERN_RIGHT_EXISTS;
    if (refs == UINT32_MAX - it->second.inFlightMoves)
        return KERN_UREFS_OVERFLOW;
    ++refs;
    if (disposition == MACH_MSG_TYPE_MAKE_SEND) ++it->second.make_send_count;
    return KERN_SUCCESS;
}
kern_return_t extractRight(task_t task, mach_port_t name, mach_msg_type_name_t disposition,
                           mach_port_t *out, mach_msg_type_name_t *acquired) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!out || !acquired) return KERN_INVALID_ARGUMENT;
    if (disposition == MACH_MSG_TYPE_MAKE_SEND_ONCE) {
        std::lock_guard lock(mutex);
        auto source = ports.find(name);
        if (source == ports.end()) return KERN_INVALID_NAME;
        if (!source->second.receive) return KERN_INVALID_RIGHT;
        auto result = makeLocalSendOnce(name, out);
        if (result == KERN_SUCCESS) *acquired = MACH_MSG_TYPE_MOVE_SEND_ONCE;
        return result;
    }
    kern_return_t result;
    if (disposition == MACH_MSG_TYPE_MOVE_SEND) {
        mach_port_urefs_t refs = 0;
        result = ipc_refs(name, MACH_PORT_RIGHT_SEND, &refs);
        if (!result && !refs) result = KERN_INVALID_RIGHT;
    } else if (disposition == MACH_MSG_TYPE_MAKE_SEND || disposition == MACH_MSG_TYPE_COPY_SEND) {
        result = insert(task, name, name, disposition);
    } else {
        return KERN_NOT_SUPPORTED;
    }
    if (result) return result;
    *out = name;
    *acquired = MACH_MSG_TYPE_MOVE_SEND;
    return KERN_SUCCESS;
}
kern_return_t destroy(task_t task, mach_port_t name) {
    if (task != current_task_port)
        return KERN_INVALID_TASK;
    if (!ipc_name(name))
        return KERN_NOT_SUPPORTED;
    std::lock_guard lock(mutex);
    auto it=ports.find(name);
    if (it==ports.end())
        return KERN_INVALID_NAME;
    if (it->second.local_once_destination) {
        removeLocalSendOnce(name, it->second, true);
        return KERN_SUCCESS;
    }
    unlinkPort(name, it->second);
    updateReceiveWatches(name, it->second, true);
    auto &port = it->second;
    if (port.receive) {
        port.receive = false;
        bootstrap_stop_port_channel(port.transferListener);
        // Destroying the whole name drops its send reference as well. Removing
        // only the receive right instead converts the send references to dead.
        const auto noSenders = port.send_refs
            ? std::exchange(port.no_senders_notify, MACH_PORT_NULL) : MACH_PORT_NULL;
        notifyReceiveDeath(name, port);
        queueNotification(noSenders, MACH_NOTIFY_NO_SENDERS, port.make_send_count);
    }
    queueNotification(port.dead_name_notify, MACH_NOTIFY_PORT_DELETED, name);
    finishSendWatches(name, SendRightEvent::deleted);
    invalidateSemaphore(it->second);
    ports.erase(it);
    changed.notify_all();
    return KERN_SUCCESS;
}
void retireUserRefs(mach_port_t name, Port &port) {
    finishSendWatches(name, SendRightEvent::deleted);
    if (port.receive) {
        if (port.no_senders_notify) notifyNoSenders(name, port);
    } else {
        queueNotification(port.dead_name_notify, MACH_NOTIFY_PORT_DELETED, name);
        invalidateSemaphore(port);
        ports.erase(name);
    }
    changed.notify_all();
}

kern_return_t changeUserRefs(mach_port_t name, Port &port, mach_port_right_t right, int32_t delta) {
    auto &refs = right == MACH_PORT_RIGHT_DEAD_NAME ? port.dead_refs : port.send_refs;
    if (!refs) return KERN_INVALID_RIGHT;
    int64_t total = static_cast<int64_t>(refs) + delta;
    if (total < 0) return KERN_INVALID_VALUE;
    if (total > UINT32_MAX - port.inFlightMoves) return KERN_UREFS_OVERFLOW;
    refs = static_cast<mach_port_urefs_t>(total);
    if (!refs && !port.inFlightMoves) retireUserRefs(name, port);
    return KERN_SUCCESS;
}
kern_return_t modifyRefs(task_t task, mach_port_t name, mach_port_right_t right,
                         int32_t delta) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (right >= MACH_PORT_RIGHT_NUMBER) return KERN_INVALID_VALUE;
    if (!ipc_name(name)) return thread_modify_send_refs(name, right, delta);
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end()) return KERN_INVALID_NAME;
    auto &port = it->second;
    if (port.local_once_destination) {
        if (right != MACH_PORT_RIGHT_SEND_ONCE) return KERN_INVALID_RIGHT;
        if (!delta) return KERN_SUCCESS;
        if (delta != -1) return KERN_INVALID_VALUE;
        removeLocalSendOnce(name, port, true);
        return KERN_SUCCESS;
    }
    if (port.send_once) {
        if (right != MACH_PORT_RIGHT_SEND_ONCE || !port.send_refs) return KERN_INVALID_RIGHT;
        if (!delta) return KERN_SUCCESS;
        if (delta != -1) return KERN_INVALID_VALUE;
        return changeUserRefs(name, port, MACH_PORT_RIGHT_SEND, -1);
    }
    if (right == MACH_PORT_RIGHT_SEND || right == MACH_PORT_RIGHT_DEAD_NAME)
        return changeUserRefs(name, port, right, delta);
    if (!((right == MACH_PORT_RIGHT_RECEIVE && port.receive) ||
          (right == MACH_PORT_RIGHT_PORT_SET && port.is_set))) return KERN_INVALID_RIGHT;
    if (!delta) return KERN_SUCCESS;
    if (delta != -1) return KERN_INVALID_VALUE;
    unlinkPort(name, port);
    updateReceiveWatches(name, port, true);
    port.interruptWatch.reset();
    if (port.is_set) {
        ports.erase(it);
        changed.notify_all();
        return KERN_SUCCESS;
    }
    port.receive = false;
    bootstrap_stop_port_channel(port.transferListener);
    notifyReceiveDeath(name, port);
    port.listeners.clear();
    port.transferSender.reset();
    port.transferListener.reset();
    port.messages.clear();
    port.oolBytes = 0;
    finishSendWatches(name, SendRightEvent::dead);
    port.dead_refs = port.send_refs;
    port.send_refs = 0;
    if (port.dead_refs) {
        notifyDeadName(name, port);
    } else {
        queueNotification(port.dead_name_notify, MACH_NOTIFY_PORT_DELETED, name);
        ports.erase(it);
    }
    changed.notify_all();
    return KERN_SUCCESS;
}
audit_token_t senderToken(pid_t pid,uid_t uid,gid_t gid) {
    audit_token_t token{};
    token.val[0]=uint32_t(-1); // Linux does not supply a Darwin audit session.
    token.val[1]=uint32_t(uid);token.val[2]=uint32_t(gid);
    token.val[3]=uint32_t(uid);token.val[4]=uint32_t(gid);
    token.val[5]=uint32_t(pid);
    return token;
}
mach_port_t remotePort(BootstrapRef channel,bool once) {
    if(!next_name || !channel)return MACH_PORT_NULL;
    auto &port=ports.try_emplace(next_name).first->second;
    port.receive=false;port.send_once=once;port.send_refs=1;port.remote=std::move(channel);
    mach_port_t number=next_name;next_name+=2;return number;
}
// Descriptor type is the twelfth byte in both Darwin LP64 layouts.
constexpr size_t maxDescriptors = bootstrap_max_rights - 2; // Optional admission and reply sockets.
constexpr size_t descriptorStart = sizeof(mach_msg_base_t);
constexpr size_t descriptorTypeOffset = offsetof(mach_msg_type_descriptor_t, type);
constexpr size_t maxOolMessageBytes = 64 * 1024 * 1024;
constexpr size_t maxOolQueueBytes = 2 * maxOolMessageBytes;
constexpr size_t snapshotAlignment = 16384;
constexpr mach_port_t wireCapability = 1;
constexpr mach_msg_bits_t wireAdmission = 0x40000000U;
constexpr int snapshotSeals = F_SEAL_GROW | F_SEAL_SHRINK | F_SEAL_WRITE | F_SEAL_SEAL;
static_assert(sizeof(mach_msg_port_descriptor_t) == 12);
static_assert(sizeof(mach_msg_ool_descriptor_t) == 16 && sizeof(mach_msg_base_t) == 28);
static_assert(offsetof(mach_msg_port_descriptor_t, type) == descriptorTypeOffset);
static_assert(offsetof(mach_msg_ool_descriptor_t, type) == descriptorTypeOffset);

template<class T> T readDescriptor(const void *data, size_t offset) {
    T descriptor;
    std::memcpy(&descriptor, static_cast<const uint8_t *>(data) + offset, sizeof(descriptor));
    return descriptor;
}

template<class T> void writeDescriptor(void *data, size_t offset, const T &descriptor) {
    std::memcpy(static_cast<uint8_t *>(data) + offset, &descriptor, sizeof(descriptor));
}

struct DescriptorLayout {
    struct Item { size_t offset; uint8_t type; };
    std::array<Item, maxDescriptors> items;
    size_t count = 0;
};

int describeMessage(const void *data, size_t size, DescriptorLayout &layout) {
    if (size < descriptorStart) return MACH_SEND_INVALID_HEADER;
    const auto *bytes = static_cast<const uint8_t *>(data);
    const auto body = readDescriptor<mach_msg_body_t>(data, sizeof(mach_msg_header_t));
    if (body.msgh_descriptor_count > maxDescriptors) return MACH_SEND_INVALID_HEADER;
    layout.count = body.msgh_descriptor_count;
    size_t offset = descriptorStart;
    for (size_t i = 0; i < layout.count; ++i) {
        if (size - offset <= descriptorTypeOffset) return MACH_SEND_INVALID_HEADER;
        const uint8_t type = bytes[offset + descriptorTypeOffset];
        size_t length;
        if (type == MACH_MSG_PORT_DESCRIPTOR) length = sizeof(mach_msg_port_descriptor_t);
        else if (type == MACH_MSG_OOL_DESCRIPTOR) length = sizeof(mach_msg_ool_descriptor_t);
        else return MACH_SEND_INVALID_TYPE;
        if (length > size - offset) return MACH_SEND_INVALID_HEADER;
        layout.items[i] = {offset, type};
        offset += length;
    }
    return MACH_MSG_SUCCESS;
}

bool transferDisposition(unsigned type) {
    return type == MACH_MSG_TYPE_COPY_SEND || type == MACH_MSG_TYPE_MAKE_SEND ||
           type == MACH_MSG_TYPE_MAKE_SEND_ONCE;
}

bool copyOption(unsigned option) {
    return option == MACH_MSG_PHYSICAL_COPY || option == MACH_MSG_VIRTUAL_COPY;
}

size_t paddedSnapshotSize(size_t length) {
    return (length + snapshotAlignment - 1) & ~(snapshotAlignment - 1);
}

bool validateSnapshot(int fd, size_t length) {
    struct stat info{};
    if (fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_size != off_t(paddedSnapshotSize(length)))
        return false;
    const int seals = fcntl(fd, F_GET_SEALS);
    return seals >= 0 && (seals & snapshotSeals) == snapshotSeals;
}

struct OutgoingComplex {
    struct Memory {
        BootstrapDescriptor file;
        std::shared_ptr<const IpcVmDiscard> discard;
        uintptr_t start = 0, end = 0;
    };
    std::vector<uint8_t> wire;
    DescriptorLayout layout;
    std::array<Memory, maxDescriptors> memory;
    size_t oolBytes = 0;
};

int snapshotMemory(OutgoingComplex::Memory &entry, const mach_msg_ool_descriptor_t &descriptor,
                   const IpcGuestMemory *guest) {
    const uintptr_t address = reinterpret_cast<uintptr_t>(descriptor.address);
    const size_t length = descriptor.size;
    if (!address || length - 1 > UINTPTR_MAX - address) return MACH_SEND_INVALID_MEMORY;
    size_t padded = paddedSnapshotSize(length);
    entry.file.value = memfd_create("mine-mach-ool", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (entry.file.value < 0 || ftruncate(entry.file.value, off_t(padded))) return MACH_MSG_VM_KERNEL;
    {
        struct Mapping {
            void *address;
            size_t size;
            ~Mapping() { if (address != MAP_FAILED) munmap(address, size); }
        } mapping{mmap(nullptr, padded, PROT_READ | PROT_WRITE, MAP_SHARED, entry.file.value, 0), padded};
        if (mapping.address == MAP_FAILED) return MACH_MSG_VM_KERNEL;
        bool copied = guest ? guest->copy(guest->context, address, mapping.address, length)
                            : ipc_copy_memory(address, mapping.address, length);
        if (!copied) return MACH_SEND_INVALID_MEMORY;
    }
    if (fcntl(entry.file.value, F_ADD_SEALS, snapshotSeals)) return MACH_MSG_VM_KERNEL;
    return MACH_MSG_SUCCESS;
}

int prepareComplex(OutgoingComplex &out, const void *data, size_t size, size_t inlineCapacity,
                   const IpcGuestMemory *guest) {
    if (size > 65536) return MACH_SEND_TOO_LARGE;
    const auto *bytes = static_cast<const uint8_t *>(data);
    out.wire.assign(bytes, bytes + size);
    if (int error = describeMessage(out.wire.data(), size, out.layout)) return error;
    const size_t pageMask = guest ? snapshotAlignment - 1 : 4095;
    const uintptr_t inlineAddress = reinterpret_cast<uintptr_t>(data);
    for (size_t i = 0; i < out.layout.count; ++i) {
        const auto [offset, type] = out.layout.items[i];
        if (type == MACH_MSG_PORT_DESCRIPTOR) continue;
        auto descriptor = readDescriptor<mach_msg_ool_descriptor_t>(out.wire.data(), offset);
        if (!copyOption(descriptor.copy) || descriptor.deallocate > 1) return MACH_SEND_INVALID_TYPE;
        if (descriptor.size) {
            auto &entry = out.memory[i];
            if (descriptor.size > maxOolMessageBytes - out.oolBytes) return MACH_SEND_TOO_LARGE;
            out.oolBytes += descriptor.size;
            if (descriptor.deallocate) {
                const uintptr_t address = reinterpret_cast<uintptr_t>(descriptor.address);
                if (address > UINTPTR_MAX - descriptor.size - pageMask) return MACH_SEND_INVALID_MEMORY;
                entry.start = address & ~pageMask;
                entry.end = (address + descriptor.size + pageMask) & ~pageMask;
                if (inlineAddress < entry.end && entry.start <= inlineAddress + inlineCapacity - 1)
                    return MACH_SEND_INVALID_MEMORY;
                for (size_t j = 0; j < i; ++j) {
                    const auto &prior = out.memory[j];
                    if (prior.discard && prior.start < entry.end && entry.start < prior.end)
                        return MACH_SEND_INVALID_MEMORY;
                }
                entry.discard = prepare_ipc_vm_discard(entry.start, entry.end);
                if (!entry.discard) return MACH_SEND_INVALID_MEMORY;
            }
            if (int error = snapshotMemory(entry, descriptor, guest)) return error;
        }
        // Own data is represented by a sealed descriptor in the ancillary
        // array. Never put a sender's virtual address on the wire.
        descriptor.address = nullptr;
        descriptor.deallocate = descriptor.pad1 = 0;
        writeDescriptor(out.wire.data(), offset, descriptor);
    }
    return MACH_MSG_SUCCESS;
}

void bootstrapInput(mach_port_t destination, const void *data, size_t size, pid_t pid, uid_t uid,
                    gid_t gid, std::span<BootstrapDescriptor> rights) {
    if (size < sizeof(mach_msg_header_t) || (size & 3)) return;
    mach_msg_header_t header;
    std::memcpy(&header, data, sizeof(header));
    traceMessage("remote-input", header, size);
    const unsigned remote = header.msgh_bits & 31, local = (header.msgh_bits >> 8) & 31;
    const auto complex = header.msgh_bits & MACH_MSGH_BITS_COMPLEX;
    const bool acknowledged = header.msgh_bits & wireAdmission;
    if (header.msgh_size != size || header.msgh_voucher_port ||
        header.msgh_bits & ~(MACH_MSGH_BITS_COMPLEX | wireAdmission | 0x1f1fU) ||
        (remote != MACH_MSG_TYPE_COPY_SEND && remote != MACH_MSG_TYPE_MOVE_SEND &&
         remote != MACH_MSG_TYPE_MOVE_SEND_ONCE) || (local && !transferDisposition(local)))
        return;

    BootstrapRef proxy;
    {
        std::lock_guard lock(mutex);
        auto target = ports.find(destination);
        if (target != ports.end() && !target->second.receive && target->second.remote)
            proxy = target->second.remote;
    }
    if (proxy) {
        std::array<int, bootstrap_max_rights> fds;
        for (size_t i = 0; i < rights.size(); ++i) fds[i] = rights[i].value;
        bootstrap_send(proxy, data, size, std::span(fds).first(rights.size()), -1);
        return;
    }

    int admission = -1;
    if (acknowledged) {
        if (rights.empty()) return;
        int type;
        socklen_t length = sizeof(type);
        admission = rights.front().value;
        if (getsockopt(admission, SOL_SOCKET, SO_TYPE, &type, &length) || type != SOCK_SEQPACKET)
            return;
        rights = rights.subspan(1);
    }
    auto acknowledge = [admission](mach_msg_return_t status) {
        if (admission < 0) return true;
        ssize_t result;
        do result = send(admission, &status, sizeof(status), MSG_NOSIGNAL | MSG_DONTWAIT);
        while (result < 0 && errno == EINTR);
        return result == sizeof(status);
    };

    DescriptorLayout layout;
    if (complex && describeMessage(data, size, layout)) return;
    const auto *bytes = static_cast<const uint8_t *>(data);
    Message incoming(bytes, bytes + size);
    incoming.attachments.reserve(rights.size());
    size_t used = 0;
    auto import = [&]() {
        if (used == rights.size()) return false;
        auto channel = bootstrap_import_channel(rights[used++]);
        if (!channel) return false;
        incoming.attachments.emplace_back(std::move(channel));
        return true;
    };
    if (local && !import()) return;
    for (size_t i = 0; i < layout.count; ++i) {
        const auto [offset, type] = layout.items[i];
        if (type == MACH_MSG_PORT_DESCRIPTOR) {
            const auto descriptor = readDescriptor<mach_msg_port_descriptor_t>(data, offset);
            if ((!transferDisposition(descriptor.disposition) &&
                 descriptor.disposition != MACH_MSG_TYPE_MOVE_RECEIVE) ||
                (descriptor.name != MACH_PORT_NULL && descriptor.name != wireCapability) ||
                (descriptor.name && !import())) return;
        } else {
            const auto descriptor = readDescriptor<mach_msg_ool_descriptor_t>(data, offset);
            if (descriptor.address || descriptor.deallocate || !copyOption(descriptor.copy) ||
                descriptor.size > maxOolMessageBytes - incoming.oolBytes) return;
            if (descriptor.size) {
                if (used == rights.size() || !validateSnapshot(rights[used].value, descriptor.size)) return;
                incoming.oolBytes += descriptor.size;
                incoming.attachments.emplace_back(std::move(rights[used++]));
            }
        }
    }
    if (used != rights.size()) return;

    std::lock_guard lock(mutex);
    auto target = ports.find(destination);
    if (target == ports.end() || !target->second.receive) {
        acknowledge(MACH_SEND_INVALID_DEST);
        return;
    }
    if (target->second.messages.size() >= kernelQueueLimit ||
        incoming.oolBytes > maxOolQueueBytes - target->second.oolBytes) {
        acknowledge(MACH_SEND_NO_BUFFER);
        return;
    }
    header.msgh_remote_port = MACH_PORT_NULL;
    header.msgh_local_port = destination;
    header.msgh_bits = complex | MACH_MSGH_BITS(local == MACH_MSG_TYPE_MAKE_SEND_ONCE ? MACH_MSG_TYPE_MOVE_SEND_ONCE :
                                               local ? MACH_MSG_TYPE_MOVE_SEND : 0,
                                               remote == MACH_MSG_TYPE_MOVE_SEND_ONCE ? MACH_MSG_TYPE_MOVE_SEND_ONCE :
                                               MACH_MSG_TYPE_MOVE_SEND);
    traceMessage("remote-queue", header, size);
    std::memcpy(incoming.data(), &header, sizeof(header));
    incoming.sender = senderToken(pid, uid, gid);
    auto &port = target->second;
    port.messages.push_back(std::move(incoming));
    port.oolBytes += port.messages.back().oolBytes;
    updateMemberWatches(destination, port);
    changed.notify_all();
    if (!acknowledge(MACH_MSG_SUCCESS)) {
        port.oolBytes -= port.messages.back().oolBytes;
        port.messages.pop_back();
        updateMemberWatches(destination, port);
        changed.notify_all();
    }
}

int transferRight(mach_port_t name, unsigned type, BootstrapRef &right) {
    const auto source = ports.find(name);
    if (source == ports.end()) return MACH_SEND_INVALID_RIGHT;
    Port &port = source->second;
    if (type == MACH_MSG_TYPE_MOVE_RECEIVE) {
        // Crashpad transfers a fresh, empty receive right. Keep its existing
        // send channels alive as a proxy and observe the peer in the new owner.
        if (!port.receive || port.is_set || port.remote || !port.messages.empty())
            return MACH_SEND_INVALID_RIGHT;
        BootstrapRef reader, writer;
        if (bootstrap_channel_pair(reader, writer)) return MACH_SEND_NO_BUFFER;
        port.receive = false;
        port.remote = std::move(writer);
        right = std::move(reader);
        return MACH_MSG_SUCCESS;
    }
    if (!transferDisposition(type)) return MACH_SEND_INVALID_RIGHT;
    if (type == MACH_MSG_TYPE_COPY_SEND && (!port.send_refs || port.send_once))
        return MACH_SEND_INVALID_RIGHT;
    if (port.remote) {
        if (type != MACH_MSG_TYPE_COPY_SEND) return MACH_SEND_INVALID_RIGHT;
        right = port.remote;
        return MACH_MSG_SUCCESS;
    }
    if (!port.receive) return MACH_SEND_INVALID_RIGHT;
    if (bootstrap_port_channel(name, bootstrapInput, port.transferListener, port.transferSender))
        return MACH_SEND_NO_BUFFER;
    right = port.transferSender;
    return MACH_MSG_SUCCESS;
}

mach_msg_return_t awaitAdmission(int fd, bool timed, std::chrono::steady_clock::time_point deadline) {
    bool timedOut = false;
    if (timed) {
        pollfd socket{fd, POLLIN, 0};
        int ready;
        do {
            using namespace std::chrono;
            auto remaining = std::max(nanoseconds::zero(), duration_cast<nanoseconds>(deadline - steady_clock::now()));
            auto secondsLeft = duration_cast<seconds>(remaining);
            timespec timeout{secondsLeft.count(), (remaining - secondsLeft).count()};
            ready = ppoll(&socket, 1, &timeout, nullptr);
        } while (ready < 0 && errno == EINTR);
        if (ready <= 0) {
            timedOut = ready == 0;
            // Unix seqpacket shutdown keeps already queued records readable
            // while rejecting future ACK writes. The receiver only publishes
            // the message if writing success was possible under its lock.
            shutdown(fd, SHUT_RD);
        }
    }
    mach_msg_return_t result;
    ssize_t length;
    do length = recv(fd, &result, sizeof(result), timed ? MSG_DONTWAIT : 0);
    while (length < 0 && errno == EINTR);
    if (length == sizeof(result)) return result;
    return timedOut ? MACH_SEND_TIMED_OUT : MACH_SEND_INVALID_DEST;
}

int sendRemote(std::unique_lock<std::mutex> &lock, Port &dest, const mach_msg_header_t &header,
               const void *data, unsigned size, int options, unsigned timeout, OutgoingComplex *prepared) {
    traceMessage("remote-send", header, size);
    if (std::getenv("MINE_TRACE_IPC"))
        std::fprintf(stderr, "mine: ipc destination name=%#x refs=%u once=%d disposition=%u\n",
                     header.msgh_remote_port, dest.send_refs, dest.send_once, header.msgh_bits & 31);
    const unsigned disposition = header.msgh_bits & 31, localType = (header.msgh_bits >> 8) & 31;
    if (header.msgh_bits & ~(MACH_MSGH_BITS_COMPLEX | 0x1f1fU) || header.msgh_voucher_port ||
        size != header.msgh_size)
        return MACH_SEND_INVALID_HEADER;
    if (!dest.send_refs || (dest.send_once ? disposition != MACH_MSG_TYPE_MOVE_SEND_ONCE :
        disposition != MACH_MSG_TYPE_COPY_SEND && disposition != MACH_MSG_TYPE_MOVE_SEND))
        return MACH_SEND_INVALID_RIGHT;
    if (size > 65536) return MACH_SEND_TOO_LARGE;

    std::array<BootstrapRef, bootstrap_max_rights> channels;
    std::array<int, bootstrap_max_rights> fds;
    size_t used = 0;
    BootstrapDescriptor admission, confirmation;
    std::vector<uint8_t> simpleWire;
    auto addRight = [&](mach_port_t name, unsigned type) {
        int error = transferRight(name, type, channels[used]);
        if (std::getenv("MINE_TRACE_IPC"))
            std::fprintf(stderr, "mine: ipc transfer name=%#x type=%u error=%#x\n", name, type, error);
        if (error) return error;
        fds[used] = bootstrap_channel_fd(channels[used]);
        ++used;
        return MACH_MSG_SUCCESS;
    };
    try {
        // A Mach send is complete only after the destination has accepted the
        // message into its queue. Acknowledge simple messages too: callers can
        // observe ordering between this send and their subsequent operations.
        int pair[2];
        if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, pair)) return MACH_MSG_VM_KERNEL;
        admission.value = pair[0];
        confirmation.value = pair[1];
        fds[used++] = admission.value;
        auto wireHeader = header;
        wireHeader.msgh_bits |= wireAdmission;
        if (prepared) {
            writeDescriptor(prepared->wire.data(), 0, wireHeader);
        } else {
            const auto *bytes = static_cast<const uint8_t *>(data);
            simpleWire.assign(bytes, bytes + size);
            writeDescriptor(simpleWire.data(), 0, wireHeader);
            data = simpleWire.data();
        }
        if (header.msgh_local_port || localType) {
            int error = addRight(header.msgh_local_port, localType);
            if (error) return error == MACH_SEND_NO_BUFFER ? error : MACH_SEND_INVALID_REPLY;
        }
        if (prepared) {
            for (size_t i = 0; i < prepared->layout.count; ++i) {
                const auto [offset, type] = prepared->layout.items[i];
                if (type == MACH_MSG_OOL_DESCRIPTOR) {
                    int fd = prepared->memory[i].file.value;
                    if (fd >= 0) fds[used++] = fd;
                    continue;
                }
                auto descriptor = readDescriptor<mach_msg_port_descriptor_t>(prepared->wire.data(), offset);
                if (std::getenv("MINE_TRACE_IPC"))
                    std::fprintf(stderr, "mine: ipc descriptor name=%#x disposition=%u type=%u\n",
                                 descriptor.name, descriptor.disposition, descriptor.type);
                if (!transferDisposition(descriptor.disposition) &&
                    descriptor.disposition != MACH_MSG_TYPE_MOVE_RECEIVE) return MACH_SEND_INVALID_RIGHT;
                if (descriptor.name) {
                    if (int error = addRight(descriptor.name, descriptor.disposition)) return error;
                    descriptor.name = wireCapability;
                }
                descriptor.pad1 = descriptor.pad2 = 0;
                writeDescriptor(prepared->wire.data(), offset, descriptor);
            }
            data = prepared->wire.data();
        }
    } catch (const std::bad_alloc &) {
        return MACH_SEND_NO_BUFFER;
    }

    auto channel = dest.remote;
    const bool move = disposition == MACH_MSG_TYPE_MOVE_SEND || disposition == MACH_MSG_TYPE_MOVE_SEND_ONCE;
    if (move) {
        --dest.send_refs;
        ++dest.inFlightMoves;
    }
    lock.unlock();
    const bool timed = options & MACH_SEND_TIMEOUT;
    const int wait = timed ? int(std::min<unsigned>(timeout, INT_MAX)) : -1;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(wait);
    const int error = bootstrap_send(channel, data, size, std::span(fds).first(used), wait);
    mach_msg_return_t admitted = MACH_MSG_SUCCESS;
    if (!error && confirmation.value >= 0) {
        // Once handed to the kernel only the receiver owns the admission end.
        // Await its queue decision before releasing sender VM or a move right.
        close(admission.release());
        admitted = awaitAdmission(confirmation.value, timed, deadline);
    }
    lock.lock();
    auto it = ports.find(header.msgh_remote_port);
    if (move && it != ports.end()) {
        auto &port = it->second;
        --port.inFlightMoves;
        if (error || admitted) ++port.send_refs;
        else if (!port.send_refs && !port.inFlightMoves) retireUserRefs(it->first, port);
    }
    if (!error) return admitted;
    if (std::getenv("MINE_TRACE_IPC"))
        std::fprintf(stderr, "mine: ipc remote-error pid=%d destination=%#x error=%d admitted=%#x\n",
                     getpid(), header.msgh_remote_port, error, admitted);
    if (error == ETIMEDOUT) return MACH_SEND_TIMED_OUT;
    if (error == ECONNREFUSED || error == ENOENT || error == EPIPE) return MACH_SEND_INVALID_DEST;
    return MACH_SEND_NO_BUFFER;
}

int bootstrapService(unsigned operation,mach_port_t bootstrap,const char *name,mach_port_t *output,mach_port_t provided) {
    if(bootstrap!=0x102)return BOOTSTRAP_NOT_PRIVILEGED;
    if(!name || !*name || strnlen(name,BOOTSTRAP_MAX_NAME_LEN)>=BOOTSTRAP_MAX_NAME_LEN ||
       (operation!=2 && !output))return BOOTSTRAP_INVALID_ARGUMENT;
    try{
        if(operation==1){
            BootstrapRef channel;int error=bootstrap_connect(name,channel);
            if(error)return error==ENOENT || error==ECONNREFUSED ? BOOTSTRAP_UNKNOWN_SERVICE : BOOTSTRAP_NOT_PRIVILEGED;
            std::lock_guard lock(mutex);auto result=remotePort(std::move(channel),false);
            if(!result)return BOOTSTRAP_NO_MEMORY;
            *output=result;return BOOTSTRAP_SUCCESS;
        }
        if(operation!=0 && operation!=2)return BOOTSTRAP_INVALID_ARGUMENT;
        std::lock_guard lock(mutex);
        if(operation==0 && !next_name)return BOOTSTRAP_NO_MEMORY;
        auto &port=operation==0 ? ports.try_emplace(next_name).first->second :
            (ports.contains(provided) ? ports.at(provided) : throw BOOTSTRAP_NOT_PRIVILEGED);
        if(!port.receive || (operation==2 && !port.send_refs))return BOOTSTRAP_NOT_PRIVILEGED;
        const auto id=operation==0 ? next_name : provided;
        int error;
        try {
            port.listeners.reserve(port.listeners.size() + 1);
            BootstrapRef server;
            error = bootstrap_bind(name, id, bootstrapInput, server);
            if (!error) port.listeners.push_back(std::move(server));
        } catch (const std::bad_alloc &) {
            if (operation == 0) ports.erase(id);
            throw;
        }
        if(error){if(operation==0)ports.erase(id);return error==EADDRINUSE ?
            (operation==0 ? BOOTSTRAP_SERVICE_ACTIVE : BOOTSTRAP_NAME_IN_USE) : BOOTSTRAP_NOT_PRIVILEGED;}
        if(operation==0){next_name+=2;*output=id;}
        return BOOTSTRAP_SUCCESS;
    }catch(int code){return code;}catch(const std::bad_alloc &){return BOOTSTRAP_NO_MEMORY;}
}
int send_message(std::unique_lock<std::mutex> &lock, mach_msg_header_t header, const void *data,
                 unsigned size, int options, unsigned timeout, OutgoingComplex *prepared) {
    if (size < sizeof(header) || (size & 3))
        return MACH_SEND_MSG_TOO_SMALL;
    auto remotePort=ports.find(header.msgh_remote_port);
    if(remotePort!=ports.end() && remotePort->second.remote)
        return sendRemote(lock,remotePort->second,header,data,size,options,timeout,prepared);
    if (header.msgh_voucher_port || (header.msgh_bits & ~(MACH_MSGH_BITS_COMPLEX | 0x1f1fU)))
        return MACH_SEND_INVALID_HEADER;
    if (header.msgh_local_port)
        return MACH_SEND_INVALID_REPLY;
    if (prepared) {
        if (header.msgh_size != size) return MACH_SEND_INVALID_HEADER;
        for (size_t i = 0; i < prepared->layout.count; ++i)
            if (prepared->layout.items[i].type == MACH_MSG_PORT_DESCRIPTOR)
                return MACH_SEND_INVALID_TYPE; // Local port descriptor copyin remains separate.
    }
    auto disposition = header.msgh_bits & 31;
    auto onceDestination = remotePort == ports.end() ? MACH_PORT_NULL : remotePort->second.local_once_destination;
    if (disposition != MACH_MSG_TYPE_COPY_SEND && disposition != MACH_MSG_TYPE_MOVE_SEND &&
        disposition != MACH_MSG_TYPE_MAKE_SEND && disposition != MACH_MSG_TYPE_MAKE_SEND_ONCE &&
        disposition != MACH_MSG_TYPE_MOVE_SEND_ONCE)
        return MACH_SEND_INVALID_RIGHT;
    if (bool(onceDestination) != (disposition == MACH_MSG_TYPE_MOVE_SEND_ONCE))
        return MACH_SEND_INVALID_RIGHT;
    const mach_port_t dest = onceDestination ? onceDestination : header.msgh_remote_port;
    const bool once = onceDestination || disposition == MACH_MSG_TYPE_MAKE_SEND_ONCE;
    const bool canSendWithoutRef = once || disposition == MACH_MSG_TYPE_MAKE_SEND;
    auto aliasValid = [&] {
        if (!onceDestination) return true;
        auto alias = ports.find(header.msgh_remote_port);
        return alias != ports.end() && alias->second.local_once_destination == dest;
    };
    auto ready = [&] {
        auto it = ports.find(dest);
        return !aliasValid() || it == ports.end() || !it->second.receive ||
               ((it->second.messages.size() < it->second.queue_limit || once) &&
                (!prepared || prepared->oolBytes <= maxOolQueueBytes - it->second.oolBytes));
    };
    auto it = ports.find(dest);
    if (it == ports.end() || !it->second.receive || (!it->second.send_refs && !canSendWithoutRef))
        return MACH_SEND_INVALID_DEST;
    if (options & MACH_SEND_TIMEOUT) {
        if (!changed.wait_for(lock, std::chrono::milliseconds(timeout), ready))
            return MACH_SEND_TIMED_OUT;
    } else
        changed.wait(lock, ready);
    if (!aliasValid()) return MACH_SEND_INVALID_RIGHT;
    it = ports.find(dest);
    if (it == ports.end() || !it->second.receive || (!it->second.send_refs && !canSendWithoutRef))
        return MACH_SEND_INVALID_DEST;
    if (it->second.messages.size() >= kernelQueueLimit)
        return options & MACH_SEND_TIMEOUT && !timeout ? MACH_SEND_TIMED_OUT : MACH_SEND_NO_BUFFER;
    try {
        if (prepared) {
            const auto *start = prepared->wire.data();
            Message incoming(start, start + size);
            incoming.oolBytes = prepared->oolBytes;
            incoming.attachments.reserve(prepared->layout.count);
            for (auto &entry : prepared->memory)
                if (entry.file.value >= 0) incoming.attachments.emplace_back(std::move(entry.file));
            it->second.messages.push_back(std::move(incoming));
            it->second.oolBytes += prepared->oolBytes;
        } else {
            const auto *start = static_cast<const uint8_t *>(data);
            it->second.messages.emplace_back(start, start + size);
        }
    } catch (const std::bad_alloc &) {
        return MACH_SEND_INVALID_MEMORY;
    }
    it->second.messages.back().sender=senderToken(getpid(),geteuid(),getegid());
    const auto onceName = header.msgh_remote_port;
    header.msgh_local_port = dest;
    header.msgh_remote_port = MACH_PORT_NULL;
    header.msgh_bits = (header.msgh_bits & MACH_MSGH_BITS_COMPLEX) | MACH_MSGH_BITS(0, once ? MACH_MSG_TYPE_MOVE_SEND_ONCE : MACH_MSG_TYPE_MOVE_SEND);
    header.msgh_size = size;
    std::memcpy(it->second.messages.back().data(), &header, sizeof(header));
    updateMemberWatches(dest, it->second);
    if (disposition == MACH_MSG_TYPE_MOVE_SEND && --it->second.send_refs == 0) {
        finishSendWatches(dest, SendRightEvent::deleted);
        if (it->second.no_senders_notify) notifyNoSenders(dest, it->second);
    } else if (disposition == MACH_MSG_TYPE_MAKE_SEND) {
        ++it->second.make_send_count;
        if (!it->second.send_refs && it->second.no_senders_notify) notifyNoSenders(dest, it->second);
    } else if (onceDestination) {
        removeLocalSendOnce(onceName, ports.at(onceName), false);
    }
    changed.notify_all();
    return MACH_MSG_SUCCESS;
}
mach_port_t receivePort(const BootstrapRef &channel) {
    if (!next_name || !channel) return MACH_PORT_NULL;
    const mach_port_t name = next_name;
    auto [it, inserted] = ports.try_emplace(name);
    if (!inserted) return MACH_PORT_NULL;
    it->second.receive = true;
    it->second.listeners.push_back(channel);
    if (bootstrap_listen_channel(name, channel, bootstrapInput)) {
        ports.erase(name);
        return MACH_PORT_NULL;
    }
    next_name += 2;
    return name;
}

bool writeGuestMessage(void *address, const void *bytes, size_t size,
                       const void *trailer = nullptr, size_t trailerSize = 0) {
    iovec local[] = {{const_cast<void *>(bytes), size}, {const_cast<void *>(trailer), trailerSize}};
    iovec remote{address, size + trailerSize};
    ssize_t written;
    do written = process_vm_writev(getpid(), local, trailerSize ? 2 : 1, &remote, 1, 0);
    while (written < 0 && errno == EINTR);
    return written == static_cast<ssize_t>(remote.iov_len);
}

mach_msg_return_t copyoutAttachments(mach_msg_header_t *destination, const Message &source, bool translated,
                                     const mach_msg_audit_trailer_t &trailer, size_t trailerSize) {
    auto header = readDescriptor<mach_msg_header_t>(source.data(), 0);
    DescriptorLayout layout;
    if ((header.msgh_bits & MACH_MSGH_BITS_COMPLEX) && describeMessage(source.data(), source.size(), layout))
        return MACH_RCV_BODY_ERROR;
    std::array<mach_port_t, bootstrap_max_rights> imported;
    std::array<std::pair<uintptr_t, size_t>, maxDescriptors> mapped;
    size_t used = 0, names = 0, regions = 0;
    auto cleanup = [&] {
        while (names) ports.erase(imported[--names]);
        while (regions) {
            const auto [address, size] = mapped[--regions];
            deallocate_guest_vm(current_task_port, address, size);
        }
    };
    auto import = [&](unsigned disposition) {
        const auto &channel = std::get<BootstrapRef>(source.attachments[used++]);
        const auto name = disposition == MACH_MSG_TYPE_MOVE_RECEIVE
                              ? receivePort(channel)
                              : remotePort(channel, disposition == MACH_MSG_TYPE_MAKE_SEND_ONCE ||
                                                      disposition == MACH_MSG_TYPE_MOVE_SEND_ONCE);
        if (!name) throw std::bad_alloc{};
        imported[names++] = name;
        return name;
    };
    try {
        std::vector<uint8_t> delivered = source.bytes;
        if (unsigned reply = header.msgh_bits & 31) header.msgh_remote_port = import(reply);
        traceMessage("copyout", header, delivered.size());
        writeDescriptor(delivered.data(), 0, header);
        for (size_t i = 0; i < layout.count; ++i) {
            const auto [offset, type] = layout.items[i];
            if (type == MACH_MSG_PORT_DESCRIPTOR) {
                auto descriptor = readDescriptor<mach_msg_port_descriptor_t>(source.data(), offset);
                const auto disposition = descriptor.disposition;
                descriptor.disposition = disposition == MACH_MSG_TYPE_MOVE_RECEIVE ? MACH_MSG_TYPE_MOVE_RECEIVE :
                    disposition == MACH_MSG_TYPE_MAKE_SEND_ONCE ? MACH_MSG_TYPE_MOVE_SEND_ONCE : MACH_MSG_TYPE_MOVE_SEND;
                if (descriptor.name) descriptor.name = import(disposition);
                writeDescriptor(delivered.data(), offset, descriptor);
            } else {
                auto descriptor = readDescriptor<mach_msg_ool_descriptor_t>(source.data(), offset);
                if (descriptor.size) {
                    int fd = std::get<BootstrapDescriptor>(source.attachments[used++]).value;
                    const auto address = map_ipc_vm_snapshot(fd, descriptor.size, translated);
                    if (!address) {
                        cleanup();
                        return MACH_RCV_BODY_ERROR | MACH_MSG_VM_SPACE;
                    }
                    size_t mask = translated ? snapshotAlignment - 1 : 4095;
                    mapped[regions++] = {address, (descriptor.size + mask) & ~mask};
                    descriptor.address = reinterpret_cast<void *>(address);
                    descriptor.deallocate = 1; // mach_msg_destroy owns the receiver's map.
                }
                writeDescriptor(delivered.data(), offset, descriptor);
            }
        }
        if (writeGuestMessage(destination, delivered.data(), delivered.size(), &trailer, trailerSize))
            return MACH_MSG_SUCCESS;
        cleanup();
        return MACH_RCV_INVALID_DATA;
    } catch (const std::bad_alloc &) {
        cleanup();
        return MACH_RCV_BODY_ERROR | MACH_MSG_IPC_SPACE;
    }
}

mach_msg_return_t receiveMessage(mach_port_t receiver, mach_msg_header_t *msg, int options,
                                 mach_msg_size_t capacity, size_t *received, bool translated) {
    auto &port = ports.at(receiver);
    auto &queue = port.messages;
    const auto &bytes = queue.front();
    size_t length = bytes.size();
    if (length >= sizeof(mach_msg_header_t))
        traceMessage("receive", readDescriptor<mach_msg_header_t>(bytes.data(), 0), length);
    auto elements=(uint32_t(options)>>24)&15;
    const size_t trailerLength=elements==MACH_RCV_TRAILER_AUDIT ? sizeof(mach_msg_audit_trailer_t) :
                         elements==MACH_RCV_TRAILER_SENDER ? 20 : elements==MACH_RCV_TRAILER_SEQNO ? 12 : sizeof(mach_msg_trailer_t);
    if (received) *received = length + trailerLength;
    if (length > capacity && options & MACH_RCV_LARGE) {
        if (capacity >= sizeof(*msg)) {
            mach_msg_size_t needed = length;
            auto *field = reinterpret_cast<uint8_t *>(msg) + offsetof(mach_msg_header_t, msgh_size);
            if (!writeGuestMessage(field, &needed, sizeof(needed))) return MACH_RCV_INVALID_DATA;
        }
        return MACH_RCV_TOO_LARGE;
    }
    mach_msg_return_t status = MACH_RCV_TOO_LARGE;
    if (length <= capacity) {
        const auto header = readDescriptor<mach_msg_header_t>(bytes.data(), 0);
        mach_msg_audit_trailer_t trailer{};
        trailer.msgh_trailer_size = trailerLength;
        trailer.msgh_seqno = port.sequence;
        trailer.msgh_sender[0] = bytes.sender.val[1];
        trailer.msgh_sender[1] = bytes.sender.val[2];
        trailer.msgh_audit = bytes.sender;
        const size_t extra = capacity - length >= trailerLength ? trailerLength : 0;
        status = MACH_MSG_SUCCESS;
        if (!bytes.attachments.empty() || (header.msgh_bits & MACH_MSGH_BITS_COMPLEX)) {
            status = copyoutAttachments(msg, bytes, translated, trailer, extra);
        } else if (translated || received) {
            if (!writeGuestMessage(msg, bytes.data(), length, &trailer, extra)) status = MACH_RCV_INVALID_DATA;
        } else {
            std::memcpy(msg, bytes.data(), length);
            if (extra) std::memcpy(reinterpret_cast<uint8_t *>(msg) + length, &trailer, extra);
        }
        if (received) *received = status ? 0 : length + extra;
        if ((status & ~int(MACH_MSG_IPC_SPACE | MACH_MSG_VM_SPACE)) == MACH_RCV_BODY_ERROR) {
            mach_msg_header_t failure{0, sizeof(*msg), MACH_PORT_NULL, receiver, MACH_PORT_NULL, header.msgh_id};
            if (!writeGuestMessage(msg, &failure, sizeof(failure))) status = MACH_RCV_INVALID_DATA;
            else if (received) *received = sizeof(failure);
        }
    }
    port.oolBytes -= bytes.oolBytes;
    queue.pop_front();
    ++port.sequence;
    updateMemberWatches(receiver, port);
    changed.notify_all();
    return status;
}
mach_msg_return_t receiveInterruptible(std::unique_lock<std::mutex> &lock, mach_port_t receiver,
                                       mach_msg_header_t *msg, int options, mach_msg_size_t capacity,
                                       mach_msg_timeout_t timeout, bool translated) {
    using Clock = std::chrono::steady_clock;
    bool timed = options & MACH_RCV_TIMEOUT;
    auto deadline = Clock::now() + std::chrono::milliseconds(timeout);
    std::shared_ptr<ReceiveWatch> watch;
    for (;;) {
        auto it = ports.find(receiver);
        if (it == ports.end() || (!it->second.receive && !it->second.is_set)) return MACH_RCV_PORT_DIED;
        auto &port = it->second;
        if (mach_port_t source = readyPort(receiver, port))
            return receiveMessage(source, msg, options, capacity, nullptr, translated);
        timespec remaining{};
        if (timed) {
            auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(deadline - Clock::now()).count();
            if (ns <= 0) return MACH_RCV_TIMED_OUT;
            remaining = {ns / 1000000000, ns % 1000000000};
        }
        if (!watch) {
            try {
                if (!port.interruptWatch) port.interruptWatch = newReceiveWatch(receiver, port);
                watch = port.interruptWatch;
            } catch (const std::bad_alloc &) {}
            if (!watch) return MACH_RCV_INVALID_DATA;
        }
        lock.unlock();
        auto epoch = thread_sampling_epoch();
        pollfd descriptor{watch->reader, POLLIN, 0};
        int count = ::ppoll(&descriptor, 1, timed ? &remaining : nullptr, nullptr);
        if (count < 0 && errno == EINTR && epoch == thread_sampling_epoch()) return MACH_RCV_INTERRUPTED;
        if (count < 0 && errno != EINTR) return MACH_RCV_INVALID_DATA;
        lock.lock();
    }
}
int message(mach_msg_header_t *msg, int options, unsigned send_size, unsigned capacity,
            mach_port_t receiver, unsigned timeout, mach_port_t notify, const IpcGuestMemory *guest = nullptr) {
    if (!msg || notify ||
        (options &
         ~(MACH_SEND_MSG | MACH_RCV_MSG | MACH_RCV_LARGE | MACH_SEND_TIMEOUT |
           MACH_RCV_TIMEOUT | MACH_RCV_INTERRUPT | MACH_RCV_TRAILER_ELEMENTS(3))))
        return MACH_SEND_INVALID_OPTIONS;
    mach_msg_header_t header{};
    std::unique_ptr<OutgoingComplex> prepared;
    std::vector<uint8_t> normalized;
    const void *sendData = msg;
    if (msg && send_size >= sizeof(*msg)) traceMessage("message", *msg, send_size);
    if (std::getenv("MINE_TRACE_IPC") && (options & MACH_RCV_MSG))
        std::fprintf(stderr, "mine: ipc receive-begin pid=%d receiver=%#x capacity=%u options=%#x timeout=%u\n",
                     getpid(), receiver, capacity, options, timeout);
    if (options & MACH_SEND_MSG) {
        if (send_size < sizeof(*msg) || (send_size & 3)) return MACH_SEND_MSG_TOO_SMALL;
        header = *msg;
        try {
            // MIG send routines pass the authoritative byte count separately and
            // may leave msgh_size uninitialized. Normalize the private wire copy.
            if (header.msgh_size != send_size) {
                header.msgh_size = send_size;
                const auto *bytes = reinterpret_cast<const uint8_t *>(msg);
                normalized.assign(bytes, bytes + send_size);
                writeDescriptor(normalized.data(), 0, header);
                sendData = normalized.data();
            }
            if (header.msgh_bits & MACH_MSGH_BITS_COMPLEX) {
                prepared = std::make_unique<OutgoingComplex>();
                const auto inlineCapacity = options & MACH_RCV_MSG ? std::max(send_size, capacity) : send_size;
                if (int error = prepareComplex(*prepared, sendData, send_size, inlineCapacity, guest)) return error;
            }
        } catch (const std::bad_alloc &) { return MACH_SEND_NO_BUFFER; }
    }
    std::unique_lock lock(mutex);
    if (options & MACH_SEND_MSG) {
        const int sendResult = send_message(lock, header, sendData, send_size, options, timeout, prepared.get());
        if (std::getenv("MINE_TRACE_IPC"))
            std::fprintf(stderr, "mine: ipc send-result pid=%d id=%#x result=%#x\n",
                         getpid(), header.msgh_id, sendResult);
        if (sendResult) return sendResult;
        if (prepared) {
            // Drop the transport lock before touching sender mappings or
            // acquiring the translator's execution lease. Failed sends keep
            // every original source address usable for the caller.
            lock.unlock();
            for (const auto &entry : prepared->memory) {
                if (!entry.discard) continue;
                if (guest) guest->discard(guest->context, *entry.discard, entry.start, entry.end - entry.start);
                else discard_ipc_vm_source(*entry.discard);
            }
            lock.lock();
        }
    }
    if (!(options & MACH_RCV_MSG))
        return MACH_MSG_SUCCESS;
    const bool translated = guest != nullptr;
    auto port = ports.find(receiver);
    if (port == ports.end() || (!port->second.receive && !port->second.is_set))
        return MACH_RCV_INVALID_NAME;
    if (options & MACH_RCV_INTERRUPT)
        return receiveInterruptible(lock, receiver, msg, options, capacity, timeout, translated);
    mach_port_t source = MACH_PORT_NULL;
    auto ready = [&] {
        auto it = ports.find(receiver);
        if (it == ports.end() || (!it->second.receive && !it->second.is_set)) return true;
        source = readyPort(receiver, it->second);
        return source != MACH_PORT_NULL;
    };
    if (options & MACH_RCV_TIMEOUT) {
        if (!changed.wait_for(lock, std::chrono::milliseconds(timeout), ready))
            return MACH_RCV_TIMED_OUT;
    } else
        changed.wait(lock, ready);
    return source ? receiveMessage(source, msg, options, capacity, nullptr, translated) : MACH_RCV_PORT_DIED;
}

char semaphoreDomain;
struct MachSemaphoreWaiter {
    std::condition_variable ready;
    bool granted = false;
};
struct MachSemaphore {
    explicit MachSemaphore(int initial) : count(initial) {}
    int count;
    bool destroyed = false;
    std::deque<MachSemaphoreWaiter *> waiters;
};
void invalidateSemaphore(Port &port) {
    if (port.domain != &semaphoreDomain) return;
    auto &sem = *static_cast<MachSemaphore *>(port.owner.get());
    sem.destroyed = true;
    for (auto *waiter : sem.waiters) waiter->ready.notify_one();
    sem.waiters.clear();
}
kern_return_t createSemaphore(task_t task,semaphore_t *out,int policy,int initial) {
    if (task!=current_task_port) return KERN_INVALID_TASK;
    if (!out || initial<0) return KERN_INVALID_ARGUMENT;
    *out=MACH_PORT_NULL;
    if (policy!=SYNC_POLICY_FIFO) return KERN_NOT_SUPPORTED;
    try { *out=ipc_reference(&semaphoreDomain,std::make_shared<MachSemaphore>(initial)); }
    catch(const std::bad_alloc &) { return KERN_RESOURCE_SHORTAGE; }
    return *out ? KERN_SUCCESS : KERN_RESOURCE_SHORTAGE;
}
// Caller holds the IPC namespace mutex. A waiter keeps a reference across
// the sleep so destroy can remove the name and wake every waiter safely.
std::shared_ptr<MachSemaphore> semaphoreFor(semaphore_t name) {
    auto it=ports.find(name);
    if (it==ports.end() || it->second.domain!=&semaphoreDomain) return {};
    return std::static_pointer_cast<MachSemaphore>(it->second.owner);
}
kern_return_t destroySemaphore(task_t task,semaphore_t name) {
    if (task!=current_task_port) return KERN_INVALID_TASK;
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end() || it->second.domain != &semaphoreDomain) return KERN_INVALID_ARGUMENT;
    invalidateSemaphore(it->second);
    finishSendWatches(name, SendRightEvent::dead);
    ports.erase(it);
    changed.notify_all();
    return KERN_SUCCESS;
}
kern_return_t signalSemaphore(semaphore_t name) {
    std::lock_guard lock(mutex);
    auto sem=semaphoreFor(name);
    if (!sem) return KERN_INVALID_ARGUMENT;
    if (!sem->waiters.empty()) {
        auto *waiter = sem->waiters.front();
        sem->waiters.pop_front();
        waiter->granted = true;
        waiter->ready.notify_one();
    } else if (sem->count<INT_MAX) ++sem->count;
    else return KERN_RESOURCE_SHORTAGE;
    return KERN_SUCCESS;
}
kern_return_t waitSemaphoreUntil(semaphore_t name, const std::chrono::steady_clock::time_point *deadline) {
    std::unique_lock lock(mutex);
    auto sem = semaphoreFor(name);
    if (!sem) return KERN_INVALID_ARGUMENT;
    if (sem->count) { --sem->count;return KERN_SUCCESS; }
    if (deadline && std::chrono::steady_clock::now() >= *deadline) return KERN_OPERATION_TIMED_OUT;
    MachSemaphoreWaiter waiter;
    try { sem->waiters.push_back(&waiter); }
    catch (const std::bad_alloc &) { return KERN_RESOURCE_SHORTAGE; }
    auto completed = [&] { return waiter.granted || sem->destroyed; };
    if (!deadline) waiter.ready.wait(lock, completed);
    else if (!waiter.ready.wait_until(lock, *deadline, completed)) {
        std::erase(sem->waiters, &waiter);
        return KERN_OPERATION_TIMED_OUT;
    }
    return waiter.granted ? KERN_SUCCESS : KERN_TERMINATED;
}
kern_return_t waitSemaphore(semaphore_t name) {
    return waitSemaphoreUntil(name, nullptr);
}
kern_return_t timedWaitSemaphore(semaphore_t name, mach_timespec_t timeout) {
    if (timeout.tv_nsec < 0 || timeout.tv_nsec >= 1000000000) return KERN_INVALID_VALUE;
    auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(timeout.tv_sec) +
        std::chrono::nanoseconds(timeout.tv_nsec);
    return waitSemaphoreUntil(name, &deadline);
}
} // namespace
kern_return_t ipc_peek(task_t task, mach_port_t port, mach_msg_trailer_type_t type,
                       mach_port_seqno_t *sequence, mach_msg_size_t *size, mach_msg_id_t *id,
                       mach_msg_trailer_info_t trailer, mach_msg_type_number_t *count) {
    return peekPort(task, port, type, sequence, size, id, trailer, count);
}
kern_return_t ipc_allocate(task_t task, mach_port_right_t right, mach_port_t *out) {
    return allocate(task, right, out);
}
kern_return_t ipc_insert_right(task_t task, mach_port_t name, mach_port_t right, unsigned disposition) {
    return insert(task, name, right, disposition);
}
kern_return_t ipc_extract_right(task_t task, mach_port_t name, mach_msg_type_name_t disposition,
                                 mach_port_t *out, mach_msg_type_name_t *acquired) {
    return extractRight(task, name, disposition, out, acquired);
}
kern_return_t ipc_destroy(task_t task, mach_port_t name) { return destroy(task, name); }
kern_return_t ipc_modify_refs(task_t task, mach_port_t name, mach_port_right_t right, int32_t delta) {
    return modifyRefs(task, name, right, delta);
}
kern_return_t ipc_request_notification(task_t task, mach_port_t name, mach_msg_id_t id,
                                       mach_port_mscount_t sync, mach_port_t notify,
                                       mach_msg_type_name_t disposition, mach_port_t *previous) {
    return requestNotification(task, name, id, sync, notify, disposition, previous);
}
mach_msg_return_t ipc_message(mach_msg_header_t *data, int options, unsigned send, unsigned size,
                             mach_port_t receiver, unsigned timeout, mach_port_t notify) {
    return message(data, options, send, size, receiver, timeout, notify);
}
mach_msg_return_t ipc_translated_message(mach_msg_header_t *data, int options, unsigned send, unsigned size,
                                        mach_port_t receiver, unsigned timeout, mach_port_t notify,
                                        const IpcGuestMemory &guest) {
    return message(data, options, send, size, receiver, timeout, notify, &guest);
}
int dispatch_mach_recv_validate(uintptr_t name) { return validateReceiveWatch(name); }
int dispatch_mach_send_open(uintptr_t name) { return openSendWatch(name); }
int dispatch_mach_send_close(mach_port_t name, int fd) { return closeSendWatch(name, fd); }
int ipc_open_receive_watch(mach_port_t name) {
    return openReceiveWatch(name, true);
}
int ipc_close_receive_watch(int fd) {
    return closeReceiveWatch(fd);
}
mach_port_t ipc_ready_port(mach_port_t name) {
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    return it == ports.end() ? MACH_PORT_NULL : readyPort(name, it->second);
}
mach_msg_return_t ipc_try_receive(mach_port_t name, int options, mach_msg_header_t *buffer,
                                  mach_msg_size_t capacity, mach_port_t *source, size_t *size, bool translated) {
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end() || (!it->second.receive && !it->second.is_set)) return MACH_RCV_PORT_DIED;
    *source = readyPort(name, it->second);
    if (!*source) return MACH_RCV_TIMED_OUT;
    return receiveMessage(*source, buffer, options, capacity, size, translated);
}
int ipc_attach_external_send_watch(mach_port_t name, bool already_dead) {
    std::lock_guard lock(mutex);
    return attachSendWatch(name, already_dead);
}
void ipc_external_send_event(mach_port_t name, SendRightEvent event) {
    if (!externalWatchCount.load(std::memory_order_relaxed)) return;
    std::lock_guard lock(mutex);
    finishSendWatches(name, event);
}
kern_return_t ipc_type(mach_port_t name, mach_port_type_t *out) {
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end())
        return KERN_INVALID_NAME;
    const auto &port = it->second;
    *out = (port.receive ? MACH_PORT_TYPE_RECEIVE : 0)
         | (port.send_refs && port.send_once ? MACH_PORT_TYPE_SEND_ONCE : 0)
         | (port.send_refs && !port.send_once ? MACH_PORT_TYPE_SEND : 0)
         | (port.dead_refs ? MACH_PORT_TYPE_DEAD_NAME : 0)
         | (port.is_set ? MACH_PORT_TYPE_PORT_SET : 0)
         | (port.dead_name_notify ? MACH_PORT_TYPE_DNREQUEST : 0);
    return KERN_SUCCESS;
}
kern_return_t ipc_refs(mach_port_t name, mach_port_right_t right, mach_port_urefs_t *out) {
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end())
        return KERN_INVALID_NAME;
    if (right == MACH_PORT_RIGHT_SEND) *out = it->second.send_once ? 0 : it->second.send_refs;
    else if (right == MACH_PORT_RIGHT_SEND_ONCE) *out = it->second.send_once ? it->second.send_refs : 0;
    else if (right == MACH_PORT_RIGHT_DEAD_NAME) *out = it->second.dead_refs;
    else if (right == MACH_PORT_RIGHT_PORT_SET) *out = it->second.is_set;
    else *out = right == MACH_PORT_RIGHT_RECEIVE && it->second.receive;
    return KERN_SUCCESS;
}
kern_return_t ipc_drop_send(mach_port_t name) {
    std::lock_guard lock(mutex);
    auto it = ports.find(name);
    if (it == ports.end())
        return KERN_INVALID_NAME;
    if (it->second.local_once_destination) {
        removeLocalSendOnce(name, it->second, true);
        return KERN_SUCCESS;
    }
    return changeUserRefs(name, it->second,
                          it->second.dead_refs ? MACH_PORT_RIGHT_DEAD_NAME : MACH_PORT_RIGHT_SEND, -1);
}
kern_return_t ipc_copy_send(mach_port_t name) {
    return insert(current_task_port, name, name, MACH_MSG_TYPE_COPY_SEND);
}
kern_return_t ipc_task_exception_ports(int replace, task_t task, exception_mask_t mask,
    mach_port_t newPort, exception_behavior_t behavior, thread_state_flavor_t flavor,
    exception_mask_array_t masks, mach_msg_type_number_t *count,
    exception_handler_array_t handlers, exception_behavior_array_t behaviors,
    exception_flavor_array_t flavors) {
    const bool trace = std::getenv("MINE_TRACE_MACH_EXCEPTION");
    auto report = [&](kern_return_t result, mach_msg_type_number_t shown) {
        if (trace)
            std::fprintf(stderr,
                         "mine: exc_ports %s task=%u mask=0x%x port=%u behavior=0x%x flavor=%d count=%u kr=%d\n",
                         replace ? "set" : "get", (unsigned)task, (unsigned)mask, (unsigned)newPort,
                         (unsigned)behavior, (int)flavor, (unsigned)shown, (int)result);
        return result;
    };
    if (task != current_task_port) return report(KERN_INVALID_TASK, 0);
    constexpr exception_mask_t supported = 0x3ffe; // EXC_BAD_ACCESS through EXC_CORPSE_NOTIFY.
    if (!mask || (mask & ~supported)) return report(KERN_INVALID_ARGUMENT, 0);
    const bool snapshot = count || masks || handlers || behaviors || flavors;
    if (snapshot && (!count || !masks || !handlers || !behaviors || !flavors))
        return report(KERN_INVALID_ARGUMENT, 0);
    if (replace && newPort && (behavior != static_cast<exception_behavior_t>(EXCEPTION_STATE_IDENTITY | MACH_EXCEPTION_CODES) ||
                               flavor != x86_EXCEPTION_STATE64))
        return report(KERN_NOT_SUPPORTED, 0);

    std::lock_guard lock(mutex);
    mach_msg_type_number_t oldCount = 0;
    for (unsigned type = 1; type < taskExceptionPorts.size(); ++type)
        if ((mask & (1u << type)) && taskExceptionPorts[type].port) ++oldCount;
    if (snapshot && *count < oldCount) return report(KERN_INVALID_ARGUMENT, 0);

    // Validate every right and all reference-count increments before changing
    // the table. A single operation can select the same port for many types.
    for (unsigned type = 1; type < taskExceptionPorts.size(); ++type) {
        if (!(mask & (1u << type))) continue;
        const mach_port_t names[] = {replace ? newPort : MACH_PORT_NULL,
                                     snapshot ? taskExceptionPorts[type].port : MACH_PORT_NULL};
        for (mach_port_t name : names) {
            if (!name) continue;
            auto found = ports.find(name);
            if (found == ports.end() || !found->second.send_refs || found->second.send_once)
                return report(KERN_INVALID_RIGHT, 0);
            unsigned additions = 0;
            for (unsigned other = 1; other < taskExceptionPorts.size(); ++other) {
                if (!(mask & (1u << other))) continue;
                if (replace && newPort == name) ++additions;
                if (snapshot && taskExceptionPorts[other].port == name) ++additions;
            }
            if (additions > UINT32_MAX - found->second.inFlightMoves - found->second.send_refs)
                return report(KERN_UREFS_OVERFLOW, 0);
        }
    }

    unsigned output = 0;
    for (unsigned type = 1; type < taskExceptionPorts.size(); ++type) {
        if (!(mask & (1u << type))) continue;
        auto &entry = taskExceptionPorts[type];
        if (snapshot && entry.port) {
            ++ports.at(entry.port).send_refs;
            masks[output] = 1u << type;
            handlers[output] = entry.port;
            behaviors[output] = entry.behavior;
            flavors[output] = entry.flavor;
            ++output;
        }
        if (replace && newPort) ++ports.at(newPort).send_refs;
    }
    // A task with no registered handler reports an empty snapshot. Parfait's
    // crash client queries EXC_CRASH|RESOURCE|GUARD once and then indexes
    // handlers[count - 1] without a zero check, so an empty answer faults on
    // a non-canonical address. Give it the queried class with a null handler:
    // it then treats the port as absent and proceeds to install its own.
    if (snapshot && !replace && output == 0) {
        masks[0] = mask & (~mask + 1u);
        handlers[0] = MACH_PORT_NULL;
        behaviors[0] = 0;
        flavors[0] = 0;
        output = 1;
    }
    if (replace) {
        for (unsigned type = 1; type < taskExceptionPorts.size(); ++type) {
            if (!(mask & (1u << type))) continue;
            auto &entry = taskExceptionPorts[type];
            if (entry.port) {
                auto old = ports.find(entry.port);
                if (old != ports.end())
                    changeUserRefs(entry.port, old->second, MACH_PORT_RIGHT_SEND, -1);
            }
            entry = {newPort, newPort ? behavior : 0, newPort ? flavor : 0};
        }
    }
    if (snapshot) *count = output;
    return report(KERN_SUCCESS, output);
}
mach_port_t ipc_reference(const void *domain,std::shared_ptr<void> owner) {
    if(!domain || !owner)return MACH_PORT_NULL;
    std::lock_guard lock(mutex);
    if(!next_name)return MACH_PORT_NULL;
    Port object;object.send_refs=1;object.receive=false;object.domain=domain;object.owner=std::move(owner);
    try { ports.emplace(next_name,std::move(object)); }
    catch(const std::bad_alloc &){return MACH_PORT_NULL;}
    mach_port_t name=next_name;next_name+=2;return name;
}
std::shared_ptr<void> ipc_owner(mach_port_t name,const void *domain) {
    std::lock_guard lock(mutex);auto it=ports.find(name);
    return it!=ports.end() && it->second.domain==domain && it->second.send_refs ? it->second.owner : nullptr;
}
uintptr_t ipc_symbol(const std::string &name) {
    if (name == "_mine_host_dispatch_mach_send_open") return reinterpret_cast<uintptr_t>(&openSendWatch);
    if (name == "_mine_host_dispatch_mach_send_close") return reinterpret_cast<uintptr_t>(&closeSendWatch);
    if (name == "_mine_host_mach_port_mod_refs") return reinterpret_cast<uintptr_t>(&modifyRefs);
    if (name=="_mine_host_dispatch_mach_recv_validate") return reinterpret_cast<uintptr_t>(&validateReceiveWatch);
    if (name=="_mine_host_dispatch_mach_recv_open") {
        static constexpr auto open = +[](uint32_t port) { return openReceiveWatch(port); };
        return reinterpret_cast<uintptr_t>(open);
    }
    if (name=="_mine_host_dispatch_mach_recv_close") return reinterpret_cast<uintptr_t>(&closeReceiveWatch);
    if (name=="_mine_host_dispatch_mach_recv_stats") return reinterpret_cast<uintptr_t>(&receiveWatchStats);
    if (name == "_mine_host_semaphore_create") return reinterpret_cast<uintptr_t>(&createSemaphore);
    if (name == "_mine_host_semaphore_signal") return reinterpret_cast<uintptr_t>(&signalSemaphore);
    if (name == "_mine_host_semaphore_wait") return reinterpret_cast<uintptr_t>(&waitSemaphore);
    if (name == "_mine_host_semaphore_timedwait") return reinterpret_cast<uintptr_t>(&timedWaitSemaphore);
    if (name == "_mine_host_semaphore_destroy") return reinterpret_cast<uintptr_t>(&destroySemaphore);
    if (name == "_mine_host_mach_msg")
        return reinterpret_cast<uintptr_t>(&ipc_message);
    if (name == "_mine_host_mach_port_allocate")
        return reinterpret_cast<uintptr_t>(&allocate);
    if (name == "_mine_host_mach_port_construct")
        return reinterpret_cast<uintptr_t>(&construct);
    if (name == "_mine_host_mach_port_get_context")
        return reinterpret_cast<uintptr_t>(&getContext);
    if (name == "_mine_host_mach_port_set_context")
        return reinterpret_cast<uintptr_t>(&setContext);
    if (name == "_mine_host_mach_port_insert_member")
        return reinterpret_cast<uintptr_t>(&insertMember);
    if (name == "_mine_host_mach_port_extract_member")
        return reinterpret_cast<uintptr_t>(&extractMember);
    if (name == "_mine_host_bootstrap_service")return reinterpret_cast<uintptr_t>(&bootstrapService);
    if (name == "_mine_host_mach_port_peek")
        return reinterpret_cast<uintptr_t>(&peekPort);
    if (name == "_mine_host_mach_port_request_notification")
        return reinterpret_cast<uintptr_t>(&requestNotification);
    if (name == "_mine_host_mach_port_insert_right")
        return reinterpret_cast<uintptr_t>(&insert);
    if (name == "_mine_host_mach_port_extract_right")
        return reinterpret_cast<uintptr_t>(&extractRight);
    if (name == "_mine_host_mach_port_destroy")
        return reinterpret_cast<uintptr_t>(&destroy);
    if (name == "_mine_host_task_exception_ports")
        return reinterpret_cast<uintptr_t>(&ipc_task_exception_ports);
    return 0;
}
} // namespace mine
