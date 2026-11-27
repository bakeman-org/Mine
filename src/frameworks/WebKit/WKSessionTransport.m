/* SPDX-License-Identifier: MIT -- move socket IO off the AppKit event thread. */
#import "WKSessionTransport.h"
#import <Foundation/Foundation.h>
#include <Block.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <mine/web_frame_abi.h>
#include <mine/web_session_abi.h>

__attribute__((visibility("hidden")))
@interface MineWKSessionPending : NSObject
- (instancetype)initWithReply:(MineWKSessionReply)reply;
- (void)deliver:(uint32_t)operation detail:(uint32_t)detail body:(NSData *)body;
@end

@implementation MineWKSessionPending {
    MineWKSessionReply _reply;
}
- (instancetype)initWithReply:(MineWKSessionReply)reply {
    if ((self = [super init]))
        _reply = Block_copy(reply);
    return self;
}
- (void)deliver:(uint32_t)operation detail:(uint32_t)detail body:(NSData *)body {
    _reply(operation, detail, body);
}
- (void)dealloc {
    Block_release(_reply);
    [super dealloc];
}
@end

@implementation MineWKSession {
    dispatch_queue_t _reader, _writer;
    pthread_mutex_t _socketLock;
    int _socket;
    BOOL _running;
    uint32_t _identifier;
    NSMutableDictionary *_pending;
    MineWKSessionEvent _eventHandler;
}
- (instancetype)initWithWidth:(int)width height:(int)height dataDirectory:(NSString *)directory
                      options:(uint32_t)options eventHandler:(MineWKSessionEvent)eventHandler {
    if (!(self = [super init]))
        return nil;
    pthread_mutex_init(&_socketLock, NULL);
    int32_t child = -1;
    _socket = mine_web_session_open(width, height, directory.fileSystemRepresentation, options, &child);
    if (_socket < 0) {
        [self release];
        return nil;
    }
    _running = YES;
    _reader = dispatch_queue_create("org.mine.WebKit.receive", DISPATCH_QUEUE_SERIAL);
    _writer = dispatch_queue_create("org.mine.WebKit.send", DISPATCH_QUEUE_SERIAL);
    _pending = [[NSMutableDictionary alloc] init];
    _eventHandler = eventHandler ? Block_copy(eventHandler) : NULL;
    int socket = _socket;
    dispatch_async(_reader, ^{ [self readSocket:socket child:child]; });
    return self;
}
- (void)completePendingWithError {
    NSData *error = [@"WebKit process connection closed" dataUsingEncoding:NSUTF8StringEncoding];
    NSArray *pending = [[_pending allValues] copy];
    [_pending removeAllObjects];
    for (MineWKSessionPending *request in pending)
        [request deliver:MINE_WEB_RESULT detail:MINE_WEB_RESULT_ERROR body:error];
    [pending release];
}
- (void)receivedPacket:(struct mine_web_session_packet)packet body:(NSData *)body {
    if (!_running)
        return;
    if (packet.operation == MINE_WEB_RESULT || packet.operation == MINE_WEB_PIXELS ||
        packet.operation == MINE_WEB_COOKIES) {
        NSNumber *key = @(packet.id);
        MineWKSessionPending *pending = [[_pending objectForKey:key] retain];
        if (pending) {
            [_pending removeObjectForKey:key];
            [pending deliver:packet.operation detail:packet.detail body:body];
            [pending release];
            return;
        }
    }
    if (_eventHandler) {
        MineWKSessionEvent handler = Block_copy(_eventHandler);
        handler(packet, body);
        Block_release(handler);
    }
}
- (void)readSocket:(int)socket child:(int32_t)child {
    for (;;) {
        @autoreleasepool {
            struct mine_web_session_packet packet;
            if (mine_web_session_read(socket, &packet, sizeof(packet)) ||
                packet.length > MINE_WEB_SESSION_MAX_BODY)
                break;
            struct mine_web_frame frame={0};
            NSMutableData *body=nil;
            if(packet.operation==MINE_WEB_DMABUF) {
                if(packet.length!=sizeof(struct mine_web_frame_wire)||mine_web_frame_receive(socket,&frame))break;
                body=[[NSMutableData alloc]initWithBytes:&frame length:sizeof(frame)];
            }else {
                body=[[NSMutableData alloc]initWithLength:packet.length];
                if(!body||mine_web_session_read(socket,body.mutableBytes,packet.length)){[body release];break;}
            }
            if(!body){if(frame.token)mine_web_frame_release(frame.token);break;}
            dispatch_async(dispatch_get_main_queue(), ^{
                @try{[self receivedPacket:packet body:body];}
                @finally{if(frame.token)mine_web_frame_release(frame.token);}
            });
            [body release];
        }
    }
    /* Shutdown wakes an in-flight writer before it reaches its queued close. */
    mine_web_session_shutdown(socket);
    dispatch_async(_writer, ^{
        pthread_mutex_lock(&_socketLock);
        _socket = -1;
        pthread_mutex_unlock(&_socketLock);
        mine_web_session_close(socket, child);
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        if (_running) {
            _running = NO;
            [self completePendingWithError];
            if (_eventHandler) {
                MineWKSessionEvent handler = Block_copy(_eventHandler);
                handler((struct mine_web_session_packet){MineWKSessionDisconnected, 0, 0, 0}, nil);
                Block_release(handler);
            }
        }
    });
}
- (uint32_t)sendOperation:(uint32_t)operation detail:(uint32_t)detail body:(NSData *)body
              completion:(MineWKSessionReply)reply {
    if (!_running || body.length > MINE_WEB_SESSION_MAX_BODY)
        return 0;
    if (!++_identifier)
        ++_identifier;
    uint32_t identifier = _identifier;
    if (reply) {
        MineWKSessionPending *pending = [[MineWKSessionPending alloc] initWithReply:reply];
        [_pending setObject:pending forKey:@(identifier)];
        [pending release];
    }
    struct mine_web_session_packet packet = {operation, identifier, detail, (uint32_t)body.length};
    NSData *ownedBody = [body copy];
    dispatch_async(_writer, ^{
        pthread_mutex_lock(&_socketLock);
        int socket = _socket;
        pthread_mutex_unlock(&_socketLock);
        if (socket >= 0 && mine_web_session_write(socket, &packet, ownedBody.bytes))
            mine_web_session_shutdown(socket);
    });
    [ownedBody release];
    return identifier;
}
- (void)invalidate {
    _running = NO;
    if (_eventHandler) {
        Block_release(_eventHandler);
        _eventHandler = NULL;
    }
    pthread_mutex_lock(&_socketLock);
    if (_socket >= 0)
        mine_web_session_shutdown(_socket);
    pthread_mutex_unlock(&_socketLock);
    [self completePendingWithError];
}
- (void)dealloc {
    [_pending release];
    if (_eventHandler)
        Block_release(_eventHandler);
    if (_reader)
        dispatch_release(_reader);
    if (_writer)
        dispatch_release(_writer);
    pthread_mutex_destroy(&_socketLock);
    [super dealloc];
}
@end
