/* SPDX-License-Identifier: MIT */
#import <CoreMIDI/CoreMIDI.h>
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <mine/midi.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
const CFStringRef kMIDIPropertyDisplayName=(CFStringRef)@"displayName",kMIDIPropertyName=(CFStringRef)@"name",
    kMIDIPropertyManufacturer=(CFStringRef)@"manufacturer",kMIDIPropertyDriverVersion=(CFStringRef)@"driverVersion",
    kMIDIPropertyUniqueID=(CFStringRef)@"uniqueID";

MIDIPacket *MIDIPacketListInit(MIDIPacketList *list) {
    if (!list) return NULL;
    list->numPackets=0;return list->packet;
}
MIDIPacket *MIDIPacketListAdd(MIDIPacketList *list,ByteCount size,MIDIPacket *current,MIDITimeStamp time,
                              ByteCount count,const Byte *bytes) {
    if (!list || !current || (!bytes && count) || count>UINT16_MAX) return NULL;
    uintptr_t base=(uintptr_t)list,marker=(uintptr_t)current;
    if (size<offsetof(MIDIPacketList,packet) || marker<base || marker-base>size ||
        (list->numPackets && size-(marker-base)<offsetof(MIDIPacket,data))) return NULL;
    MIDIPacket *next=list->numPackets?MIDIPacketNext(current):list->packet;
    uintptr_t offset=(uintptr_t)next-base;
    if (offset>size || size-offset<offsetof(MIDIPacket,data)+count || list->numPackets==UINT32_MAX) return NULL;
    next->timeStamp=time;next->length=count;if (count) memcpy(next->data,bytes,count);list->numPackets++;
    return next;
}
@interface MineMIDIPort : NSObject {
@public MIDIReadProc reader;void *context;unsigned backend;
    MIDIClientRef owner;NSString *name;NSMutableDictionary *sources;dispatch_source_t events;
}
- (void)pump;
@end
@implementation MineMIDIPort
- (void)pump {
    @autoreleasepool {
        size_t capacity=UINT16_MAX+offsetof(MIDIPacketList,packet)+offsetof(MIDIPacket,data);
        MIDIPacketList *list=malloc(capacity);if (!list) return;
        MIDIPacket *packet=list->packet;
        for (;;) {
            unsigned source=0;int n=mine_midi_receive(backend,&source,packet->data,UINT16_MAX);if (n<=0) break;
            NSNumber *ref;
            @synchronized(self) {ref=[sources[@(source)] retain];}
            if (ref) {
                list->numPackets=1;packet->length=(uint16_t)n;packet->timeStamp=mach_absolute_time();
                reader(list,context,(void *)(uintptr_t)ref.unsignedLongLongValue);[ref release];
            }
        }
        free(list);
    }
}
- (void)dealloc {
    if (events) {dispatch_source_cancel(events);dispatch_release(events);}
    else if (backend) mine_midi_close(backend);
    [name release];[sources release];[super dealloc];
}
@end
@interface MineMIDIClient : NSObject {
@public NSString *name;MIDINotifyProc callback;void *context;dispatch_source_t timer;NSArray *last;
}
@end
static NSMutableDictionary *objects;
static uint32_t nextID=0x40000000;
static uint32_t publish(id object) {
    @synchronized(MineMIDIClient.class) {
        if (!objects) objects=[NSMutableDictionary new];
        uint32_t token=nextID++;objects[@(token)]=object;return token;
    }
}
static id lookup(uint32_t token,Class type) {
    @synchronized(MineMIDIClient.class) {
        id object=objects[@(token)];
        return [object isKindOfClass:type] ? [[object retain] autorelease] : nil;
    }
}
static NSArray *endpoints(BOOL source) {
    unsigned capacity=16;
    for (;;) {
        NSMutableData *buffer=[NSMutableData dataWithLength:(size_t)capacity*sizeof(struct mine_midi_endpoint)];
        struct mine_midi_endpoint *rows=buffer.mutableBytes;
        int count=mine_midi_endpoints(source,rows,capacity);if (count<0) return @[];
        if ((unsigned)count>capacity) {capacity=count;continue;}
        NSMutableArray *result=[NSMutableArray arrayWithCapacity:count];
        for (int i=0;i<count;i++)
            [result addObject:@{@"id":@(rows[i].id),@"name":[NSString stringWithUTF8String:rows[i].name] ?: @"",
                                @"manufacturer":[NSString stringWithUTF8String:rows[i].manufacturer] ?: @""}];
        return result;
    }
}
@implementation MineMIDIClient
- (void)observe {
    if (!callback) return;
    last=[@[endpoints(YES),endpoints(NO)] retain];
    timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_global_queue(0,0));if (!timer) return;
    __weak MineMIDIClient *weak=self;
    dispatch_source_set_event_handler(timer,^{@autoreleasepool {
        MineMIDIClient *client=[weak retain];if (!client) return;
        NSArray *current=@[endpoints(YES),endpoints(NO)];
        if (![current isEqual:client->last]) {
            [client->last release];client->last=[current retain];
            MIDINotification note={1,sizeof(note)}; client->callback(&note,client->context);
        }
        [client release];
    }});
    dispatch_source_set_timer(timer,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),NSEC_PER_SEC,NSEC_PER_SEC/5);dispatch_resume(timer);
}
- (void)dealloc {if(timer){dispatch_source_cancel(timer);dispatch_release(timer);}[last release];[name release];[super dealloc];}
@end
OSStatus MIDIClientCreate(CFStringRef name,MIDINotifyProc callback,void *context,MIDIClientRef *out) {
    if (!out || ![(id)name isKindOfClass:NSString.class]) return -50;
    @autoreleasepool {
        MineMIDIClient *client=[MineMIDIClient new];client->name=[(id)name copy];client->callback=callback;client->context=context;
        *out=publish(client);[client observe];[client release];return 0;
    }
}
OSStatus MIDIClientDispose(MIDIClientRef idNumber) {
    @synchronized(MineMIDIClient.class) {
        if (![objects[@(idNumber)] isKindOfClass:MineMIDIClient.class]) return kMIDIInvalidClient;
        for (NSNumber *key in objects.allKeys) {
            MineMIDIPort *port=objects[key];
            if ([port isKindOfClass:MineMIDIPort.class] && port->owner==idNumber) [objects removeObjectForKey:key];
        }
        [objects removeObjectForKey:@(idNumber)];return 0;
    }
}
static MIDIEndpointRef endpointAt(BOOL source,ItemCount index) {
    @autoreleasepool {NSArray *all=endpoints(source);return index<all.count ? [all[index][@"id"] unsignedIntValue] : 0;}
}
ItemCount MIDIGetNumberOfSources(void) {@autoreleasepool {return endpoints(YES).count;}}
ItemCount MIDIGetNumberOfDestinations(void) {@autoreleasepool {return endpoints(NO).count;}}
MIDIEndpointRef MIDIGetSource(ItemCount index) {return endpointAt(YES,index);}
MIDIEndpointRef MIDIGetDestination(ItemCount index) {return endpointAt(NO,index);}
static NSDictionary *endpointDetails(MIDIObjectRef object) {
    for (int source=0;source<2;source++) for (NSDictionary *row in endpoints(source))
        if ([row[@"id"] unsignedIntValue]==object) return row;
    return nil;
}
OSStatus MIDIObjectGetStringProperty(MIDIObjectRef idNumber,CFStringRef key,CFStringRef *out) {
    if (!out || !key) return -50;*out=NULL;
    @autoreleasepool {
        NSDictionary *record=endpointDetails(idNumber);NSString *value=nil;
        if ([(id)key isEqual:(id)kMIDIPropertyDisplayName] || [(id)key isEqual:(id)kMIDIPropertyName]) {
            value=record[@"name"];
            if (!value) {MineMIDIClient *client=lookup(idNumber,MineMIDIClient.class);MineMIDIPort *port=lookup(idNumber,MineMIDIPort.class);
                         value=client?client->name:port?port->name:nil;}
        } else if ([(id)key isEqual:(id)kMIDIPropertyManufacturer]) value=record[@"manufacturer"];
        else return kMIDIUnknownProperty;
        if (!value) return kMIDIObjectNotFound;*out=(CFStringRef)[value copy];return 0;
    }
}
OSStatus MIDIObjectGetIntegerProperty(MIDIObjectRef idNumber,CFStringRef key,int32_t *out) {
    if (!out || !key) return -50;
    if (![(id)key isEqual:(id)kMIDIPropertyUniqueID]) return kMIDIUnknownProperty;
    if (!endpointDetails(idNumber) && !lookup(idNumber,MineMIDIClient.class) && !lookup(idNumber,MineMIDIPort.class)) return kMIDIObjectNotFound;
    *out=(int32_t)idNumber;return 0;
}
static OSStatus createPort(MIDIClientRef client,CFStringRef name,MIDIReadProc callback,void *context,MIDIPortRef *out) {
    if (!out || ![(id)name isKindOfClass:NSString.class]) return -50;*out=0;
    @autoreleasepool {
        @synchronized(MineMIDIClient.class) {
            if (![objects[@(client)] isKindOfClass:MineMIDIClient.class]) return kMIDIInvalidClient;
            MineMIDIPort *port=[[[MineMIDIPort alloc] init] autorelease];
            int fd=-1;port->backend=mine_midi_open([(id)name UTF8String],!!callback,&fd);
            if (!port->backend) return kMIDINotPermitted;
            port->name=[(id)name copy];port->owner=client;port->context=context;port->reader=callback;
            if (callback) {
                port->sources=[NSMutableDictionary new];
                port->events=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,fd,0,dispatch_get_global_queue(0,0));
                if (!port->events) return kMIDINotPermitted;
                __weak MineMIDIPort *weak=port;unsigned backend=port->backend;
                dispatch_source_set_event_handler(port->events,^{[weak pump];});
                dispatch_source_set_cancel_handler(port->events,^{mine_midi_close(backend);});
                dispatch_resume(port->events);
            }
            *out=publish(port);return 0;
        }
    }
}
OSStatus MIDIInputPortCreate(MIDIClientRef c,CFStringRef n,MIDIReadProc cb,void *ctx,MIDIPortRef *o) {return cb?createPort(c,n,cb,ctx,o):-50;}
OSStatus MIDIOutputPortCreate(MIDIClientRef c,CFStringRef n,MIDIPortRef *o) {return createPort(c,n,NULL,NULL,o);}
OSStatus MIDIPortDispose(MIDIPortRef token) {
    @synchronized(MineMIDIClient.class) {
        if (![objects[@(token)] isKindOfClass:MineMIDIPort.class]) return kMIDIInvalidPort;
        [objects removeObjectForKey:@(token)];return 0;
    }
}
OSStatus MIDIPortConnectSource(MIDIPortRef token,MIDIEndpointRef source,void *context) {
    MineMIDIPort *port=lookup(token,MineMIDIPort.class);if (!port || !port->reader) return kMIDIInvalidPort;
    @synchronized(port) {
        if (!port->sources[@(source)] && mine_midi_connect(port->backend,source,1)) return kMIDIUnknownEndpoint;
        port->sources[@(source)]=@((uintptr_t)context);return 0;
    }
}
OSStatus MIDIPortDisconnectSource(MIDIPortRef token,MIDIEndpointRef source) {
    MineMIDIPort *port=lookup(token,MineMIDIPort.class);if (!port || !port->reader) return kMIDIInvalidPort;
    @synchronized(port) {
        if (!port->sources[@(source)] || mine_midi_connect(port->backend,source,0)) return kMIDINoConnection;
        [port->sources removeObjectForKey:@(source)];return 0;
    }
}
OSStatus MIDISend(MIDIPortRef token,MIDIEndpointRef destination,const MIDIPacketList *list) {
    MineMIDIPort *port=lookup(token,MineMIDIPort.class);if (!port || port->reader) return kMIDIInvalidPort;
    if (!list) return -50;
    const MIDIPacket *event=list->packet;
    for (unsigned i=0;i<list->numPackets;i++,event=MIDIPacketNext(event))
        if (mine_midi_send(port->backend,destination,event->timeStamp,event->data,event->length)) return kMIDIUnknownEndpoint;
    return 0;
}
