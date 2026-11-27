/* SPDX-License-Identifier: MIT -- authored public DNS-SD behavior. */
#import <Foundation/NSNetServices.h>
#import "FoundationPrivate.h"
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <mine/netservice_abi.h>
#include <pthread.h>
#include <netinet/in.h>
#include <stdio.h>
#include <math.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>

NSString *const NSNetServicesErrorCode=@"NSNetServicesErrorCode",*const NSNetServicesErrorDomain=@"NSNetServicesErrorDomain";
static NSDictionary *errorInfo(NSInteger code) {return @{NSNetServicesErrorCode:@(code),NSNetServicesErrorDomain:@10};}
static NSString *dotted(NSString *s) {return s.length && ![s hasSuffix:@"."] ? [s stringByAppendingString:@"."] : s;}
static BOOL isDomainSearch(uint32_t kind) {
    return kind == MINE_DNSSD_BROWSE_DOMAINS || kind == MINE_DNSSD_REGISTRATION_DOMAINS;
}
static BOOL isBrowserChange(uint32_t kind) {
    return kind == MINE_DNSSD_ADD || kind == MINE_DNSSD_REMOVE;
}

static int tcpListener(uint16_t *port) {
    int family = AF_INET6;
    int fd = socket(family, SOCK_STREAM, IPPROTO_TCP);
    if (fd < 0 && (errno == EAFNOSUPPORT || errno == EPROTONOSUPPORT)) {
        family = AF_INET;
        fd = socket(family, SOCK_STREAM, IPPROTO_TCP);
    }
    if (fd < 0) return -1;

    int enabled = 1, disabled = 0;
    struct sockaddr_in address4 = {.sin_len = sizeof(address4), .sin_family = AF_INET,
                                   .sin_port = __builtin_bswap16(*port)};
    struct sockaddr_in6 address6 = {.sin6_len = sizeof(address6), .sin6_family = AF_INET6,
                                    .sin6_port = __builtin_bswap16(*port)};
    struct sockaddr *address = family == AF_INET6 ? (struct sockaddr *)&address6 : (struct sockaddr *)&address4;
    socklen_t length = family == AF_INET6 ? sizeof(address6) : sizeof(address4);
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 || fcntl(fd, F_SETFL, O_NONBLOCK) < 0 ||
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &enabled, sizeof(enabled)) < 0 ||
        (family == AF_INET6 && setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &disabled, sizeof(disabled)) < 0) ||
        bind(fd, address, length) < 0 || listen(fd, 32) < 0 || getsockname(fd, address, &length) < 0) {
        close(fd);
        return -1;
    }
    *port = __builtin_bswap16(family == AF_INET6 ? address6.sin6_port : address4.sin_port);
    return fd;
}
@interface MineDNSSchedule : NSObject {
@public NSRunLoop *loop;NSString *mode;_Atomic(BOOL) enabled;
}
@end
@implementation MineDNSSchedule
- (void)dealloc {[loop release];[mode release];[super dealloc];}
@end
static MineDNSSchedule *newSchedule(NSRunLoop *loop,NSString *mode) {
    MineDNSSchedule *s=[[MineDNSSchedule alloc] init];s->loop=[loop retain];s->mode=[mode copy];s->enabled=YES;return s;
}
@interface MineDNSDelivery : NSObject {
@public NSData *packet;NSArray *addresses,*domainChanges;
    int acceptedSocket;
}
@end
@implementation MineDNSDelivery
- (instancetype)init {
    if ((self = [super init])) acceptedSocket = -1;
    return self;
}
- (void)dealloc {
    if (acceptedSocket >= 0) close(acceptedSocket);
    [packet release];[addresses release];[domainChanges release];[super dealloc];
}
@end
@interface MineDNSAttempt : NSObject {
@public MineDNSDelivery *delivery;MineDNSSchedule *schedule;
}
@end
@implementation MineDNSAttempt
- (void)dealloc {[delivery release];[schedule release];[super dealloc];}
@end
@class MineDNSOperation;
@interface NSObject (MineDNSReceiver)
- (void)mineDNSReceive:(MineDNSDelivery *)delivery operation:(MineDNSOperation *)operation;
@end
@interface MineDNSOperation : NSObject {
@public __weak id owner;NSString *type,*domain,*name;uint32_t kind,timeout;
    uint16_t port;
    uint32_t publishFlags;
    NSData *publicationTXT;
    BOOL listensForConnections;
@private NSMutableArray *_schedules,*_pending;uintptr_t _handle;pthread_t _thread;
    BOOL _joinable,_cancelled,_workerFinished,_delivering;
    int _listener;
    NSUInteger _pendingConnections;
    dispatch_source_t _acceptSource;
    dispatch_semaphore_t _acceptCancelled;
}
- (instancetype)initWithOwner:(id)target schedules:(NSArray *)schedules;
- (BOOL)start;
- (BOOL)bindListener;
- (BOOL)startAccepting;
- (void)cancel;
- (void)addSchedule:(MineDNSSchedule *)schedule;
- (BOOL)replacePublicationTXT:(NSData *)data;
@end
static NSArray *resolvedAddresses(const mine_dnssd_event *e) {
    NSMutableArray *result=[NSMutableArray array];
    if(e->address_family==4) {
        struct sockaddr_in address={0};address.sin_len=sizeof(address);address.sin_family=AF_INET;
        address.sin_port=__builtin_bswap16(e->port);memcpy(&address.sin_addr,e->address,4);
        [result addObject:[NSData dataWithBytes:&address length:sizeof(address)]];
    } else if(e->address_family==6) {
        struct sockaddr_in6 address={0};address.sin6_len=sizeof(address);address.sin6_family=AF_INET6;
        address.sin6_port=__builtin_bswap16(e->port);memcpy(&address.sin6_addr,e->address,16);
        if(e->address[0]==0xfe && (e->address[1]&0xc0)==0x80)address.sin6_scope_id=e->interface_index;
        [result addObject:[NSData dataWithBytes:&address length:sizeof(address)]];
    }
    return result;
}
@implementation MineDNSOperation
- (instancetype)initWithOwner:(id)target schedules:(NSArray *)schedules {
    if((self=[super init])) {owner=target;_schedules=[schedules mutableCopy];_pending=[NSMutableArray new];_listener=-1;}
    return self;
}
- (BOOL)bindListener {
    _listener = tcpListener(&port);
    listensForConnections = _listener >= 0;
    return listensForConnections;
}
- (void)acceptConnections:(int)listener {
    @autoreleasepool {
        // Bound each dispatch turn and the number of queued descriptors if the
        // scheduled run loop is busy or has not begun running.
        for (unsigned count = 0; count < 16; count++) {
            int connection = accept(listener, NULL, NULL);
            if (connection < 0) {
                if (errno == EINTR) continue;
                break;
            }
            if (fcntl(connection, F_SETFD, FD_CLOEXEC) == 0) {
                @synchronized(self) {
                    if (!_cancelled && _pendingConnections < 32) {
                        MineDNSDelivery *delivery = [MineDNSDelivery new];
                        delivery->acceptedSocket = connection;
                        _pendingConnections++;
                        [self enqueueDelivery:delivery];
                        [delivery release];
                        continue;
                    }
                }
            }
            close(connection);
        }
    }
}
- (BOOL)startAccepting {
    @synchronized(self) {
        if (_acceptSource) return YES;
        if (_cancelled || _listener < 0) return NO;
        dispatch_semaphore_t cancelled = dispatch_semaphore_create(0);
        if (!cancelled) return NO;
        int fd = _listener;
        dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0,
            dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0));
        if (!source) {
            dispatch_release(cancelled);
            return NO;
        }
        _acceptSource = source;
        _acceptCancelled = cancelled;
        dispatch_source_set_event_handler(source, ^{ [self acceptConnections:fd]; });
        dispatch_source_set_cancel_handler(source, ^{
            close(fd);
            dispatch_semaphore_signal(cancelled);
        });
        dispatch_resume(source);
        return YES;
    }
}
- (void)enqueue:(MineDNSDelivery *)delivery schedule:(MineDNSSchedule *)schedule {
    MineDNSAttempt *attempt=[MineDNSAttempt new];attempt->delivery=[delivery retain];attempt->schedule=[schedule retain];
    [schedule->loop performSelector:@selector(consumeAttempt:) target:self argument:attempt order:0 modes:@[schedule->mode]];
    [attempt release];
}
- (void)consumeAttempt:(MineDNSAttempt *)attempt {
    MineDNSDelivery *delivery=attempt->delivery;id target=nil;
    @synchronized(self) {
        if(_cancelled || _delivering || !attempt->schedule->enabled || _pending.firstObject!=delivery)return;
        _delivering=YES;
        if (delivery->acceptedSocket >= 0) _pendingConnections--;
        [_pending removeObjectAtIndex:0];
        target=[owner retain];
    }
    @try {
        [target mineDNSReceive:delivery operation:self];
    } @finally {
        [target release];
        @synchronized(self) {
            _delivering=NO;
            [self scheduleHead];
        }
    }
    if(delivery->packet && getenv("MINE_TRACE_DNSSD"))fprintf(stderr,"mine: dnssd consumed kind=%u target=%p main=%d thread=%p\n",((const mine_dnssd_event *)delivery->packet.bytes)->kind,target,NSThread.isMainThread,(void *)pthread_self());
}
- (void)scheduleHead {
    MineDNSDelivery *next=_pending.firstObject;
    if(!_cancelled && !_delivering && next)
        for(MineDNSSchedule *schedule in _schedules)
            if(schedule->enabled)[self enqueue:next schedule:schedule];
}
- (void)addSchedule:(MineDNSSchedule *)schedule {
    @synchronized(self) {
        [_schedules addObject:schedule];
        MineDNSDelivery *next=_pending.firstObject;
        if(!_cancelled && !_delivering && next)[self enqueue:next schedule:schedule];
    }
}
- (void)emit:(const mine_dnssd_event *)event {
    if(getenv("MINE_TRACE_DNSSD"))fprintf(stderr,"mine: dnssd event kind=%u error=%d name=%s type=%s owner=%p\n",event->kind,event->error,event->name,event->type,owner);
    MineDNSDelivery *delivery=[MineDNSDelivery new];
    delivery->packet=[[NSData alloc] initWithBytes:event length:offsetof(mine_dnssd_event,txt)+event->txt_length];
    if(event->kind==MINE_DNSSD_RESOLVED)delivery->addresses=[resolvedAddresses(event) copy];
    [self enqueueDelivery:delivery];
    [delivery release];
}
- (void)enqueueDelivery:(MineDNSDelivery *)delivery {
    @synchronized(self) {
        if(!_cancelled) {
            [_pending addObject:delivery];
            if(_pending.count==1)[self scheduleHead];
        }
    }
}
- (int)drainDomainChanges:(mine_dnssd_event *)event handle:(uintptr_t)handle {
    NSMutableArray *changes = [NSMutableArray array];
    int result = 1;
    do {
        [changes addObject:[NSData dataWithBytes:event length:offsetof(mine_dnssd_event,txt)]];
        if(changes.count == 64) { result = 0; break; }
        result = mine_dnssd_next(handle,0,event);
    } while(result == 1 && isBrowserChange(event->kind));
    MineDNSDelivery *delivery = [MineDNSDelivery new];
    delivery->packet = [changes[0] retain];
    delivery->domainChanges = [changes copy];
    [self enqueueDelivery:delivery];
    [delivery release];
    return result;
}
- (void)work {
    @autoreleasepool {
        NSData *initialTXT = nil;
        uintptr_t handle;
        if (kind == MINE_DNSSD_PUBLISH) {
            @synchronized(self) { initialTXT = [publicationTXT retain]; }
            handle = mine_dnssd_publish_with_options(type.UTF8String, domain.UTF8String, name.UTF8String,
                                                    port, initialTXT.bytes, (uint32_t)initialTXT.length,
                                                    publishFlags);
        } else {
            handle = mine_dnssd_open(kind,type.UTF8String,domain.UTF8String,name.UTF8String,-1,0,timeout);
        }
        BOOL cancelled, updateFailed = NO;
        @synchronized(self) {
            _handle = handle;
            cancelled = _cancelled;
            if (handle && cancelled) {
                mine_dnssd_cancel(handle);
            } else if (handle && kind == MINE_DNSSD_PUBLISH && initialTXT != publicationTXT) {
                updateFailed = !mine_dnssd_update_txt(handle, publicationTXT.bytes,
                                                        (uint32_t)publicationTXT.length);
            }
        }
        [initialTXT release];
        if ((!handle || updateFailed) && !cancelled) {
            mine_dnssd_event error = {0};
            error.kind = MINE_DNSSD_ERROR;
            error.error = MINE_DNSSD_INVALID;
            [self emit:&error];
        }
        while(handle && !updateFailed) {
            @autoreleasepool {
                @synchronized(self) {cancelled=_cancelled;}
                if(cancelled)break;
                mine_dnssd_event event={0};int result=mine_dnssd_next(handle,1000,&event);
                if(result==1 && isDomainSearch(kind) && isBrowserChange(event.kind))
                    result=[self drainDomainChanges:&event handle:handle];
                if(result<0 || result==2)break;
                if(result==1)[self emit:&event];
            }
        }
        @synchronized(self) {_handle=0;_workerFinished=YES;}
        if(handle)mine_dnssd_close(handle);
    }
}
- (BOOL)replacePublicationTXT:(NSData *)data {
    @synchronized(self) {
        if (_cancelled || _workerFinished) return NO;
        if (_handle && !mine_dnssd_update_txt(_handle, data.bytes, (uint32_t)data.length)) return NO;
        [publicationTXT release];
        publicationTXT = [data retain];
        return YES;
    }
}
static void *dnsWorker(void *opaque) {MineDNSOperation *task=opaque;[task work];[task release];return NULL;}
- (BOOL)start {
    [self retain];
    if(pthread_create(&_thread,NULL,dnsWorker,self)) {[self release];return NO;}
    _joinable=YES;return YES;
}
- (void)cancel {
    dispatch_source_t source;
    dispatch_semaphore_t cancelled;
    @synchronized(self) {
        _cancelled=YES;
        if(_handle)mine_dnssd_cancel(_handle);
        [_pending removeAllObjects];
        _pendingConnections=0;
        source = _acceptSource;
        cancelled = _acceptCancelled;
        _acceptSource = NULL;
        _acceptCancelled = NULL;
        if (!source && _listener >= 0) close(_listener);
        _listener = -1;
    }
    if (source) {
        dispatch_source_cancel(source);
        dispatch_semaphore_wait(cancelled, DISPATCH_TIME_FOREVER);
        dispatch_release(source);
        dispatch_release(cancelled);
    }
    if(_joinable && !pthread_equal(pthread_self(),_thread)) {pthread_join(_thread,NULL);_joinable=NO;}
    for(MineDNSSchedule *schedule in _schedules)[schedule->loop cancelPerformSelectorsWithTarget:self];
}
- (void)dealloc {
    [self cancel];[type release];[domain release];[name release];[publicationTXT release];
    [_schedules release];[_pending release];[super dealloc];
}
@end
static MineDNSSchedule *addSchedule(NSMutableArray *schedules,MineDNSOperation *task,NSRunLoop *loop,NSString *mode) {
    if(!loop||!mode.length)@throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Missing DNS-SD run loop/mode" userInfo:nil];
    for(MineDNSSchedule *s in schedules)if(s->enabled && s->loop==loop && [s->mode isEqual:mode])return nil;
    MineDNSSchedule *s=newSchedule(loop,mode);[schedules addObject:s];[task addSchedule:s];[s release];
    return s;
}
static void removeSchedule(NSMutableArray *schedules,NSRunLoop *loop,NSString *mode) {
    for(MineDNSSchedule *s in schedules)if(s->loop==loop && [s->mode isEqual:mode])s->enabled=NO;
}
@interface MineDNSNotice : NSObject {
@public id target,argument;SEL action;NSArray *schedules;BOOL claimed;
}
- (void)deliver:(MineDNSSchedule *)schedule;
@end
@implementation MineDNSNotice
- (void)deliver:(MineDNSSchedule *)schedule {
    @synchronized(self) {if(claimed || !schedule->enabled)return;claimed=YES;}
    @try {[target performSelector:action withObject:argument];}
    @finally {
        for(MineDNSSchedule *s in schedules)[s->loop cancelPerformSelectorsWithTarget:self];
    }
}
- (void)dealloc {[target release];[argument release];[schedules release];[super dealloc];}
@end
static void notifyOnce(NSArray *schedules,id target,SEL action,id argument) {
    MineDNSNotice *notice=[MineDNSNotice new];notice->target=[target retain];notice->argument=[argument retain];
    notice->action=action;notice->schedules=[schedules copy];
    for(MineDNSSchedule *s in schedules)if(s->enabled)
        [s->loop performSelector:@selector(deliver:) target:notice argument:s order:0 modes:@[s->mode]];
    [notice release];
}
@implementation NSNetService {
    __weak id<NSNetServiceDelegate> _delegate;
    NSString *_domain,*_type,*_name,*_hostName;NSInteger _port,_requestedPort;
    NSArray *_addresses;NSData *_TXTRecordData,*_monitoredTXT;NSMutableArray *_schedules;
    MineDNSOperation *_task,*_monitor;
    BOOL _resolvedThisRun, _publicationReady;
}
@synthesize delegate=_delegate,domain=_domain,type=_type,name=_name,hostName=_hostName,port=_port,addresses=_addresses,TXTRecordData=_TXTRecordData;
- (instancetype)initWithDomain:(NSString *)d type:(NSString *)t name:(NSString *)n {return [self initWithDomain:d type:t name:n port:-1];}
- (instancetype)initWithDomain:(NSString *)d type:(NSString *)t name:(NSString *)n port:(NSInteger)p {
    if(!d||!t.length||!n.length) {[self release];return nil;}
    if((self=[super init])) {_domain=[dotted(d) copy];_type=[dotted(t) copy];_name=[n copy];_port=_requestedPort=p;
        _schedules=[NSMutableArray new];addSchedule(_schedules,nil,NSRunLoop.currentRunLoop,NSDefaultRunLoopMode);}
    return self;
}
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode {
    @synchronized(self) {
        MineDNSSchedule *schedule = addSchedule(_schedules, _task, loop, mode);
        if (schedule) [_monitor addSchedule:schedule];
    }
}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode {@synchronized(self) {removeSchedule(_schedules,loop,mode);}}
- (BOOL)setTXTRecordData:(NSData *)data {
    NSData *record = [[data copy] autorelease];
    const uint8_t *bytes = record.bytes;
    if (record.length > sizeof(((mine_dnssd_event *)0)->txt)) return NO;
    for (NSUInteger at = 0; at < record.length;) {
        NSUInteger length = bytes[at++];
        if (length > record.length - at) return NO;
        at += length;
    }
    @synchronized(self) {
        if (_task && (_task->kind != MINE_DNSSD_PUBLISH || ![_task replacePublicationTXT:record])) return NO;
        [_TXTRecordData release];
        _TXTRecordData = [record retain];
        return YES;
    }
}
- (void)publish {
    [self publishWithOptions:0];
}
- (void)publishWithOptions:(NSNetServiceOptions)options {
    @synchronized(self) {
        BOOL listen = options & NSNetServiceListenForConnections;
        NSInteger port = listen ? _requestedPort : _port;
        if (_task || port < 0 || port > UINT16_MAX ||
            (options & ~(NSNetServiceNoAutoRename | NSNetServiceListenForConnections)) ||
            (listen && ![_type.lowercaseString hasSuffix:@"._tcp."])) {
            NSInteger code = _task ? NSNetServicesActivityInProgress : NSNetServicesBadArgumentError;
            notifyOnce(_schedules,self,@selector(mineDNSNotPublished:),errorInfo(code));
            return;
        }
        _publicationReady = NO;
        _task = [[MineDNSOperation alloc] initWithOwner:self schedules:_schedules];
        _task->kind = MINE_DNSSD_PUBLISH;
        _task->type = [_type copy];
        _task->domain = [_domain copy];
        _task->name = [_name copy];
        _task->port = (uint16_t)port;
        _task->publishFlags = options & NSNetServiceNoAutoRename ? MINE_DNSSD_NO_AUTO_RENAME : 0;
        _task->publicationTXT = [_TXTRecordData retain];
        if ((listen && ![_task bindListener]) || ![_task start]) {
            [_task release];
            _task = nil;
            notifyOnce(_schedules,self,@selector(mineDNSNotPublished:),errorInfo(NSNetServicesUnknownError));
        }
    }
}
- (void)resolveWithTimeout:(NSTimeInterval)seconds {
    @synchronized(self) {
        if(_task) {notifyOnce(_schedules,self,@selector(mineDNSNotResolved:),errorInfo(NSNetServicesActivityInProgress));return;}
        if(!isfinite(seconds)||seconds<0 || seconds>UINT32_MAX/1000.) {notifyOnce(_schedules,self,@selector(mineDNSNotResolved:),errorInfo(NSNetServicesBadArgumentError));return;}
        _resolvedThisRun=NO;_task=[[MineDNSOperation alloc] initWithOwner:self schedules:_schedules];_task->kind=MINE_DNSSD_RESOLVE;
        _task->type=[_type copy];_task->domain=[_domain copy];_task->name=[_name copy];_task->timeout=seconds>0?(uint32_t)ceil(seconds*1000):0;
        if(![_task start]) {[_task release];_task=nil;notifyOnce(_schedules,self,@selector(mineDNSNotResolved:),errorInfo(NSNetServicesUnknownError));}
    }
}
- (void)startMonitoring {
    @synchronized(self) {
        if (_monitor || !_type.length || !_name.length) return;
        MineDNSOperation *monitor = [[MineDNSOperation alloc] initWithOwner:self schedules:_schedules];
        monitor->kind = MINE_DNSSD_MONITOR_TXT;
        monitor->type = [_type copy];
        monitor->domain = [_domain copy];
        monitor->name = [_name copy];
        if ([monitor start]) _monitor = monitor;
        else [monitor release];
    }
}
- (void)stopMonitoring {
    @synchronized(self) {
        MineDNSOperation *monitor = _monitor;
        _monitor = nil;
        [monitor cancel];
        [monitor release];
        [_monitoredTXT release];
        _monitoredTXT = nil;
    }
}
- (void)mineDNSReceiveMonitor:(const mine_dnssd_event *)event {
    if (event->kind == MINE_DNSSD_ERROR) {
        [self stopMonitoring];
        return;
    }
    if (event->kind != MINE_DNSSD_TXT_UPDATE) return;
    NSData *record = [NSData dataWithBytes:event->txt length:event->txt_length];
    if ([_monitoredTXT isEqualToData:record]) return;
    [_monitoredTXT release];
    _monitoredTXT = [record retain];
    [_TXTRecordData release];
    _TXTRecordData = [record retain];
    id<NSNetServiceDelegate> delegate = [[_delegate retain] autorelease];
    if ([delegate respondsToSelector:@selector(netService:didUpdateTXTRecordData:)])
        [delegate netService:self didUpdateTXTRecordData:record];
}
- (void)mineDNSNotResolved:(NSDictionary *)error {if([_delegate respondsToSelector:@selector(netService:didNotResolve:)])[_delegate netService:self didNotResolve:error];}
- (void)mineDNSNotPublished:(NSDictionary *)error {
    if ([_delegate respondsToSelector:@selector(netService:didNotPublish:)])
        [_delegate netService:self didNotPublish:error];
}
- (void)mineDNSStopped:(id)unused {if([_delegate respondsToSelector:@selector(netServiceDidStop:)])[_delegate netServiceDidStop:self];}
- (void)mineDNSReceivePublication:(const mine_dnssd_event *)event operation:(MineDNSOperation *)task {
    if (event->kind == MINE_DNSSD_READY && !_publicationReady) {
        _publicationReady = YES;
        if ([_delegate respondsToSelector:@selector(netServiceWillPublish:)])
            [_delegate netServiceWillPublish:self];
    } else if (event->kind == MINE_DNSSD_PUBLISHED) {
        if (task->listensForConnections) {
            if (![task startAccepting]) {
                _task = nil;
                [task cancel];
                [task autorelease];
                [self mineDNSNotPublished:errorInfo(NSNetServicesUnknownError)];
                return;
            }
            _port = task->port;
        }
        NSString *name = [NSString stringWithUTF8String:event->name];
        if (name.length) {
            [_name release];
            _name = [name copy];
        }
        NSString *domain = dotted([NSString stringWithUTF8String:event->domain]);
        if (domain.length) {
            [_domain release];
            _domain = [domain copy];
        }
        if ([_delegate respondsToSelector:@selector(netServiceDidPublish:)])
            [_delegate netServiceDidPublish:self];
    } else if (event->kind == MINE_DNSSD_ERROR) {
        _task = nil;
        if (task->listensForConnections) _port = _requestedPort;
        [task cancel];
        [task autorelease];
        NSInteger code = NSNetServicesUnknownError;
        if (event->error == MINE_DNSSD_COLLISION) code = NSNetServicesCollisionError;
        else if (event->error == MINE_DNSSD_BAD_ARGUMENT) code = NSNetServicesBadArgumentError;
        else if (event->error == MINE_DNSSD_INVALID) code = NSNetServicesInvalidError;
        [self mineDNSNotPublished:errorInfo(code)];
    }
}
- (void)mineDNSReceive:(MineDNSDelivery *)delivery operation:(MineDNSOperation *)task {
    @synchronized(self) {
        if (task == _monitor) {
            [self mineDNSReceiveMonitor:delivery->packet.bytes];
            return;
        }
        if(task!=_task)return;
        if (delivery->acceptedSocket >= 0) {
            id<NSNetServiceDelegate> delegate = [[_delegate retain] autorelease];
            if ([delegate respondsToSelector:@selector(netService:didAcceptConnectionWithInputStream:outputStream:)]) {
                int fd = delivery->acceptedSocket;
                delivery->acceptedSocket = -1;
                NSInputStream *input;
                NSOutputStream *output;
                if (mineStreamsTakeConnectedSocket(fd, &input, &output))
                    [delegate netService:self didAcceptConnectionWithInputStream:input outputStream:output];
            }
            return;
        }
        const mine_dnssd_event *event=delivery->packet.bytes;
        if (task->kind == MINE_DNSSD_PUBLISH) {
            [self mineDNSReceivePublication:event operation:task];
            return;
        }
        if(event->kind==MINE_DNSSD_READY) {if([_delegate respondsToSelector:@selector(netServiceWillResolve:)])[_delegate netServiceWillResolve:self];}
        else if(event->kind==MINE_DNSSD_RESOLVED) {
            [_hostName release];_hostName=[dotted([NSString stringWithUTF8String:event->host]) copy];_port=event->port;
            NSMutableArray *addresses=[NSMutableArray arrayWithArray:_resolvedThisRun?(_addresses?:@[]):@[]];_resolvedThisRun=YES;
            for(NSData *address in delivery->addresses)if(![addresses containsObject:address])[addresses addObject:address];
            [_addresses release];_addresses=[addresses copy];[_TXTRecordData release];_TXTRecordData=[[NSData alloc] initWithBytes:event->txt length:event->txt_length];
            if([_delegate respondsToSelector:@selector(netServiceDidResolveAddress:)])[_delegate netServiceDidResolveAddress:self];
        } else if(event->kind==MINE_DNSSD_ERROR || event->kind==MINE_DNSSD_FINISHED) {
            _task=nil;[task cancel];[task autorelease];
            if(event->kind==MINE_DNSSD_ERROR && [_delegate respondsToSelector:@selector(netService:didNotResolve:)])
                [_delegate netService:self didNotResolve:errorInfo(event->error==MINE_DNSSD_TIMEOUT?NSNetServicesTimeoutError:NSNetServicesUnknownError)];
            if([_delegate respondsToSelector:@selector(netServiceDidStop:)])[_delegate netServiceDidStop:self];
        }
    }
}
- (void)stop {
    @synchronized(self) {
        MineDNSOperation *task = _task;
        if (!task) return;
        _task = nil;
        if (task->listensForConnections) _port = _requestedPort;
        [task cancel];
        [task release];
        if (_delegate) notifyOnce(_schedules,self,@selector(mineDNSStopped:),nil);
    }
}
+ (NSDictionary *)dictionaryFromTXTRecordData:(NSData *)data {
    NSMutableDictionary *result=[NSMutableDictionary dictionary];const uint8_t *bytes=data.bytes;
    for(NSUInteger at=0;at<data.length;) {
        NSUInteger n=bytes[at++];if(n>data.length-at)return nil;if(!n)continue;
        NSUInteger split=0;while(split<n && bytes[at+split]!='=')split++;
        NSString *key=[[[NSString alloc] initWithBytes:bytes+at length:split encoding:NSUTF8StringEncoding] autorelease];
        if(!key.length)return nil;
        NSData *value=split<n?[NSData dataWithBytes:bytes+at+split+1 length:n-split-1]:[NSData data];
        if(!result[key])result[key]=value;at+=n;
    }
    return result;
}
+ (NSData *)dataFromTXTRecordDictionary:(NSDictionary *)dictionary {
    NSMutableData *result=[NSMutableData data];
    for(NSString *key in dictionary) {
        if(![key isKindOfClass:NSString.class]||[key rangeOfString:@"="].location!=NSNotFound)return nil;
        NSData *name=[key dataUsingEncoding:NSUTF8StringEncoding],*value=dictionary[key];
        if(!name.length||![value isKindOfClass:NSData.class]||name.length+value.length+1>255)return nil;
        uint8_t n=name.length+value.length+1,equal='=';[result appendBytes:&n length:1];[result appendData:name];[result appendBytes:&equal length:1];[result appendData:value];
    }
    return result;
}
- (void)dealloc {_delegate=nil;[self stopMonitoring];[self stop];[_domain release];[_type release];[_name release];[_hostName release];[_addresses release];[_TXTRecordData release];[_schedules release];[super dealloc];}
@end
@implementation NSNetServiceBrowser {
    __weak id<NSNetServiceBrowserDelegate> _delegate;BOOL _includesPeerToPeer;
    NSMutableArray *_schedules;NSMutableDictionary *_services,*_domains,*_sources;MineDNSOperation *_task;
}
@synthesize delegate=_delegate,includesPeerToPeer=_includesPeerToPeer;
- (instancetype)init {
    if((self=[super init])) {_schedules=[NSMutableArray new];_services=[NSMutableDictionary new];_domains=[NSMutableDictionary new];_sources=[NSMutableDictionary new];addSchedule(_schedules,nil,NSRunLoop.currentRunLoop,NSDefaultRunLoopMode);}
    return self;
}
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode {@synchronized(self) {addSchedule(_schedules,_task,loop,mode);}}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode {@synchronized(self) {removeSchedule(_schedules,loop,mode);}}
- (void)searchForServicesOfType:(NSString *)type inDomain:(NSString *)domain {
    if(getenv("MINE_TRACE_DNSSD"))fprintf(stderr,"mine: dnssd search type=%s owner=%p main=%d thread=%p loop=%p\n",type.UTF8String,self,NSThread.isMainThread,(void *)pthread_self(),NSRunLoop.currentRunLoop);
    [self mineSearch:MINE_DNSSD_BROWSE type:type domain:domain];
}
- (void)searchForBrowsableDomains {
    [self mineSearch:MINE_DNSSD_BROWSE_DOMAINS type:nil domain:nil];
}
- (void)searchForRegistrationDomains {
    [self mineSearch:MINE_DNSSD_REGISTRATION_DOMAINS type:nil domain:nil];
}
- (void)mineSearch:(uint32_t)kind type:(NSString *)type domain:(NSString *)domain {
    @synchronized(self) {
        if(_task || (kind==MINE_DNSSD_BROWSE && (!type.length || !domain)) || _includesPeerToPeer) {
            NSInteger code=_task?NSNetServicesActivityInProgress:NSNetServicesBadArgumentError;
            notifyOnce(_schedules,self,@selector(mineDNSNotSearched:),errorInfo(code));return;
        }
        _task=[[MineDNSOperation alloc] initWithOwner:self schedules:_schedules];_task->kind=kind;_task->type=[type copy];_task->domain=[domain copy];
        if(![_task start]) {[_task release];_task=nil;notifyOnce(_schedules,self,@selector(mineDNSNotSearched:),errorInfo(NSNetServicesUnknownError));}
    }
}
- (void)mineDNSDeliverDomains:(NSArray *)packets operation:(MineDNSOperation *)task {
    id<NSNetServiceBrowserDelegate> delegate=[[_delegate retain] autorelease];
    BOOL sendsFind=[delegate respondsToSelector:@selector(netServiceBrowser:didFindDomain:moreComing:)];
    BOOL sendsRemove=[delegate respondsToSelector:@selector(netServiceBrowser:didRemoveDomain:moreComing:)];
    NSMutableArray *changes = [NSMutableArray array];
    for(NSData *packet in packets) {
        const mine_dnssd_event *event = packet.bytes;
        NSString *domain = dotted([NSString stringWithUTF8String:event->domain]);
        if(!domain.length) continue;
        NSString *key = domain.lowercaseString;
        NSString *source = [NSString stringWithFormat:@"%d/%u",event->interface_index,event->protocol];
        NSMutableSet *sources = _sources[key];
        if(event->kind==MINE_DNSSD_ADD) {
            if(!sources) {
                sources = [NSMutableSet set];
                _sources[key] = sources;
                _domains[key] = domain;
                if(sendsFind)[changes addObject:@[domain,@YES]];
            }
            [sources addObject:source];
        } else if(sources) {
            [sources removeObject:source];
            if(!sources.count) {
                if(sendsRemove)[changes addObject:@[_domains[key],@NO]];
                [_sources removeObjectForKey:key];
                [_domains removeObjectForKey:key];
            }
        }
    }
    for(NSUInteger index=0;index<changes.count && task==_task && delegate==_delegate;++index) {
        NSArray *change = changes[index];
        BOOL more = index+1<changes.count;
        if([change[1] boolValue])
            [delegate netServiceBrowser:self didFindDomain:change[0] moreComing:more];
        else [delegate netServiceBrowser:self didRemoveDomain:change[0] moreComing:more];
    }
}
- (void)mineDNSNotSearched:(NSDictionary *)error {if([_delegate respondsToSelector:@selector(netServiceBrowser:didNotSearch:)])[_delegate netServiceBrowser:self didNotSearch:error];}
- (void)mineDNSStopped:(id)unused {if([_delegate respondsToSelector:@selector(netServiceBrowserDidStopSearch:)])[_delegate netServiceBrowserDidStopSearch:self];}
- (void)mineDNSReceive:(MineDNSDelivery *)delivery operation:(MineDNSOperation *)task {
    const mine_dnssd_event *event=delivery->packet.bytes;
    @synchronized(self) {
        if(task!=_task)return;
        if(delivery->domainChanges) {
            [self mineDNSDeliverDomains:delivery->domainChanges operation:task];
            return;
        }
        if(event->kind==MINE_DNSSD_READY) {if([_delegate respondsToSelector:@selector(netServiceBrowserWillSearch:)])[_delegate netServiceBrowserWillSearch:self];}
        else if(event->kind==MINE_DNSSD_ERROR) {
            // Retire this operation before client code can start another search.
            _task=nil;[task cancel];[task autorelease];
            [_services removeAllObjects];[_domains removeAllObjects];[_sources removeAllObjects];
            if([_delegate respondsToSelector:@selector(netServiceBrowser:didNotSearch:)])[_delegate netServiceBrowser:self didNotSearch:errorInfo(NSNetServicesUnknownError)];
        }
        else if(event->kind==MINE_DNSSD_ADD || event->kind==MINE_DNSSD_REMOVE) {
            NSString *name=[NSString stringWithUTF8String:event->name],*type=dotted([NSString stringWithUTF8String:event->type]),*domain=dotted([NSString stringWithUTF8String:event->domain]);
            NSArray *key=@[name.lowercaseString,type.lowercaseString,domain.lowercaseString];
            NSString *source=[NSString stringWithFormat:@"%d/%u",event->interface_index,event->protocol];
            NSMutableSet *sources=_sources[key];NSNetService *service=_services[key];
            if(event->kind==MINE_DNSSD_ADD) {
                BOOL first=!service;
                if(first) {service=[[[NSNetService alloc] initWithDomain:domain type:type name:name] autorelease];_services[key]=service;sources=[NSMutableSet set];_sources[key]=sources;}
                [sources addObject:source];
                if(first && [_delegate respondsToSelector:@selector(netServiceBrowser:didFindService:moreComing:)])[_delegate netServiceBrowser:self didFindService:service moreComing:NO];
            } else if(service) {
                [sources removeObject:source];
                if(!sources.count) {
                    [service retain];[_sources removeObjectForKey:key];[_services removeObjectForKey:key];
                    if([_delegate respondsToSelector:@selector(netServiceBrowser:didRemoveService:moreComing:)])[_delegate netServiceBrowser:self didRemoveService:service moreComing:NO];
                    [service release];
                }
            }
        }
    }
}
- (void)stop {
    MineDNSOperation *task=nil;@synchronized(self) {task=_task;_task=nil;[_services removeAllObjects];[_domains removeAllObjects];[_sources removeAllObjects];}
    if(task) {[task cancel];[task release];if(_delegate)notifyOnce(_schedules,self,@selector(mineDNSStopped:),nil);}
}
- (void)dealloc {_delegate=nil;[self stop];[_schedules release];[_services release];[_domains release];[_sources release];[super dealloc];}
@end
