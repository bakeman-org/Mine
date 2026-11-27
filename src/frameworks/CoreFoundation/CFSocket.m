/* SPDX-License-Identifier: MIT -- POSIX sockets scheduled on Mine's CFRunLoop. */
#import <CoreFoundation/CFSocket.h>
#import "CFPrivate.h"
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <sys/socket.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

@interface MineCFSocket : NSObject {
  @public
    int fd;
    CFOptionFlags types, flags, enabled, pending;
    CFSocketCallBack callback;
    CFSocketContext context;
    CFRunLoopSourceRef source;
    CFRunLoopRef loop;
    dispatch_source_t readSource, writeSource;
    dispatch_queue_t queue;
    BOOL valid, closeOnInvalidate;
}
@end
@implementation MineCFSocket
- (void)dealloc {
    [self invalidate];
    if (context.release)
        context.release(context.info);
    if (queue)
        dispatch_release(queue);
    [super dealloc];
}
- (void)cancelSources {
    if (readSource) { dispatch_source_cancel(readSource); dispatch_release(readSource); readSource=NULL; }
    if (writeSource) { dispatch_source_cancel(writeSource); dispatch_release(writeSource); writeSource=NULL; }
}
- (void)invalidate {
    @synchronized(self) {
        if (!valid) return;
        valid=NO;
        [self cancelSources];
        if (source) { CFRunLoopSourceInvalidate(source); CFRelease(source); source=NULL; }
        if (closeOnInvalidate && fd>=0) { close(fd); fd=-1; }
    }
}
- (void)signal:(CFSocketCallBackType)type {
    @synchronized(self) {
        if (!valid || !callback) return;
        if (!(enabled&type)) return;
        pending|=type;
        if (!(flags&kCFSocketAutomaticallyReenableReadCallBack) && type==kCFSocketReadCallBack) enabled&=~kCFSocketReadCallBack;
        if (!(flags&kCFSocketAutomaticallyReenableWriteCallBack) && type==kCFSocketWriteCallBack) enabled&=~kCFSocketWriteCallBack;
        if (!(flags&kCFSocketAutomaticallyReenableAcceptCallBack) && type==kCFSocketAcceptCallBack) enabled&=~kCFSocketAcceptCallBack;
        if (!(flags&kCFSocketAutomaticallyReenableDataCallBack) && type==kCFSocketDataCallBack) enabled&=~kCFSocketDataCallBack;
        if (source) CFRunLoopSourceSignal(source);
        if (loop) CFRunLoopWakeUp(loop);
    }
}
@end

static void socketSchedule(void *info, CFRunLoopRef rl, CFStringRef mode) {
    (void)mode;
    MineCFSocket *socket=info;
    @synchronized(socket) { socket->loop=rl; }
}
static void socketCancel(void *info, CFRunLoopRef rl, CFStringRef mode) {
    (void)rl;(void)mode;
    MineCFSocket *socket=info;
    @synchronized(socket) { if (socket->loop==rl) socket->loop=NULL; }
}
static void socketPerform(void *info) {
    MineCFSocket *socket=info;
    CFOptionFlags ready=0;
    CFSocketCallBack callback=NULL;
    void *contextInfo=NULL;
    int fd=-1;
    CFOptionFlags types=0;
    @synchronized(socket) {
        if (!socket->valid) return;
        ready=socket->pending;socket->pending=0;
        callback=socket->callback;contextInfo=socket->context.info;fd=socket->fd;types=socket->types;
    }
    if (!callback || !ready) return;
    if ((ready&kCFSocketAcceptCallBack) && (types&kCFSocketAcceptCallBack)) {
        CFSocketNativeHandle accepted=accept(fd,NULL,NULL);
        if (accepted>=0) callback((CFSocketRef)socket,kCFSocketAcceptCallBack,NULL,&accepted,contextInfo);
        else ready&=~kCFSocketAcceptCallBack;
    }
    if ((ready&kCFSocketDataCallBack) && (types&kCFSocketDataCallBack)) {
        uint8_t buffer[4096];
        ssize_t n=recv(fd,buffer,sizeof(buffer),MSG_DONTWAIT);
        if (n>0) {
            CFDataRef data=CFDataCreate(NULL,buffer,n);
            callback((CFSocketRef)socket,kCFSocketDataCallBack,NULL,data,contextInfo);
            if (data) CFRelease(data);
        }
    }
    if (ready&kCFSocketReadCallBack)
        callback((CFSocketRef)socket,kCFSocketReadCallBack,NULL,NULL,contextInfo);
    if (ready&kCFSocketWriteCallBack)
        callback((CFSocketRef)socket,kCFSocketWriteCallBack,NULL,NULL,contextInfo);
    if (ready&kCFSocketConnectCallBack)
        callback((CFSocketRef)socket,kCFSocketConnectCallBack,NULL,NULL,contextInfo);
}

