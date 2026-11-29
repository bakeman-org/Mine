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
