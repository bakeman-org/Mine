// SPDX-License-Identifier: MIT -- BlueZ adapter, discovery and connection operations.
#include "../../sdk/include/mine/bluetooth.h"
#include <gio/gio.h>
#include <bluetooth/bluetooth.h>
#include <bluetooth/rfcomm.h>
#include <bluetooth/l2cap.h>
#include <bluetooth/sdp.h>
#include <bluetooth/sdp_lib.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
#include <json-glib/json-glib.h>
#include <cerrno>
#include <climits>
#include <cstring>
#include <string>

namespace mine {
int darwin_errno(int);
namespace {
constexpr const char *bluez="org.bluez";
int failure(GError *error) {
    if (!error) return -EIO;
    g_autofree char *name=g_dbus_error_get_remote_error(error);
    if (name && (g_str_has_suffix(name,".NotAuthorized") || g_str_has_suffix(name,".AccessDenied"))) return -EACCES;
    if (name && (g_str_has_suffix(name,".NotReady") || g_str_has_suffix(name,".UnknownObject"))) return -ENODEV;
    if (name && (g_str_has_suffix(name,".AlreadyConnected") || g_str_has_suffix(name,".AlreadyExists"))) return 0;
    if (name && g_str_has_suffix(name,".InProgress")) return -darwin_errno(EINPROGRESS);
    return -EIO;
}
void writeProperties(JsonBuilder *json,GVariant *properties) {
    GVariantIter it;
    const char *name;
    GVariant *entry;
    g_variant_iter_init(&it,properties);
    while (g_variant_iter_next(&it,"{&sv}",&name,&entry)) {
        g_autoptr(GVariant) value=entry;
        json_builder_set_member_name(json,name);
        if (g_variant_is_of_type(value,G_VARIANT_TYPE("ay"))) {
            gsize size=0;
            const guint8 *bytes=static_cast<const guint8 *>(g_variant_get_fixed_array(value,&size,1));
            g_autofree char *b64=g_base64_encode(bytes,size);
            json_builder_add_string_value(json,b64);
        } else {
            json_builder_add_value(json,json_gvariant_serialize(value));
        }
    }
}
int snapshot(char *out,uint32_t capacity) {
    g_autoptr(GDBusConnection) bus=g_bus_get_sync(G_BUS_TYPE_SYSTEM,nullptr,nullptr);
    if (!bus) return -ENODEV;
    g_autoptr(GError) error=nullptr;
    g_autoptr(GVariant) all=g_dbus_connection_call_sync(bus,bluez,"/","org.freedesktop.DBus.ObjectManager",
        "GetManagedObjects",nullptr,G_VARIANT_TYPE("(a{oa{sa{sv}}})"),G_DBUS_CALL_FLAGS_NONE,2000,nullptr,&error);
    if (!all) return failure(error);
    g_autoptr(JsonBuilder) json=json_builder_new();
    json_builder_begin_array(json);
    g_autoptr(GVariant) objects=g_variant_get_child_value(all,0);
    GVariantIter it; g_variant_iter_init(&it,objects);
    const char *path;
    GVariant *object;
    while (g_variant_iter_next(&it,"{&o@a{sa{sv}}}",&path,&object)) {
        g_autoptr(GVariant) interfaces=object;
        for (const char *name:{"org.bluez.Adapter1","org.bluez.Device1"}) {
            g_autoptr(GVariant) props=g_variant_lookup_value(interfaces,name,G_VARIANT_TYPE_VARDICT);
            if (!props) continue;
            json_builder_begin_object(json);
            json_builder_set_member_name(json,"Path"); json_builder_add_string_value(json,path);
            json_builder_set_member_name(json,"Kind"); json_builder_add_string_value(json,name);
            writeProperties(json,props);
            json_builder_end_object(json);
        }
    }
    json_builder_end_array(json);
    g_autoptr(JsonGenerator) generator=json_generator_new();
    g_autoptr(JsonNode) root=json_builder_get_root(json);
    json_generator_set_root(generator,root);
    gsize size=0; g_autofree char *text=json_generator_to_data(generator,&size);
    if (!text || size>=INT_MAX) return -ENOMEM;
    if (out && capacity>size) std::memcpy(out,text,size+1);
    return int(size+1);
}
int operation(int command,const char *path,const char *uuids,int duplicates) {
    if (!path || !g_variant_is_object_path(path) || !g_str_has_prefix(path,"/org/bluez/")) return -EINVAL;
    const char *interface="org.bluez.Adapter1",*method=nullptr;
    GVariant *arguments=nullptr;
    switch (command) {
    case MINE_BT_FILTER: {
        GVariantBuilder options; g_variant_builder_init(&options,G_VARIANT_TYPE_VARDICT);
        g_variant_builder_add(&options,"{sv}","Transport",g_variant_new_string(duplicates<0?"bredr":"le"));
        g_variant_builder_add(&options,"{sv}","DuplicateData",g_variant_new_boolean(duplicates>0));
        if (uuids && *uuids) {
            g_auto(GStrv) list=g_strsplit(uuids,",",-1);
            g_variant_builder_add(&options,"{sv}","UUIDs",g_variant_new_strv((const char *const *)list,-1));
        }
        arguments=g_variant_new("(a{sv})",&options); method="SetDiscoveryFilter"; break;
    }
    case MINE_BT_START: method="StartDiscovery"; break;
    case MINE_BT_STOP: method="StopDiscovery"; break;
    case MINE_BT_CONNECT: interface="org.bluez.Device1";method="Connect";break;
    case MINE_BT_DISCONNECT: interface="org.bluez.Device1";method="Disconnect";break;
    default:return -EINVAL;
    }
    g_autoptr(GError) error=nullptr;
    g_autoptr(GDBusConnection) bus=g_bus_get_sync(G_BUS_TYPE_SYSTEM,nullptr,&error);
    if (!bus) {if (arguments) g_variant_unref(g_variant_ref_sink(arguments));return -ENODEV;}
    g_autoptr(GVariant) result=g_dbus_connection_call_sync(bus,bluez,path,interface,method,arguments,nullptr,
        G_DBUS_CALL_FLAGS_NONE,command==MINE_BT_CONNECT?20000:2000,nullptr,&error);
    return result ? 0 : failure(error);
}
int openChannel(const char *address,int kind,unsigned port) {
    bdaddr_t remote{};
    if (!address || str2ba(address,&remote) || (kind!=1 && kind!=2) ||
        (kind==1 ? (!port || port>30) : (!port || port>65535 || (port&0x101)!=1))) return -EINVAL;
    int fd=socket(AF_BLUETOOTH,(kind==1?SOCK_STREAM:SOCK_SEQPACKET)|SOCK_CLOEXEC|SOCK_NONBLOCK,
                  kind==1?BTPROTO_RFCOMM:BTPROTO_L2CAP);
    if (fd<0) return -darwin_errno(errno);
    int result;
    if (kind==1) {
        sockaddr_rc peer{};peer.rc_family=AF_BLUETOOTH;peer.rc_bdaddr=remote;peer.rc_channel=(uint8_t)port;
        result=connect(fd,reinterpret_cast<sockaddr *>(&peer),sizeof(peer));
    } else {
        sockaddr_l2 peer{};peer.l2_family=AF_BLUETOOTH;peer.l2_bdaddr=remote;peer.l2_psm=htobs((uint16_t)port);
        result=connect(fd,reinterpret_cast<sockaddr *>(&peer),sizeof(peer));
    }
    if (result && errno==EINPROGRESS) {
        pollfd pending{fd,POLLOUT,0};
        do { result=poll(&pending,1,15000); } while (result<0 && errno==EINTR);
        if (!result) {close(fd);return -darwin_errno(ETIMEDOUT);}
        if (result>0) {
            socklen_t len=sizeof(result);
            if (getsockopt(fd,SOL_SOCKET,SO_ERROR,&result,&len)<0) result=errno;
            if (result) {close(fd);return -darwin_errno(result);}
        }
    }
    if (result<0) {int error=errno;close(fd);return -darwin_errno(error);}
    return fd;
}
int channelMTU(int fd,int kind) {
    if (kind==2) {
        l2cap_options opts{};socklen_t n=sizeof(opts);
        if (!getsockopt(fd,SOL_L2CAP,L2CAP_OPTIONS,&opts,&n)) return opts.omtu;
    } else if (kind==1) {
        // RFCOMM exposes a byte stream. 127 bytes is its interoperable minimum negotiated frame size.
        sockaddr_rc peer{};socklen_t length=sizeof(peer);
        if (getpeername(fd,reinterpret_cast<sockaddr *>(&peer),&length)<0) return 0;
        return RFCOMM_DEFAULT_MTU;
    }
    return 0;
}
int servicePorts(const char *address,const char *uuid,unsigned *ports) {
    bdaddr_t remote{},local{};uint8_t bytes[16];char *cursor=nullptr;
    if (!ports || !address || str2ba(address,&remote) || !uuid || strlen(uuid)!=36) return -EINVAL;
    char compact[33];unsigned count=0;
    for (unsigned i=0;uuid[i];i++) if (uuid[i]!='-') {
        if (count==32) return -EINVAL;
        compact[count++]=uuid[i];
    }
    if (count!=32) return -EINVAL;
    for (int i=0;i<16;i++) {
        char pair[]={compact[2*i],compact[2*i+1],0};long n=strtol(pair,&cursor,16);
        if (*cursor) return -EINVAL;
        bytes[i]=(uint8_t)n;
    }
    sdp_session_t *session=sdp_connect(&local,&remote,SDP_RETRY_IF_BUSY);
    if (!session) return -darwin_errno(errno);
    uuid_t query;sdp_uuid128_create(&query,bytes);
    uint32_t range=0xffff; sdp_list_t *search=sdp_list_append(nullptr,&query),*attrs=sdp_list_append(nullptr,&range),*records=nullptr;
    int result=-ENOENT;
    if (!sdp_service_search_attr_req(session,search,SDP_ATTR_REQ_RANGE,attrs,&records) && records) {
        for (sdp_list_t *it=records;it;it=it->next) {
            sdp_list_t *protocols=nullptr;
            if (sdp_get_access_protos(static_cast<sdp_record_t *>(it->data),&protocols)) continue;
            int rf=sdp_get_proto_port(protocols,RFCOMM_UUID),l2=sdp_get_proto_port(protocols,L2CAP_UUID);
            ports[0]=rf>0?(unsigned)rf:0;ports[1]=l2>0?(unsigned)l2:0;
            for (sdp_list_t *p=protocols;p;p=p->next) sdp_list_free(static_cast<sdp_list_t *>(p->data),nullptr);
            sdp_list_free(protocols,nullptr);result=0;break;
        }
    }
    for (sdp_list_t *it=records;it;it=it->next) sdp_record_free(static_cast<sdp_record_t *>(it->data));
    sdp_list_free(records,nullptr);sdp_list_free(search,nullptr);sdp_list_free(attrs,nullptr);sdp_close(session);
    return result;
}
}
uintptr_t bluetooth_symbol(const std::string &name) {
    if (name=="_mine_host_bt_snapshot") return reinterpret_cast<uintptr_t>(&snapshot);
    if (name=="_mine_host_bt_operation") return reinterpret_cast<uintptr_t>(&operation);
    if (name=="_mine_host_bt_open_channel") return reinterpret_cast<uintptr_t>(&openChannel);
    if (name=="_mine_host_bt_channel_mtu") return reinterpret_cast<uintptr_t>(&channelMTU);
    if (name=="_mine_host_bt_service_ports") return reinterpret_cast<uintptr_t>(&servicePorts);
    return 0;
}
}
