/* SPDX-License-Identifier: MIT -- nw_path monitor C surface on the Mine backend. */
#include <Network/MineNetworkShims.h>
#include <stdlib.h>
#include <string.h>

extern void *_Block_copy(const void *);
extern void _Block_release(const void *);
#define Block_copy(x) ((__typeof__(x))_Block_copy(x))
#define Block_release(x) _Block_release(x)

typedef struct OpaqueNWPathMonitor *nw_path_monitor_t;
typedef struct OpaqueNWPath *nw_path_t;

enum { nw_path_status_satisfied = 1, nw_path_status_unsatisfied = 2,
       nw_path_status_requires_connection = 3 };

struct OpaqueNWPathMonitor {
    void *monitor;
    dispatch_queue_t queue;
    void (^update)(nw_path_t);
};

struct OpaqueNWPath {
    struct mine_network_path header;
    struct mine_network_interface interfaces[];
};

nw_path_monitor_t nw_path_monitor_create(void) {
    nw_path_monitor_t monitor=calloc(1,sizeof(*monitor));
    if (monitor) monitor->monitor=mine_network_monitor_create();
    return monitor;
}

void nw_path_monitor_set_queue(nw_path_monitor_t monitor,dispatch_queue_t queue) {
    if (!monitor)return;
    if (monitor->queue)dispatch_release(monitor->queue);
    monitor->queue=queue;
    if (queue)dispatch_retain(queue);
}

void nw_path_monitor_set_update_handler(nw_path_monitor_t monitor,void (^handler)(nw_path_t)) {
    if (!monitor)return;
    if (monitor->update)Block_release(monitor->update);
    monitor->update=handler?(void (^)(nw_path_t))Block_copy(handler):NULL;
}

static void minePathDeliver(nw_path_monitor_t monitor,const struct mine_network_path *header,
                            const struct mine_network_interface *interfaces) {
    if (!monitor||!monitor->update)return;
    size_t size=sizeof(struct OpaqueNWPath)+header->count*sizeof(struct mine_network_interface);
    nw_path_t path=calloc(1,size);
    if (!path)return;
    path->header=*header;
    if (header->count)memcpy(path->interfaces,interfaces,header->count*sizeof(struct mine_network_interface));
    monitor->update(path);
    free(path);
}

void nw_path_monitor_start(nw_path_monitor_t monitor) {
    if (!monitor||!monitor->monitor)return;
    nw_path_monitor_t owner=monitor;
    mine_network_monitor_start(monitor->monitor,monitor->queue,
        ^(const struct mine_network_path *header,const struct mine_network_interface *interfaces) {
            minePathDeliver(owner,header,interfaces);
        });
}

void nw_path_monitor_cancel(nw_path_monitor_t monitor) {
    if (!monitor||!monitor->monitor)return;
    mine_network_monitor_cancel(monitor->monitor);
}

int nw_path_get_status(nw_path_t path) {
    return path&&path->header.satisfied?nw_path_status_satisfied:nw_path_status_unsatisfied;
}

int nw_path_uses_interface_type(nw_path_t path,int interface_type) {
    if (!path) return 0;
    uint32_t type;
    switch (interface_type) {
    case 1: type = MINE_NETWORK_TYPE_CELLULAR; break; /* nw_interface_type_cellular */
    case 2: type = MINE_NETWORK_TYPE_WIFI; break;     /* nw_interface_type_wifi */
    case 3: type = MINE_NETWORK_TYPE_WIRED; break;    /* nw_interface_type_wired */
    case 4: type = MINE_NETWORK_TYPE_LOOPBACK; break; /* nw_interface_type_loopback */
    case 5: type = MINE_NETWORK_TYPE_OTHER; break;    /* nw_interface_type_other */
    default: return 0;
    }
    return (path->header.used_types & (1u << type)) != 0;
}

/* Opaque listener/endpoint surface. Mine does not run a Network.framework
 * transport; these objects exist so clients that probe connectivity can link
 * and reach an idle listener instead of failing to load. */
