// SPDX-License-Identifier: MIT
#include "../bridge/ipc.hpp"
#include "../../sdk/include/mine/midi.h"
#include <alsa/asoundlib.h>
#include <climits>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <time.h>

namespace mine {
namespace {
char portDomain;
struct Port {
    snd_seq_t *seq=nullptr; snd_midi_event_t *codec=nullptr;
    int port=-1,queue=-1;std::mutex lock;
    ~Port() {if (codec) snd_midi_event_free(codec);if (seq) snd_seq_close(seq);}
};
unsigned idFor(unsigned client,unsigned port) {return 0x10000u|(client<<8)|port;}
std::shared_ptr<Port> lookup(unsigned id) {return std::static_pointer_cast<Port>(ipc_owner(id,&portDomain));}
int enumerate(int source,mine_midi_endpoint *out,unsigned capacity) {
    snd_seq_t *seq=nullptr;if (snd_seq_open(&seq,"default",SND_SEQ_OPEN_DUPLEX,SND_SEQ_NONBLOCK)<0) return 0;
    struct Close {snd_seq_t *seq;~Close(){snd_seq_close(seq);}} close{seq};
    snd_seq_client_info_t *client; snd_seq_client_info_alloca(&client);
    snd_seq_port_info_t *port;snd_seq_port_info_alloca(&port);
    snd_seq_client_info_set_client(client,-1);unsigned total=0;
    unsigned need=source ? SND_SEQ_PORT_CAP_READ|SND_SEQ_PORT_CAP_SUBS_READ : SND_SEQ_PORT_CAP_WRITE|SND_SEQ_PORT_CAP_SUBS_WRITE;
    while (!snd_seq_query_next_client(seq,client)) {
        int c=snd_seq_client_info_get_client(client);if (!c || c==snd_seq_client_id(seq)) continue;
        snd_seq_port_info_set_client(port,c);snd_seq_port_info_set_port(port,-1);
        while (!snd_seq_query_next_port(seq,port)) {
            if (!(snd_seq_port_info_get_type(port)&SND_SEQ_PORT_TYPE_MIDI_GENERIC) ||
                (snd_seq_port_info_get_capability(port)&need)!=need) continue;
            if (out && total<capacity) {
                auto &row=out[total];row={};row.id=idFor(c,snd_seq_port_info_get_port(port));
                std::snprintf(row.name,sizeof(row.name),"%s",snd_seq_port_info_get_name(port));
                std::snprintf(row.manufacturer,sizeof(row.manufacturer),"%s",snd_seq_client_info_get_name(client));
            }
            total++;
        }
    }
    return int(total);
}
unsigned openPort(const char *name,int input,int *fd) {
    if (!name || !fd) return 0;
    *fd=-1;
    auto p=std::make_shared<Port>();
    if (snd_seq_open(&p->seq,"default",SND_SEQ_OPEN_DUPLEX,SND_SEQ_NONBLOCK)<0) return 0;
    snd_seq_set_client_name(p->seq,name);
    p->port=snd_seq_create_simple_port(p->seq,name,input?SND_SEQ_PORT_CAP_WRITE:SND_SEQ_PORT_CAP_READ,
                                       SND_SEQ_PORT_TYPE_MIDI_GENERIC|SND_SEQ_PORT_TYPE_APPLICATION);
    if (p->port<0 || snd_midi_event_new(65535,&p->codec)<0) return 0;
    snd_midi_event_no_status(p->codec,1);
    if (input) {
        pollfd native{};
        if (snd_seq_poll_descriptors(p->seq,&native,1,POLLIN)!=1) return 0;
        *fd=native.fd;
    }
    return ipc_reference(&portDomain,p);
}
void closePort(unsigned id) {if (lookup(id)) ipc_drop_send(id);}
int connectPort(unsigned id,unsigned endpoint,int add) {
    auto p=lookup(id);if (!p || (endpoint>>16)!=1) return -1;
    std::lock_guard guard(p->lock);int client=(endpoint>>8)&255,port=endpoint&255;
    return add ? snd_seq_connect_from(p->seq,p->port,client,port) : snd_seq_disconnect_from(p->seq,p->port,client,port);
}
int transmit(unsigned id,unsigned destination,uint64_t stamp,const void *bytes,unsigned length) {
    auto p=lookup(id);if (!p || (destination>>16)!=1 || (!bytes && length)) return -1;
    const auto *data=static_cast<const uint8_t *>(bytes);
    std::lock_guard guard(p->lock);
    uint64_t delay=0;
    if (stamp) {
        timespec now{};clock_gettime(CLOCK_MONOTONIC_RAW,&now);
        uint64_t t=uint64_t(now.tv_sec)*1000000000+now.tv_nsec;
        if (stamp>t) delay=stamp-t;
    }
    if (delay && p->queue<0) {
        p->queue=snd_seq_alloc_queue(p->seq);
        if (p->queue<0 || snd_seq_start_queue(p->seq,p->queue,nullptr)<0 || snd_seq_drain_output(p->seq)<0) return -1;
    }
    while (length) {
        snd_seq_event_t event{};snd_seq_ev_clear(&event);
        long used=snd_midi_event_encode(p->codec,data,length,&event);
        if (used<=0) return -1;
        data+=used;length-=(unsigned)used;
        if (event.type==SND_SEQ_EVENT_NONE) continue;
        snd_seq_ev_set_source(&event,p->port);
        snd_seq_ev_set_dest(&event,(destination>>8)&255,destination&255);
        if (delay) {
            snd_seq_real_time_t relative={(unsigned)(delay/1000000000),(unsigned)(delay%1000000000)};
            snd_seq_ev_schedule_real(&event,p->queue,1,&relative);
        } else snd_seq_ev_set_direct(&event);
        if (snd_seq_event_output_direct(p->seq,&event)<0) return -1;
    }
    return 0;
}
int receive(unsigned id,unsigned *source,void *out,unsigned capacity) {
    auto p=lookup(id);if (!p || !out || !source || !capacity) return -1;
    std::lock_guard guard(p->lock);
    snd_seq_event_t *event;
    while (snd_seq_event_input(p->seq,&event)>=0) {
        *source=idFor(event->source.client,event->source.port);
        long bytes=snd_midi_event_decode(p->codec,static_cast<unsigned char *>(out),capacity,event);
        snd_seq_free_event(event);
        if (bytes>0 && bytes<=INT_MAX) return (int)bytes;
    }
    return 0;
}
}
uintptr_t midi_symbol(const std::string &name) {
    if (name=="_mine_host_midi_endpoints") return reinterpret_cast<uintptr_t>(&enumerate);
    if (name=="_mine_host_midi_open") return reinterpret_cast<uintptr_t>(&openPort);
    if (name=="_mine_host_midi_close") return reinterpret_cast<uintptr_t>(&closePort);
    if (name=="_mine_host_midi_connect") return reinterpret_cast<uintptr_t>(&connectPort);
    if (name=="_mine_host_midi_send") return reinterpret_cast<uintptr_t>(&transmit);
    if (name=="_mine_host_midi_receive") return reinterpret_cast<uintptr_t>(&receive);
    return 0;
}
}
