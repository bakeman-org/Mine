// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/sound_abi.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <pulse/pulseaudio.h>
#include <string>
#include <vector>

namespace mine {
namespace {
constexpr uint32_t first_device = 2;
struct Session {
    std::atomic<bool> cancelled{false}, interrupted{false};
    bool stopping() const { return cancelled.load(std::memory_order_acquire) || interrupted.load(std::memory_order_acquire); }
    pa_mainloop *loop = pa_mainloop_new();
    pa_context *context =
        loop ? pa_context_new(pa_mainloop_get_api(loop), "Mine CoreAudio") : nullptr;
    bool expired = false, have_sink = false, written = false;
    uint32_t index = PA_INVALID_INDEX;
    pa_cvolume volume{};
    pa_channel_map channel_map{};
    pa_time_event *deadline = nullptr;
    mine_sound_device_info info{};
    std::string sink_name;
    std::vector<uint32_t> devices;
    ~Session() {
        if (context) {
            pa_context_disconnect(context);
            pa_context_unref(context);
        }
        if (loop)
            pa_mainloop_free(loop);
    }
    bool step() {
        if (stopping() || expired ||
            !PA_CONTEXT_IS_GOOD(pa_context_get_state(context)))
            return false;
        if (pa_mainloop_prepare(loop, -1) < 0)
            return false;
        // prepare drains old wakeups. Check again before entering poll so a
        // cancellation between the first check and prepare cannot be lost.
        if (stopping())
            return false;
        if (pa_mainloop_poll(loop) < 0)
            return false;
        return pa_mainloop_dispatch(loop) >= 0 &&
               !stopping();
    }
    bool connect() {
        if (!context || pa_context_connect(context, nullptr, PA_CONTEXT_NOAUTOSPAWN, nullptr) < 0)
            return false;
        auto *api = pa_mainloop_get_api(loop);
        timeval initial{};
        pa_gettimeofday(&initial);
        pa_timeval_add(&initial,2*PA_USEC_PER_SEC);
        deadline = api->time_new(
                api, &initial,
                [](pa_mainloop_api *, pa_time_event *, const timeval *, void *user) {
                    static_cast<Session *>(user)->expired = true;
                },
                this);
        if (!deadline)
            return false;
        renew();
        while (pa_context_get_state(context) != PA_CONTEXT_READY)
            if (!step())
                return false;
        return true;
    }
    void renew() {
        timeval limit{};
        pa_gettimeofday(&limit);
        pa_timeval_add(&limit, 2 * PA_USEC_PER_SEC);
        expired = false;
        pa_mainloop_get_api(loop)->time_restart(deadline, &limit);
    }
    bool wait(pa_operation *op) {
        if (!op)
            return false;
        while (pa_operation_get_state(op) == PA_OPERATION_RUNNING)
            if (!step()) {
                pa_operation_cancel(op);
                break;
            }
        bool done = pa_operation_get_state(op) == PA_OPERATION_DONE;
        pa_operation_unref(op);
        return done;
    }
    static void receive(pa_context *, const pa_sink_info *sink, int, void *user) {
        if (!sink)
            return;
        auto &s = *static_cast<Session *>(user);
        s.have_sink = true;
        s.index = sink->index;
        s.volume = sink->volume;
        s.channel_map = sink->channel_map;
        s.sink_name = sink->name;
        s.info.channels = sink->sample_spec.channels;
        s.info.sample_rate = sink->sample_spec.rate;
        s.info.latency_frames = uint32_t(pa_usec_to_bytes(sink->latency, &sink->sample_spec) /
                                      pa_frame_size(&sink->sample_spec));
        const char *port = sink->active_port ? sink->active_port->name : "";
        s.info.data_source = strstr(port,"headphone") ? 0x6864706e : 0x6973706b;
        std::snprintf(s.info.name, sizeof(s.info.name), "%s", sink->description ? sink->description : sink->name);
    }
    static void list_sink(pa_context *, const pa_sink_info *sink, int, void *user) {
        if (sink && sink->index <= UINT32_MAX - first_device)
            static_cast<Session *>(user)->devices.push_back(sink->index + first_device);
    }
};
struct DeviceConnection : Session {
    std::string requested_server, runtime_directory;
};
thread_local std::unique_ptr<DeviceConnection> idle_device_connection;

// Each property read still queries the server. Reuse only the transport on
// its owning thread, and take it out of the slot while callbacks are running.
template<class F>
int device_query(F query, bool retry_read = true) {
    const char *server_env = std::getenv("PULSE_SERVER");
    const char *runtime_env = std::getenv("XDG_RUNTIME_DIR");
    const char *server = server_env ? server_env : "";
    const char *runtime = runtime_env ? runtime_env : "";
    auto connection = std::move(idle_device_connection);
    if (connection && (connection->requested_server != server ||
                       connection->runtime_directory != runtime))
        connection.reset();
    for (;;) {
        bool reused = bool(connection);
        if (!connection) {
            connection = std::make_unique<DeviceConnection>();
            connection->requested_server = server;
            connection->runtime_directory = runtime;
            if (!connection->connect()) return MINE_SOUND_OFFLINE;
        }
        connection->have_sink = false;
        connection->written = false;
        connection->devices.clear();
        connection->renew();
        int status = query(*connection);
        if (pa_context_get_state(connection->context) == PA_CONTEXT_READY &&
            !connection->expired) {
            idle_device_connection = std::move(connection);
            return status;
        }
        if (!reused || !retry_read || status == MINE_SOUND_OK) return status;
        connection.reset();
    }
}
std::string hex_name(const std::string &value) {
    const char *digits="0123456789abcdef";std::string out;out.reserve(value.size()*2);
    for(unsigned char c:value){out.push_back(digits[c>>4]);out.push_back(digits[c&15]);}return out;
}
bool unhex_name(const std::string &value,std::string &out) {
    if(value.empty()||value.size()%2)return false;out.clear();out.reserve(value.size()/2);
    for(size_t n=0;n<value.size();n+=2){unsigned c=0;
        for(size_t i=0;i<2;++i){char d=value[n+i];unsigned v=d>='0'&&d<='9'?unsigned(d-'0'):d>='a'&&d<='f'?unsigned(d-'a'+10):99;if(v>15)return false;c=(c<<4)|v;}
        if(!c)return false;out.push_back(char(c));
    }return true;
}
std::string uid_for(Session &s) {
    const char *server=pa_context_get_server(s.context);
    return server&&*server&&!s.sink_name.empty()?"MinePulseV1:"+hex_name(server)+":"+hex_name(s.sink_name):std::string();
}
int select_uid(Session &s,const char *uid) {
    std::string name;
    if(uid){
        std::string value(uid);const std::string prefix="MinePulseV1:";if(value.compare(0,prefix.size(),prefix))return MINE_SOUND_UNKNOWN_DEVICE;
        size_t colon=value.find(':',prefix.size());std::string server;
        if(colon==std::string::npos||!unhex_name(value.substr(prefix.size(),colon-prefix.size()),server)||!unhex_name(value.substr(colon+1),name))return MINE_SOUND_UNKNOWN_DEVICE;
        const char *connected=pa_context_get_server(s.context);if(!connected||server!=connected)return MINE_SOUND_UNKNOWN_DEVICE;
    }else name=std::getenv("PULSE_SINK")?std::getenv("PULSE_SINK"):"@DEFAULT_SINK@";
    s.have_sink=false;s.renew();
    if(!s.wait(pa_context_get_sink_info_by_name(s.context,name.c_str(),Session::receive,&s)))return MINE_SOUND_FAILED;
    if(!s.have_sink)return MINE_SOUND_UNKNOWN_DEVICE;
    // Do not turn forged special Pulse names into an implicit default fallback.
    if(uid&&uid_for(s)!=uid)return MINE_SOUND_UNKNOWN_DEVICE;
    return MINE_SOUND_OK;
}
int device_uid(uint32_t device,char *output,uint32_t *bytes) {
    if(!bytes)return MINE_SOUND_FAILED;if(device<first_device)return MINE_SOUND_UNKNOWN_DEVICE;
    return device_query([&](Session &s) -> int {
        if(!s.wait(pa_context_get_sink_info_by_index(s.context,device-first_device,Session::receive,&s)))return MINE_SOUND_FAILED;
        if(!s.have_sink)return MINE_SOUND_UNKNOWN_DEVICE;
        std::string uid=uid_for(s);if(uid.empty()||uid.size()>=UINT32_MAX)return MINE_SOUND_FAILED;
        uint32_t needed=uint32_t(uid.size()+1),capacity=*bytes;*bytes=needed;
        if(output&&capacity<needed)return MINE_SOUND_FAILED;
        if(output)std::memcpy(output,uid.c_str(),needed);return MINE_SOUND_OK;
    });
}
int device_for_uid(const char *uid,uint32_t *device) {
    if(!device)return MINE_SOUND_FAILED;*device=0;
    return device_query([&](Session &s) -> int {
        int error=select_uid(s,uid);if(error)return error;
        if(s.index>UINT32_MAX-first_device)return MINE_SOUND_FAILED;*device=s.index+first_device;return MINE_SOUND_OK;
    });
}
int get_default(uint32_t *out) {
    return device_query([&](Session &s) -> int {
        if (!s.wait(
                pa_context_get_sink_info_by_name(s.context, std::getenv("PULSE_SINK") ? std::getenv("PULSE_SINK") : "@DEFAULT_SINK@", Session::receive, &s)))
            return MINE_SOUND_FAILED;
        if (!s.have_sink && pa_context_errno(s.context) != PA_ERR_NOENTITY)
            return MINE_SOUND_FAILED;
        *out = s.have_sink && s.index <= UINT32_MAX - first_device ? s.index + first_device : 0;
        return MINE_SOUND_OK;
    });
}
int devices(uint32_t *out, uint32_t *count) {
    if(!count)return MINE_SOUND_FAILED;
    return device_query([&](Session &s) -> int {
        if(!s.wait(pa_context_get_sink_info_list(s.context,Session::list_sink,&s)))return MINE_SOUND_FAILED;
        auto n=uint32_t(s.devices.size());
        if(out && *count<n){*count=n;return MINE_SOUND_FAILED;}
        if(out)std::copy(s.devices.begin(),s.devices.end(),out);
        *count=n;
        return MINE_SOUND_OK;
    });
}
int info(uint32_t device, mine_sound_device_info *out) {
    if(device<first_device)return MINE_SOUND_UNKNOWN_DEVICE;
    if(!out)return MINE_SOUND_FAILED;
    return device_query([&](Session &s) -> int {
        if(!s.wait(pa_context_get_sink_info_by_index(s.context,device-first_device,Session::receive,&s)))
            return MINE_SOUND_FAILED;
        if(!s.have_sink)return MINE_SOUND_UNKNOWN_DEVICE;
        *out=s.info;
        return MINE_SOUND_OK;
    });
}
struct Stream {
    Session session;
    pa_stream *stream=nullptr;
    // The server must not advance its read index before the first data is queued.
    // Only the stream writer changes these fields.
    bool primed=false, desired_cork=false, initial_uncork_pending=true;
    bool render_window_configured=false;
    // source_rate is the caller's fractional clock. server_rate is only the
    // integral Pulse format. Writer-only, like primed.
    double source_rate=0;
    uint32_t server_rate=0, caller_channels=0, pulse_channels=0;
    bool convert_rate=false, remix=false;
    int32_t route[MINE_SOUND_MAX_CHANNELS]{};
    uint64_t rate_in=0, rate_out=0;
    bool have_prev=false;
    std::vector<float> prev, pending;
    ~Stream() {
        if(stream){pa_stream_disconnect(stream);pa_stream_unref(stream);}
    }
    bool step() {
        return PA_STREAM_IS_GOOD(pa_stream_get_state(stream)) && session.step();
    }
};
// Pulse pa_sample_spec.rate and pa_buffer_attr are integral. Round only that
// server format; a rate Pulse cannot represent fails the open.
uint32_t server_rate(double rate) {
    if(!std::isfinite(rate) || rate<1.0 || rate>PA_RATE_MAX) return 0;
    uint32_t rounded=(uint32_t)std::floor(rate+0.5);
    return rounded && pa_sample_rate_valid(rounded) ? rounded : 0;
}
// NO_REMIX never becomes ready unless the stream shares a speaker with the
// sink, and a 1-channel non-mono stream stalls outright. Union the decoded
// positions with the sink so unmatched speakers stay silent and a center-only
// layout is not rewritten as mono. route[pulse] is the source channel, or -1.
bool expand_layout(const pa_channel_map &source, const pa_channel_map &sink,
                   pa_channel_map &out, int32_t *route) {
    pa_channel_map_init(&out);
    for(unsigned i=0;i<MINE_SOUND_MAX_CHANNELS;i++) route[i]=-1;
    auto add=[&](pa_channel_position_t pos, int32_t src) {
        if(pos==PA_CHANNEL_POSITION_INVALID || out.channels>=PA_CHANNELS_MAX || out.channels>=MINE_SOUND_MAX_CHANNELS)
            return false;
        for(uint8_t i=0;i<out.channels;i++) if(out.map[i]==pos) {
            if(src>=0) route[i]=src;
            return true;
        }
        route[out.channels]=src;
        out.map[out.channels++]=pos;
        return true;
    };
    if(pa_channel_map_valid(&sink))
        for(uint8_t i=0;i<sink.channels;i++) if(!add(sink.map[i], -1)) break;
    for(uint8_t i=0;i<source.channels;i++) if(!add(source.map[i], i)) break;
    if(!out.channels) return false;
    if(out.channels<2) {
        pa_channel_position_t companion=out.map[0]==PA_CHANNEL_POSITION_FRONT_LEFT
            ? PA_CHANNEL_POSITION_FRONT_RIGHT : PA_CHANNEL_POSITION_FRONT_LEFT;
        if(!add(companion, -1)) return false;
    }
    return pa_channel_map_valid(&out);
}
int open_mapped(uint32_t device,double rate,uint32_t channels,const pa_channel_map *mapping,
                uintptr_t *out,bool routed=false,const char *const *uid=nullptr) {
    if(!out)return MINE_SOUND_FAILED;
    *out=0;
    if(!channels || channels>PA_CHANNELS_MAX)return MINE_SOUND_FAILED;
    uint32_t server=server_rate(rate);
    if(!server)return MINE_SOUND_FAILED;
    std::unique_ptr<Stream> p(new Stream);
    auto &s=p->session;
    if(!s.connect())return MINE_SOUND_OFFLINE;
    if (uid) {
        int error = select_uid(s, *uid);
        if (error) return error;
    } else {
        if(device<first_device)return MINE_SOUND_UNKNOWN_DEVICE;
        if(!s.wait(pa_context_get_sink_info_by_index(s.context,device-first_device,Session::receive,&s)))
            return MINE_SOUND_FAILED;
        if(!s.have_sink)return MINE_SOUND_UNKNOWN_DEVICE;
    }
    pa_channel_map route{};
    pa_channel_map expanded{};
    int32_t position_route[MINE_SOUND_MAX_CHANNELS];
    bool remix=false, positional=false;
    uint32_t caller_channels=channels;
    if(routed) {
        if(!pa_channel_map_valid(&s.channel_map)||channels>s.channel_map.channels)
            return MINE_SOUND_UNKNOWN_CHANNEL;
        route=s.channel_map;route.channels=uint8_t(channels);mapping=&route;
    } else if(mapping && !(mapping->channels==1 && mapping->map[0]==PA_CHANNEL_POSITION_MONO)) {
        if(!pa_channel_map_valid(&s.channel_map) || !expand_layout(*mapping,s.channel_map,expanded,position_route))
            return MINE_SOUND_UNKNOWN_CHANNEL;
        bool identity=expanded.channels==caller_channels;
        if(identity) for(uint8_t i=0;i<expanded.channels;i++) if(expanded.map[i]!=mapping->map[i]) identity=false;
        positional=true;
        if(!identity){mapping=&expanded;channels=expanded.channels;remix=true;}
    }
    pa_sample_spec spec{PA_SAMPLE_FLOAT32NE,server,uint8_t(channels)};
    if(!pa_sample_spec_valid(&spec))return MINE_SOUND_FAILED;
    p->stream=pa_stream_new(s.context,"Mine AudioUnit output",&spec,mapping);
    if(!p->stream)return MINE_SOUND_FAILED;
    pa_buffer_attr attr{};
    attr.maxlength=uint32_t(-1);
    attr.tlength=uint32_t(pa_usec_to_bytes(40000,&spec));
    attr.prebuf=0;attr.minreq=uint32_t(pa_usec_to_bytes(10000,&spec));attr.fragsize=uint32_t(-1);
    unsigned flags=PA_STREAM_START_CORKED|PA_STREAM_ADJUST_LATENCY|PA_STREAM_AUTO_TIMING_UPDATE|PA_STREAM_INTERPOLATE_TIMING;
    // Name-matched copy: unmatched device channels stay silent. Do not remix an
    // explicit layout into mono/stereo or drop positions above a stereo pair.
    if(routed||positional)flags|=PA_STREAM_NO_REMIX_CHANNELS;
    if(pa_stream_connect_playback(p->stream,s.sink_name.c_str(),&attr,pa_stream_flags_t(flags),nullptr,nullptr)<0)
        return MINE_SOUND_FAILED;
    s.renew();
    while(pa_stream_get_state(p->stream)!=PA_STREAM_READY)
        if(!p->step())return MINE_SOUND_FAILED;
    // Session managers keep a per-application stream gain across runs. A
    // stale entry (observed as channelVolumes [0,0]) silently muted every new
    // stream even though the sink was at unity. Pulse already applies the sink
    // gain to the mix, so publish that same gain on this stream: the
    // application's own volume parameter (AUHAL, AVFoundation) stays
    // authoritative instead of a remembered host value.
    if(pa_cvolume_valid(&s.volume)) {
        pa_cvolume stream_volume;
        pa_cvolume_set(&stream_volume,spec.channels,pa_cvolume_max(&s.volume));
        s.written=false;
        pa_operation *volume=pa_context_set_sink_input_volume(
            s.context,pa_stream_get_index(p->stream),&stream_volume,
            [](pa_context *,int ok,void *data){static_cast<Session *>(data)->written=ok;},&s);
        if(!volume || !s.wait(volume) || !s.written)return MINE_SOUND_FAILED;
    }
    p->source_rate=rate;p->server_rate=server;p->caller_channels=caller_channels;p->pulse_channels=channels;
    p->convert_rate=rate!=(double)server;p->remix=remix;
    if(remix)std::memcpy(p->route,position_route,sizeof(position_route));
    *out=reinterpret_cast<uintptr_t>(p.release());
    return MINE_SOUND_OK;
}
int open(uint32_t device,uint32_t rate,uint32_t channels,uintptr_t *out) {
    return open_mapped(device,rate,channels,nullptr,out);
}
int open_routed(uint32_t device,uint32_t rate,uint32_t channels,uintptr_t *out) {
    return open_mapped(device,rate,channels,nullptr,out,true);
}
pa_channel_position_t channelPosition(uint32_t position) {
    switch(position) {
    case MINE_SOUND_POSITION_MONO:return PA_CHANNEL_POSITION_MONO;
    case MINE_SOUND_POSITION_FRONT_LEFT:return PA_CHANNEL_POSITION_FRONT_LEFT;
    case MINE_SOUND_POSITION_FRONT_RIGHT:return PA_CHANNEL_POSITION_FRONT_RIGHT;
    case MINE_SOUND_POSITION_FRONT_CENTER:return PA_CHANNEL_POSITION_FRONT_CENTER;
    case MINE_SOUND_POSITION_LFE:return PA_CHANNEL_POSITION_LFE;
    case MINE_SOUND_POSITION_REAR_LEFT:return PA_CHANNEL_POSITION_REAR_LEFT;
    case MINE_SOUND_POSITION_REAR_RIGHT:return PA_CHANNEL_POSITION_REAR_RIGHT;
    case MINE_SOUND_POSITION_FRONT_LEFT_OF_CENTER:return PA_CHANNEL_POSITION_FRONT_LEFT_OF_CENTER;
    case MINE_SOUND_POSITION_FRONT_RIGHT_OF_CENTER:return PA_CHANNEL_POSITION_FRONT_RIGHT_OF_CENTER;
    case MINE_SOUND_POSITION_REAR_CENTER:return PA_CHANNEL_POSITION_REAR_CENTER;
    case MINE_SOUND_POSITION_SIDE_LEFT:return PA_CHANNEL_POSITION_SIDE_LEFT;
    case MINE_SOUND_POSITION_SIDE_RIGHT:return PA_CHANNEL_POSITION_SIDE_RIGHT;
    case MINE_SOUND_POSITION_TOP_CENTER:return PA_CHANNEL_POSITION_TOP_CENTER;
    case MINE_SOUND_POSITION_TOP_FRONT_LEFT:return PA_CHANNEL_POSITION_TOP_FRONT_LEFT;
    case MINE_SOUND_POSITION_TOP_FRONT_CENTER:return PA_CHANNEL_POSITION_TOP_FRONT_CENTER;
    case MINE_SOUND_POSITION_TOP_FRONT_RIGHT:return PA_CHANNEL_POSITION_TOP_FRONT_RIGHT;
    case MINE_SOUND_POSITION_TOP_REAR_LEFT:return PA_CHANNEL_POSITION_TOP_REAR_LEFT;
    case MINE_SOUND_POSITION_TOP_REAR_CENTER:return PA_CHANNEL_POSITION_TOP_REAR_CENTER;
    case MINE_SOUND_POSITION_TOP_REAR_RIGHT:return PA_CHANNEL_POSITION_TOP_REAR_RIGHT;
    default:return PA_CHANNEL_POSITION_INVALID;
    }
}
int open_layout_rate(uint32_t device,double rate,const mine_sound_layout *layout,uintptr_t *out,
                     const char *const *uid=nullptr) {
    if(!out)return MINE_SOUND_FAILED;*out=0;
    if(!layout||layout->struct_size!=sizeof(*layout)||!layout->channels||
       layout->channels>MINE_SOUND_MAX_CHANNELS)return MINE_SOUND_UNKNOWN_CHANNEL;
    pa_channel_map map{};pa_channel_map_init(&map);map.channels=uint8_t(layout->channels);uint32_t seen=0;
    for(unsigned i=0;i<layout->channels;++i) {
        uint32_t position=layout->positions[i];
        map.map[i]=channelPosition(position);
        // Unknown positions fail. Do not reinterpret them as stereo or mono.
        if(map.map[i]==PA_CHANNEL_POSITION_INVALID || (position&&(seen&position)) ||
           (!position&&layout->channels!=1))return MINE_SOUND_UNKNOWN_CHANNEL;
        seen|=position;
    }
    if(!pa_channel_map_valid(&map))return MINE_SOUND_UNKNOWN_CHANNEL;
    return open_mapped(device,rate,layout->channels,&map,out,false,uid);
}
int open_layout(uint32_t device,uint32_t rate,const mine_sound_layout *layout,uintptr_t *out) {
    return open_layout_rate(device,rate,layout,out);
}
int open_playback(uint32_t device,double rate,const mine_sound_layout *layout,uint32_t routed_channels,uintptr_t *out) {
    if(routed_channels)return open_mapped(device,rate,routed_channels,nullptr,out,true);
    return open_layout_rate(device,rate,layout,out);
}
int open_playback_uid(const char *uid,double rate,const mine_sound_layout *layout,
                      uint32_t routed_channels,uintptr_t *out) {
    if (routed_channels) return open_mapped(0,rate,routed_channels,nullptr,out,true,&uid);
    return open_layout_rate(0,rate,layout,out,&uid);
}
int move(uintptr_t handle,const char *uid) {
    auto *p=reinterpret_cast<Stream *>(handle);if(!p||p->session.stopping())return MINE_SOUND_FAILED;
    auto &s=p->session;int error=select_uid(s,uid);if(error)return error;s.written=false;s.renew();
    auto operation=pa_context_move_sink_input_by_name(s.context,pa_stream_get_index(p->stream),s.sink_name.c_str(),
        [](pa_context *,int ok,void *data){static_cast<Session *>(data)->written=ok;},&s);
    if(!s.wait(operation)||!s.written)return MINE_SOUND_FAILED;
    // A server can acknowledge the move before its policy graph has moved the
    // stream. Keep dispatching its real moved notification before publishing
    // this synchronous device change. The existing deadline and cancellation
    // wakeup bound the wait without polling or an arbitrary sleep.
    const uint32_t target=s.index;
    while(pa_stream_get_device_index(p->stream)!=target)
        if(!p->step())return MINE_SOUND_FAILED;
    return MINE_SOUND_OK;
}
int interrupted_result(Stream *p) {
    return p->session.interrupted.load(std::memory_order_acquire) &&
           !p->session.cancelled.load(std::memory_order_acquire) ? MINE_SOUND_INTERRUPTED : MINE_SOUND_FAILED;
}
int set_cork(Stream *p,bool cork) {
    auto &s=p->session;s.renew();s.written=false;
    auto op=pa_stream_cork(p->stream,cork,
        [](pa_stream *,int ok,void *data){static_cast<Session *>(data)->written=ok;},&s);
    if(!s.wait(op)||!s.written)return interrupted_result(p);
    if(!cork)p->initial_uncork_pending=false;
    return MINE_SOUND_OK;
}
int start_primed(Stream *p) {
    return p->primed && p->initial_uncork_pending && !p->desired_cork ? set_cork(p,false) : MINE_SOUND_OK;
}
void reset_rate(Stream *p) {
    p->pending.clear();p->prev.clear();p->have_prev=false;p->rate_in=p->rate_out=0;
}
pa_usec_t pending_us(const Stream *p) {
    if(p->pending.empty()||!p->server_rate||!p->pulse_channels)return 0;
    long double us=(long double)(p->pending.size()/p->pulse_channels)*1000000.0L/p->server_rate;
    if(us<=0)return 0;
    if(us>(long double)UINT64_MAX)return UINT64_MAX;
    return (pa_usec_t)us;
}
int write_pulse(Stream *p,const void *samples,uint32_t bytes,uint32_t *accepted,uint32_t frame) {
    *accepted=0;
    if(p->session.stopping())return interrupted_result(p);
    int error=start_primed(p);if(error)return error;
    p->session.renew();
    auto *data=static_cast<const char *>(samples);
    while(bytes) {
        if(p->session.stopping())return interrupted_result(p);
        auto writable=pa_stream_writable_size(p->stream);
        if(writable==size_t(-1))return MINE_SOUND_FAILED;
        if(!writable || (frame && writable<frame)){if(!p->step())return interrupted_result(p);continue;}
        auto amount=std::min<size_t>(bytes,writable);
        if(frame)amount-=amount%frame;
        if(!amount){if(!p->step())return interrupted_result(p);continue;}
        if(pa_stream_write(p->stream,data,amount,nullptr,0,PA_SEEK_RELATIVE)<0)return MINE_SOUND_FAILED;
        data+=amount;bytes-=uint32_t(amount);*accepted+=uint32_t(amount);
        p->primed=true;
        error=start_primed(p);if(error)return error;
        if(pa_mainloop_iterate(p->session.loop,0,nullptr)<0)return MINE_SOUND_FAILED;
    }
    return MINE_SOUND_OK;
}
bool emit_rate(Stream *p,const float *in,uint32_t frames,uint32_t channels,std::vector<float> &out) {
    auto target=[&](uint64_t n)->uint64_t {
        if(!n||!p->source_rate)return 0;
        long double v=(long double)n*(long double)p->server_rate/(long double)p->source_rate;
        if(v<=0)return 0;
        if(v>=(long double)UINT64_MAX)return UINT64_MAX;
        return (uint64_t)(v+0.5L);
    };
    uint64_t start=p->rate_in,end=start+frames,out_begin=p->rate_out,out_end=target(end);
    if(out_end<out_begin || (frames && end<start))return false;
    uint64_t nout=out_end-out_begin;
    if(channels && nout>UINT32_MAX/channels)return false;
    out.resize(size_t(nout)*channels);
    auto sample=[&](uint64_t index,uint32_t ch)->float {
        if(!frames)return 0;
        if(index>=end)index=end-1;
        if(index<start) {
            if(p->have_prev && index+1==start && ch<p->prev.size())return p->prev[ch];
            index=start;
        }
        return in[(index-start)*channels+ch];
    };
    for(uint64_t i=0;i<nout;i++) {
        long double pos=(long double)(out_begin+i)*(long double)p->source_rate/(long double)p->server_rate;
        if(pos<0)pos=0;
        uint64_t i0=(uint64_t)pos;float frac=float(pos-(long double)i0);
        for(uint32_t c=0;c<channels;c++) {
            float a=sample(i0,c),b=sample(i0+1,c);
            out[size_t(i)*channels+c]=a+(b-a)*frac;
        }
    }
    if(frames && channels) {
        p->prev.assign(in+size_t(frames-1)*channels,in+size_t(frames)*channels);
        p->have_prev=true;
    }
    p->rate_in=end;p->rate_out=out_end;return true;
}
int write_partial(uintptr_t handle,const void *samples,uint32_t bytes,uint32_t *accepted) {
    auto *p=reinterpret_cast<Stream *>(handle);
    if(!p || !accepted || (!samples && bytes))return MINE_SOUND_FAILED;
    *accepted=0;
    if(!p->remix && !p->convert_rate)return write_pulse(p,samples,bytes,accepted,0);
    uint32_t in_ch=p->caller_channels,out_ch=p->pulse_channels;
    if(!in_ch || !out_ch || bytes%(in_ch*4))return MINE_SOUND_FAILED;
    try {
        if(!p->pending.empty()) {
            uint32_t acc=0,frame=out_ch*4;
            int error=write_pulse(p,p->pending.data(),uint32_t(p->pending.size()*sizeof(float)),&acc,frame);
            if(acc)p->pending.erase(p->pending.begin(),p->pending.begin()+acc/sizeof(float));
            if(error || !p->pending.empty())return error?error:MINE_SOUND_OK;
        }
        uint32_t frames=bytes/(in_ch*4);
        const float *in=static_cast<const float *>(samples);
        std::vector<float> shaped;
        const float *mid=in;uint32_t mid_ch=in_ch;
        if(p->remix) {
            shaped.resize(size_t(frames)*out_ch);
            for(uint32_t f=0;f<frames;f++)for(uint32_t c=0;c<out_ch;c++) {
                int32_t src=p->route[c];
                shaped[size_t(f)*out_ch+c]=src<0||uint32_t(src)>=in_ch?0.f:in[size_t(f)*in_ch+uint32_t(src)];
            }
            mid=shaped.data();mid_ch=out_ch;
        }
        std::vector<float> converted;
        const float *out_samples=mid;uint32_t out_frames=frames;
        if(p->convert_rate) {
            if(!emit_rate(p,mid,frames,mid_ch,converted))return MINE_SOUND_FAILED;
            out_samples=converted.data();out_frames=mid_ch?uint32_t(converted.size()/mid_ch):0;
        }
        uint32_t out_bytes=out_frames*mid_ch*4,acc=0;
        int error=out_bytes?write_pulse(p,out_samples,out_bytes,&acc,mid_ch*4):MINE_SOUND_OK;
        if(acc<out_bytes && error!=MINE_SOUND_FAILED) {
            auto *rest=reinterpret_cast<const float *>(reinterpret_cast<const char *>(out_samples)+acc);
            p->pending.insert(p->pending.end(),rest,rest+(out_bytes-acc)/sizeof(float));
        }
        if(error==MINE_SOUND_FAILED) {
            *accepted=p->convert_rate?0:acc/(out_ch*4)*(in_ch*4);
            return error;
        }
        *accepted=bytes;return error;
    } catch(const std::bad_alloc &) {return MINE_SOUND_FAILED;}
}
int write(uintptr_t handle,const void *samples,uint32_t bytes) {
    uint32_t accepted=0;return write_partial(handle,samples,bytes,&accepted);
}
void interrupt(uintptr_t handle) {
    auto *p=reinterpret_cast<Stream *>(handle);if(!p)return;
    p->session.interrupted.store(true,std::memory_order_release);
    pa_mainloop_wakeup(p->session.loop);
}
int render_window(Stream *p, double maximum, uint64_t *frames) {
    if (!frames || !(maximum >= 1 && maximum <= UINT32_MAX) || maximum != std::floor(maximum))
        return MINE_SOUND_FAILED;
    auto &session = p->session;
    if (pa_stream_get_state(p->stream) != PA_STREAM_READY) return MINE_SOUND_FAILED;
    const auto *spec = pa_stream_get_sample_spec(p->stream);
    const size_t frame_bytes = pa_frame_size(spec);
    if (!p->render_window_configured) {
        // Interactive output needs a short queue. Keep the negotiated size on
        // devices that cannot change it, and always pace by the server's reply.
        pa_buffer_attr request = *pa_stream_get_buffer_attr(p->stream);
        request.tlength = uint32_t(pa_usec_to_bytes(20000, spec));
        request.minreq = uint32_t(pa_usec_to_bytes(5000, spec));
        session.wait(pa_stream_set_buffer_attr(p->stream, &request, nullptr, nullptr));
        p->render_window_configured = true;
    }
    while (!session.stopping() && pa_stream_get_state(p->stream) == PA_STREAM_READY) {
        const auto *attr = pa_stream_get_buffer_attr(p->stream);
        const size_t period = std::max<size_t>(1, std::min(attr->tlength, attr->minreq) / frame_bytes);
        const size_t slice = std::min<size_t>(size_t(maximum), period);
        const size_t available = pa_stream_writable_size(p->stream);
        if (available == size_t(-1)) return MINE_SOUND_FAILED;
        if (available / frame_bytes >= slice) {
            *frames = slice;
            return MINE_SOUND_OK;
        }
        if (!p->step()) break;
    }
    return interrupted_result(p);
}
int control(uintptr_t handle,uint32_t operation,double value,uint64_t *result) {
    auto *p=reinterpret_cast<Stream *>(handle);if(!p)return MINE_SOUND_FAILED;
    auto &s=p->session;
    if(operation==MINE_SOUND_ACK_INTERRUPT){s.interrupted.store(false,std::memory_order_release);return s.cancelled.load()?MINE_SOUND_FAILED:MINE_SOUND_OK;}
    if(s.stopping())return interrupted_result(p);
    s.renew();s.written=false;
    auto success=[](pa_stream *,int ok,void *data){static_cast<Session *>(data)->written=ok;};
    pa_operation *op=nullptr;
    switch(operation){
    case MINE_SOUND_RENDER_WINDOW:return render_window(p,value,result);
    case MINE_SOUND_CORK:
        // A pause/resume before the first write changes the intended state only.
        // In particular, resume must not start an empty newly-created stream.
        p->desired_cork=value!=0;
        return p->primed ? set_cork(p,p->desired_cork) : MINE_SOUND_OK;
    case MINE_SOUND_FLUSH:{
        // Discarding the queue must not leave an empty running stream whose
        // read index can outrun the next write (the same rule as initial open).
        int error=set_cork(p,true);if(error)return error;
        reset_rate(p);
        s.renew();s.written=false;op=pa_stream_flush(p->stream,success,&s);break;
    }
    case MINE_SOUND_DRAIN:{
        int error=start_primed(p);if(error)return error;
        if(!p->pending.empty()) {
            uint32_t acc=0,frame=p->pulse_channels*4;
            error=write_pulse(p,p->pending.data(),uint32_t(p->pending.size()*sizeof(float)),&acc,frame);
            if(acc)p->pending.erase(p->pending.begin(),p->pending.begin()+acc/sizeof(float));
            if(error||!p->pending.empty())return error?error:MINE_SOUND_FAILED;
        }
        s.renew();s.written=false;op=pa_stream_drain(p->stream,success,&s);break;
    }
    case MINE_SOUND_TIMING:if(!result)return MINE_SOUND_FAILED;op=pa_stream_update_timing_info(p->stream,success,&s);break;
    case MINE_SOUND_STREAM_VOLUME:{
        if(!std::isfinite(value)||value<0||value>1)return MINE_SOUND_FAILED;
        const auto *spec=pa_stream_get_sample_spec(p->stream);if(!spec)return MINE_SOUND_FAILED;
        pa_cvolume v;pa_cvolume_set(&v,spec->channels,pa_sw_volume_from_linear(value));
        op=pa_context_set_sink_input_volume(s.context,pa_stream_get_index(p->stream),&v,
             [](pa_context *,int ok,void *data){static_cast<Session *>(data)->written=ok;},&s);break;
    }
    default:return MINE_SOUND_FAILED;
    }
    if(!s.wait(op)||!s.written)return interrupted_result(p);
    if(operation==MINE_SOUND_FLUSH){p->primed=false;p->initial_uncork_pending=true;}
    if(operation==MINE_SOUND_TIMING){pa_usec_t us=0;int negative=0;if(pa_stream_get_latency(p->stream,&us,&negative)<0)return MINE_SOUND_FAILED;*result=(negative?0:us)+pending_us(p);}
    return MINE_SOUND_OK;
}
int latency(uintptr_t handle,uint64_t *out) {
    auto *p=reinterpret_cast<Stream *>(handle);
    if(!p || !out)return MINE_SOUND_FAILED;
    pa_usec_t us=0;int negative=0;
    if(pa_stream_get_latency(p->stream,&us,&negative)<0)return MINE_SOUND_FAILED;
    *out=(negative?0:us)+pending_us(p);
    return MINE_SOUND_OK;
}
void cancel(uintptr_t handle) {
    auto *p=reinterpret_cast<Stream *>(handle);
    if(!p)return;
    p->session.cancelled.store(true,std::memory_order_release);
    pa_mainloop_wakeup(p->session.loop);
}
void close(uintptr_t handle) { delete reinterpret_cast<Stream *>(handle); }
int volume(uint32_t device, uint32_t channel, float *value, int set) {
    if (device < first_device)
        return MINE_SOUND_UNKNOWN_DEVICE;
    return device_query([&](Session &s) -> int {
        if (!s.wait(pa_context_get_sink_info_by_index(s.context, device - first_device,
                                                      Session::receive, &s)))
            return MINE_SOUND_FAILED;
        if (!s.have_sink)
            return pa_context_errno(s.context) == PA_ERR_NOENTITY ? MINE_SOUND_UNKNOWN_DEVICE
                                                                  : MINE_SOUND_FAILED;
        if (channel > s.volume.channels || !pa_cvolume_valid(&s.volume))
            return MINE_SOUND_UNKNOWN_CHANNEL;
        if (!set) {
            auto scalar = channel ? s.volume.values[channel - 1] : pa_cvolume_max(&s.volume);
            *value = std::min(1.0f, float(scalar) / PA_VOLUME_NORM);
            return MINE_SOUND_OK;
        }
        auto scalar = pa_volume_t(std::lround(*value * PA_VOLUME_NORM));
        if (channel)
            s.volume.values[channel - 1] = scalar;
        else
            pa_cvolume_scale(&s.volume, scalar);
        auto op = pa_context_set_sink_volume_by_index(
            s.context, s.index, &s.volume,
            [](pa_context *, int ok, void *user) { static_cast<Session *>(user)->written = ok; }, &s);
        return s.wait(op) && s.written ? MINE_SOUND_OK : MINE_SOUND_FAILED;
    }, !set);
}
} // namespace
uintptr_t sound_symbol(const std::string &name) {
    if (name == "_mine_host_sound_default")
        return reinterpret_cast<uintptr_t>(&get_default);
    if (name == "_mine_host_sound_volume")
        return reinterpret_cast<uintptr_t>(&volume);
    if (name == "_mine_host_sound_devices")return reinterpret_cast<uintptr_t>(&devices);
    if (name == "_mine_host_sound_info")return reinterpret_cast<uintptr_t>(&info);
    if (name == "_mine_host_sound_open_layout")return reinterpret_cast<uintptr_t>(&open_layout);
    if (name == "_mine_host_sound_open_playback")return reinterpret_cast<uintptr_t>(&open_playback);
    if (name == "_mine_host_sound_open_playback_uid")return reinterpret_cast<uintptr_t>(&open_playback_uid);
    if (name == "_mine_host_sound_open")return reinterpret_cast<uintptr_t>(&open);
    if (name == "_mine_host_sound_open_routed")return reinterpret_cast<uintptr_t>(&open_routed);
    if (name == "_mine_host_sound_write")return reinterpret_cast<uintptr_t>(&write);
    if (name == "_mine_host_sound_latency")return reinterpret_cast<uintptr_t>(&latency);
    if (name == "_mine_host_sound_cancel")return reinterpret_cast<uintptr_t>(&cancel);
    if (name == "_mine_host_sound_device_uid")return reinterpret_cast<uintptr_t>(&device_uid);
    if (name == "_mine_host_sound_device_for_uid")return reinterpret_cast<uintptr_t>(&device_for_uid);
    if (name == "_mine_host_sound_move")return reinterpret_cast<uintptr_t>(&move);
    if (name == "_mine_host_sound_write_partial")return reinterpret_cast<uintptr_t>(&write_partial);
    if (name == "_mine_host_sound_interrupt")return reinterpret_cast<uintptr_t>(&interrupt);
    if (name == "_mine_host_sound_control")return reinterpret_cast<uintptr_t>(&control);
    if (name == "_mine_host_sound_close")return reinterpret_cast<uintptr_t>(&close);
    return 0;
}
} // namespace mine