typedef struct OpaqueNWEndpoint *nw_endpoint_t;
typedef struct OpaqueNWParameters *nw_parameters_t;
typedef struct OpaqueNWListener *nw_listener_t;
typedef struct OpaqueNWConnection *nw_connection_t;
typedef struct OpaqueNWAdvertiseDescriptor *nw_advertise_descriptor_t;
typedef struct OpaqueNWError *nw_error_t;

enum { nw_endpoint_type_invalid = 0, nw_endpoint_type_address = 1,
       nw_endpoint_type_host = 2, nw_endpoint_type_bonjour = 3,
       nw_endpoint_type_url = 4 };

struct OpaqueNWEndpoint { int type; char *address; unsigned short port; };

struct OpaqueNWParameters { int secure_tcp; };

struct OpaqueNWListener { dispatch_queue_t queue; void *state_handler; void *connection_handler; };

struct OpaqueNWAdvertiseDescriptor { char *name; char *type; char *domain; };

/* Apple exports these configure blocks as data; clients pass them straight
 * back into nw_parameters_create_secure_tcp, which ignores them here. */
void *nw_parameters_configure_protocol_default_configuration;
void *nw_parameters_configure_protocol_disable;

nw_parameters_t nw_parameters_create_secure_tcp(void *configure_tls, void *configure_tcp) {
    (void)configure_tls; (void)configure_tcp;
    nw_parameters_t parameters=calloc(1,sizeof(*parameters));
    if (parameters) parameters->secure_tcp=1;
    return parameters;
}

void nw_parameters_set_include_peer_to_peer(nw_parameters_t parameters,int include_peer_to_peer) {
    (void)parameters; (void)include_peer_to_peer;
}

nw_listener_t nw_listener_create(nw_parameters_t parameters) {
    (void)parameters;
    return calloc(1,sizeof(struct OpaqueNWListener));
}

void nw_listener_set_queue(nw_listener_t listener,dispatch_queue_t queue) {
    if (!listener)return;
    if (listener->queue)dispatch_release(listener->queue);
    listener->queue=queue;
    if (queue)dispatch_retain(queue);
}

void nw_listener_set_advertise_descriptor(nw_listener_t listener,nw_advertise_descriptor_t descriptor) {
    (void)listener; (void)descriptor;
}

void nw_listener_set_state_changed_handler(nw_listener_t listener,void *handler) {
    if (listener) listener->state_handler=handler;
}

void nw_listener_set_new_connection_handler(nw_listener_t listener,void *handler) {
    if (listener) listener->connection_handler=handler;
}

void nw_listener_set_advertised_endpoint_changed_handler(nw_listener_t listener,void *handler) {
    (void)listener; (void)handler;
}

void nw_listener_start(nw_listener_t listener) { (void)listener; }

void nw_listener_cancel(nw_listener_t listener) { (void)listener; }

nw_advertise_descriptor_t nw_advertise_descriptor_create_bonjour_service(const char *name,
    const char *type,const char *domain) {
    nw_advertise_descriptor_t descriptor=calloc(1,sizeof(*descriptor));
    if (!descriptor)return NULL;
    if (name) descriptor->name=strdup(name);
    if (type) descriptor->type=strdup(type);
    if (domain) descriptor->domain=strdup(domain);
    return descriptor;
}

int nw_endpoint_get_type(nw_endpoint_t endpoint) {
    return endpoint?endpoint->type:nw_endpoint_type_invalid;
}

const char *nw_endpoint_copy_address_string(nw_endpoint_t endpoint) {
    return endpoint&&endpoint->address?strdup(endpoint->address):NULL;
}

const char *nw_endpoint_get_bonjour_service_name(nw_endpoint_t endpoint) {
    (void)endpoint;
    return NULL;
}

unsigned short nw_endpoint_get_port(nw_endpoint_t endpoint) {
    return endpoint?endpoint->port:0;
}

int nw_error_get_error_code(nw_error_t error) { (void)error; return 0; }

void nw_connection_cancel(nw_connection_t connection) { (void)connection; }

nw_endpoint_t nw_connection_copy_endpoint(nw_connection_t connection) {
    (void)connection;
    return NULL;
}

void nw_release(void *object) { free(object); }
