/* SPDX-License-Identifier: MIT -- actual drawable/transaction/lifetime probe. */
#import <QuartzCore/CAMetalLayer.h>
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#include <mine_gfx.h>
#include <mine/metal_abi.h>
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>

static unsigned checks,failures;
#define CHECK(x) do{++checks;if(!(x)){++failures;fprintf(stderr,"FAIL %d %s\n",__LINE__,#x);}}while(0)
@interface NSObject (GPUStats)
- (BOOL)mineGetGraphicsStats:(mine_gfx_stats *)stats;
- (BOOL)mineGetGraphicsInteropStats:(mine_gfx_interop_stats *)stats;
@end
static id<CAMetalDrawable> render(CAMetalLayer *layer,id<MTLCommandQueue> queue,unsigned value,BOOL request) {
    id<CAMetalDrawable> drawable=layer.nextDrawable;
    CHECK(drawable!=nil);
    if(!drawable)return nil;
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=drawable.texture;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(value&1?1:0,value&2?1:0,value&4?1:0,1);
    MTLCommandBuffer *command=[queue commandBuffer];
    MTLRenderCommandEncoder *encoder=[command renderCommandEncoderWithDescriptor:pass];
    CHECK(encoder!=nil);[encoder endEncoding];
    if(request)[command presentDrawable:drawable];
    [command commit];CHECK(command.error==nil);
    return drawable;
}
static void pump(void) {
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:.025];
    [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
}
typedef struct {
    pthread_mutex_t mutex;
    pthread_cond_t condition;
    BOOL ready,commit;
    id<CAMetalDrawable> drawable;
} Worker;
static void *worker(void *opaque) {
    Worker *state=opaque;
    @autoreleasepool {
        [CATransaction begin];[state->drawable present];
        pthread_mutex_lock(&state->mutex);state->ready=YES;
        pthread_cond_broadcast(&state->condition);
        while(!state->commit)pthread_cond_wait(&state->condition,&state->mutex);
        pthread_mutex_unlock(&state->mutex);
        [CATransaction commit];
    }
    return NULL;
}
int main(void) {
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device!=nil);
        if(!device)return 2;
        id<MTLCommandQueue> queue=[device newCommandQueue];
        CAMetalLayer *layer=[CAMetalLayer new];layer.device=device;
        layer.drawableSize=(CGSize){16,12};layer.presentsWithTransaction=YES;
        layer.maximumDrawableCount=2;
        CHECK(layer.presentsWithTransaction);
        __weak id first=nil,second=nil,firstSurface=nil;
        id lastSurface=nil;
        __block unsigned completionOrder=0;
        [CATransaction begin];[CATransaction setDisableActions:YES];
        [CATransaction setCompletionBlock:^{CHECK(completionOrder==1);completionOrder=2;}];
        @autoreleasepool {
            id<CAMetalDrawable> a=render(layer,queue,1,YES);first=a;firstSurface=(id)a.texture.iosurface;
            CHECK(layer.contents==nil);
            [CATransaction begin];
            [CATransaction setCompletionBlock:^{CHECK(completionOrder==0);completionOrder=1;}];
            id<CAMetalDrawable> b=render(layer,queue,2,YES);second=b;lastSurface=(id)b.texture.iosurface;
            [CATransaction commit];CHECK(layer.contents==nil&&completionOrder==0);
        }
        // objc_loadWeak returns an autoreleased strong reference. Drain these
        // observation retains before checking destruction after the commit.
        @autoreleasepool { CHECK(first!=nil&&second!=nil&&firstSurface!=nil); }
        [CATransaction commit];
        CHECK(layer.contents==lastSurface&&completionOrder==2);
        CHECK(first==nil&&second==nil&&firstSurface==nil);
        // Retaining the public drawable after a present does not consume a
        // returned slot; queued present actions do consume it until committed.
        @autoreleasepool {
            id<CAMetalDrawable> a=render(layer,queue,3,NO);
            id<CAMetalDrawable> b=render(layer,queue,4,NO);
            CHECK(a!=nil&&b!=nil);
            [CATransaction begin];[CATransaction setDisableActions:YES];[a present];
            [CATransaction begin];[b present];
            [CATransaction flush];CHECK(layer.contents==(id)b.texture.iosurface);
            [CATransaction commit];[CATransaction commit];
            BOOL duplicate=NO;@try{[a present];}@catch(NSException *error){duplicate=YES;}
            CHECK(duplicate);
        }
        @autoreleasepool {
            id prior=layer.contents;
            id<CAMetalDrawable> a=render(layer,queue,5,YES);
            CHECK(layer.contents==prior);
            [CATransaction flush];CHECK(layer.contents==(id)a.texture.iosurface);
            // A previously queued implicit callback must not replay a flushed
            // action after a later surface has replaced it.
            layer.presentsWithTransaction=NO;
            id<CAMetalDrawable> immediate=render(layer,queue,6,YES);
            CHECK(layer.contents==(id)immediate.texture.iosurface);
            pump();CHECK(layer.contents==(id)immediate.texture.iosurface);
            layer.presentsWithTransaction=YES;
        }
        __weak id implicit=nil;
        @autoreleasepool {
            id prior=layer.contents;
            id<CAMetalDrawable> a=render(layer,queue,1,YES);implicit=a;
            lastSurface=(id)a.texture.iosurface;CHECK(layer.contents==prior);
        }
        @autoreleasepool { CHECK(implicit!=nil); }
        for(unsigned i=0;i<20&&layer.contents!=lastSurface;++i)pump();
        CHECK(layer.contents==lastSurface&&implicit==nil);
        @autoreleasepool {
            id prior=layer.contents;
            id<CAMetalDrawable> a=[render(layer,queue,7,NO) retain];
            Worker state={PTHREAD_MUTEX_INITIALIZER,PTHREAD_COND_INITIALIZER,NO,NO,a};
            pthread_t thread;CHECK(!pthread_create(&thread,NULL,worker,&state));
            pthread_mutex_lock(&state.mutex);
            while(!state.ready)pthread_cond_wait(&state.condition,&state.mutex);
            pthread_mutex_unlock(&state.mutex);
            // Main-thread run-loop activity cannot commit a worker's still
            // open explicit transaction, even though present is an UI action.
            pump();CHECK(layer.contents==prior);
            pthread_mutex_lock(&state.mutex);state.commit=YES;
            pthread_cond_broadcast(&state.condition);pthread_mutex_unlock(&state.mutex);
            pthread_join(thread,NULL);
            for(unsigned i=0;i<20&&layer.contents!=(id)a.texture.iosurface;++i)pump();
            CHECK(layer.contents==(id)a.texture.iosurface);
            [a release];pthread_cond_destroy(&state.condition);pthread_mutex_destroy(&state.mutex);
        }
        mine_gfx_stats graphics={0};mine_gfx_interop_stats interop={0};
        CHECK([(id)device mineGetGraphicsStats:&graphics]);
        CHECK([(id)device mineGetGraphicsInteropStats:&interop]);
        CHECK(graphics.queue_submits==8&&graphics.fence_waits==0&&graphics.validation_errors==0);
        CHECK(interop.cpu_readbacks==0&&interop.cpu_readback_bytes==0);
        layer.contents=nil;layer.device=nil;[layer release];[queue release];[device release];
        printf("{\"stage\":\"transactions\",\"checks\":%u,\"failures\":%u,\"submits\":%llu,\"fence_waits\":%llu,\"cpu_readbacks\":%llu,\"validation_errors\":%u}\n",checks,failures,graphics.queue_submits,graphics.fence_waits,interop.cpu_readbacks,graphics.validation_errors);
    }
    uint64_t live[6]={0};char diagnostic[1024];BOOL empty=NO;
    for(unsigned i=0;i<200;++i) {
        CHECK(!mine_host_metal_live_objects(live,6,diagnostic,sizeof(diagnostic)));
        empty=YES;for(unsigned n=0;n<6;++n)if(live[n])empty=NO;
        if(empty)break;usleep(5000);
    }
    CHECK(empty);
    printf("{\"stage\":\"retirement\",\"checks\":%u,\"failures\":%u,\"live\":[%llu,%llu,%llu,%llu,%llu,%llu]}\n",checks,failures,live[0],live[1],live[2],live[3],live[4],live[5]);
    return failures?1:0;
}
