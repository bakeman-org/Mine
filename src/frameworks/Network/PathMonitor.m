/* SPDX-License-Identifier: MIT -- genuine namespace events and serialized GCD delivery. */
#import <Foundation/Foundation.h>
#include <Network/MineNetworkShims.h>
extern void *_Block_copy(const void *);
extern void _Block_release(const void *);
#define Block_copy(x) ((__typeof__(x))_Block_copy(x))
#define Block_release(x) _Block_release(x)
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
@interface MineNetworkMonitor : NSObject {
@public pthread_mutex_t mutex;dispatch_queue_t serial;dispatch_source_t source;
    void (^handler)(const struct mine_network_path *,const struct mine_network_interface *);
    BOOL started,cancelled;
}
- (void)refresh;
- (void)stop;
@end
@implementation MineNetworkMonitor
- (id)init {if((self=[super init])){pthread_mutex_init(&mutex,NULL);}return self;}
- (void)refresh {
    pthread_mutex_lock(&mutex);BOOL stop=cancelled;pthread_mutex_unlock(&mutex);if(stop)return;
    struct mine_network_path path={.version=MINE_NETWORK_PATH_VERSION};
    struct mine_network_interface local[16],*interfaces=local;uint32_t capacity=16;
    int result=mine_network_path_snapshot(&path,interfaces,capacity);
    for(int attempt=0;result && errno==ERANGE && attempt<3;attempt++) {
        if(path.count>MINE_NETWORK_INTERFACE_LIMIT)break;
        capacity=path.count;if(interfaces!=local)free(interfaces);interfaces=calloc(capacity?capacity:1,sizeof(*interfaces));
        if(!interfaces)break;
        result=mine_network_path_snapshot(&path,interfaces,capacity);
    }
    if(result){path=(struct mine_network_path){.version=MINE_NETWORK_PATH_VERSION};}
    pthread_mutex_lock(&mutex);stop=cancelled;pthread_mutex_unlock(&mutex);
    if(!stop && handler)handler(&path,interfaces);
    if(interfaces!=local)free(interfaces);
}
- (void)stop {
    if(handler){Block_release(handler);handler=NULL;}
    if(source){dispatch_source_cancel(source);dispatch_release(source);source=NULL;}
}
- (void)dealloc {
    if(handler)Block_release(handler);
    if(serial)dispatch_release(serial);
    pthread_mutex_destroy(&mutex);[super dealloc];
}
@end
void *mine_network_monitor_create(void){return [MineNetworkMonitor new];}
int mine_network_monitor_start(void *raw,dispatch_queue_t queue,void (^callback)(const struct mine_network_path *,const struct mine_network_interface *)) {
    if(!raw || !queue || !callback){errno=EINVAL;return -1;}
    MineNetworkMonitor *state=raw;pthread_mutex_lock(&state->mutex);
    if(state->started || state->cancelled){pthread_mutex_unlock(&state->mutex);return 0;}
    int fd=mine_network_events_open();
    if(fd<0){pthread_mutex_unlock(&state->mutex);return -1;}
    dispatch_queue_t serial=dispatch_queue_create("org.mine.network.path",NULL);
    if(!serial){close(fd);pthread_mutex_unlock(&state->mutex);errno=ENOMEM;return -1;}
    dispatch_set_target_queue(serial,queue);
    dispatch_source_t source=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,(uintptr_t)fd,0,serial);
    if(!source){dispatch_release(serial);close(fd);pthread_mutex_unlock(&state->mutex);errno=ENOMEM;return -1;}
    state->started=YES;state->serial=serial;state->source=source;state->handler=Block_copy(callback);
    dispatch_source_set_event_handler(source,^{@autoreleasepool {mine_network_events_drain(fd);[state refresh];}});
    dispatch_source_set_cancel_handler(source,^{close(fd);});
    dispatch_async(serial,^{@autoreleasepool {[state refresh];}});
    dispatch_resume(source);pthread_mutex_unlock(&state->mutex);return 0;
}
void mine_network_monitor_cancel(void *raw) {
    if(!raw)return;MineNetworkMonitor *state=raw;
    pthread_mutex_lock(&state->mutex);
    if(state->cancelled){pthread_mutex_unlock(&state->mutex);return;}
    state->cancelled=YES;dispatch_queue_t q=state->serial;
    if(q)dispatch_retain(q);pthread_mutex_unlock(&state->mutex);
    // Never synchronously dispatch into a child whose target may be the caller's
    // serial queue. Swift cancellation already suppresses subsequent delivery;
    // serialized cleanup retains state until the source can safely be retired.
    if(q){dispatch_async(q,^{[state stop];});dispatch_release(q);}
}
void mine_network_monitor_release(void *raw){if(raw){mine_network_monitor_cancel(raw);[(id)raw release];}}