static void armSources(MineCFSocket *socket) {
    @synchronized(socket) {
        if (!socket->valid || socket->fd<0) return;
        BOOL wantRead=(socket->enabled&(kCFSocketReadCallBack|kCFSocketAcceptCallBack|kCFSocketDataCallBack))!=0;
        BOOL wantWrite=(socket->enabled&(kCFSocketWriteCallBack|kCFSocketConnectCallBack))!=0;
        if (wantRead && !socket->readSource) {
            socket->readSource=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,(uintptr_t)socket->fd,0,socket->queue);
            MineCFSocket *owner=socket;
            dispatch_source_set_event_handler(socket->readSource,^{ [owner signal:(owner->types&kCFSocketAcceptCallBack)?kCFSocketAcceptCallBack:
                (owner->types&kCFSocketDataCallBack)?kCFSocketDataCallBack:kCFSocketReadCallBack]; });
            dispatch_resume(socket->readSource);
        }
        if (!wantRead) { if (socket->readSource) { dispatch_source_cancel(socket->readSource); dispatch_release(socket->readSource); socket->readSource=NULL; } }
        if (wantWrite && !socket->writeSource) {
            socket->writeSource=dispatch_source_create(DISPATCH_SOURCE_TYPE_WRITE,(uintptr_t)socket->fd,0,socket->queue);
            MineCFSocket *owner=socket;
            dispatch_source_set_event_handler(socket->writeSource,^{ [owner signal:kCFSocketWriteCallBack]; });
            dispatch_resume(socket->writeSource);
        }
        if (!wantWrite) { if (socket->writeSource) { dispatch_source_cancel(socket->writeSource); dispatch_release(socket->writeSource); socket->writeSource=NULL; } }
    }
}

CFSocketRef CFSocketCreateWithNative(CFAllocatorRef allocator, CFSocketNativeHandle sock,
                                     CFOptionFlags callbackTypes, CFSocketCallBack callout,
                                     const CFSocketContext *context) {
    if (!mineCFSystemAllocator(allocator) || sock<0 || !callout) return NULL;
    MineCFSocket *socket=[MineCFSocket new];
    socket->fd=sock;
    socket->types=callbackTypes;
    socket->enabled=callbackTypes;
    socket->flags=kCFSocketCloseOnInvalidate|kCFSocketAutomaticallyReenableReadCallBack|
                  kCFSocketAutomaticallyReenableAcceptCallBack|kCFSocketAutomaticallyReenableDataCallBack|
                  kCFSocketAutomaticallyReenableWriteCallBack;
    socket->callback=callout;
    socket->valid=YES;
    socket->closeOnInvalidate=YES;
    socket->queue=dispatch_queue_create("org.mine.CFSocket", DISPATCH_QUEUE_SERIAL);
    if (context) {
        socket->context=*context;
        if (context->retain)
            socket->context.info=(void *)context->retain(context->info);
    }
    armSources(socket);
    return (CFSocketRef)socket;
}
CFRunLoopSourceRef CFSocketCreateRunLoopSource(CFAllocatorRef allocator, CFSocketRef value, CFIndex order) {
    MineCFSocket *socket=[(id)value isKindOfClass:MineCFSocket.class]?(MineCFSocket *)value:nil;
    if (!mineCFSystemAllocator(allocator) || !socket) return NULL;
    @synchronized(socket) {
        if (socket->source) return (CFRunLoopSourceRef)CFRetain(socket->source);
        CFRunLoopSourceContext context={0,socket,NULL,NULL,NULL,NULL,NULL,socketSchedule,socketCancel,socketPerform};
        socket->source=CFRunLoopSourceCreate(allocator,order,&context);
        return socket->source?(CFRunLoopSourceRef)CFRetain(socket->source):NULL;
    }
}
void CFSocketInvalidate(CFSocketRef value) {
    [(MineCFSocket *)value invalidate];
}
Boolean CFSocketIsValid(CFSocketRef value) {
    MineCFSocket *socket=[(id)value isKindOfClass:MineCFSocket.class]?(MineCFSocket *)value:nil;
    return socket && socket->valid;
}
CFSocketNativeHandle CFSocketGetNative(CFSocketRef value) {
    MineCFSocket *socket=[(id)value isKindOfClass:MineCFSocket.class]?(MineCFSocket *)value:nil;
    return socket?socket->fd:-1;
}
CFOptionFlags CFSocketGetSocketFlags(CFSocketRef value) {
    MineCFSocket *socket=[(id)value isKindOfClass:MineCFSocket.class]?(MineCFSocket *)value:nil;
    return socket?socket->flags:0;
}
void CFSocketSetSocketFlags(CFSocketRef value, CFOptionFlags flags) {
    MineCFSocket *socket=[(id)value isKindOfClass:MineCFSocket.class]?(MineCFSocket *)value:nil;
    if (!socket) return;
    @synchronized(socket) {
        socket->flags=flags;
        socket->closeOnInvalidate=(flags&kCFSocketCloseOnInvalidate)!=0;
    }
}
void CFSocketDisableCallBacks(CFSocketRef value, CFOptionFlags callbackTypes) {
    MineCFSocket *socket=[(id)value isKindOfClass:MineCFSocket.class]?(MineCFSocket *)value:nil;
    if (!socket) return;
    @synchronized(socket) { socket->enabled&=~callbackTypes; }
    armSources(socket);
}
void CFSocketEnableCallBacks(CFSocketRef value, CFOptionFlags callbackTypes) {
    MineCFSocket *socket=[(id)value isKindOfClass:MineCFSocket.class]?(MineCFSocket *)value:nil;
    if (!socket) return;
    @synchronized(socket) { socket->enabled|=callbackTypes&socket->types; }
    armSources(socket);
}
