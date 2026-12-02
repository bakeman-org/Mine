/* SPDX-License-Identifier: MIT */
#import <IOBluetooth/IOBluetooth.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <mine/bluetooth.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

extern NSArray *mineBluetoothObjects(int *);
static IOReturn failure(int code) {
    if (!code) return kIOReturnSuccess;
    if (code==-EINVAL) return kIOReturnBadArgument;
    if (code==-ENOENT) return kIOReturnNotFound;
    if (code==-ENOMEM) return kIOReturnNoMemory;
    if (code==-ENODEV) return kIOReturnNoDevice;
    return (IOReturn)0xe00002bc;
}
static NSDictionary *controller(void) {
    NSDictionary *first=nil;
    for (NSDictionary *entry in mineBluetoothObjects(NULL)) if ([entry[@"Kind"] isEqual:@"org.bluez.Adapter1"]) {
        if ([entry[@"Powered"] boolValue]) return entry;
        if (!first) first=entry;
    }
    return first;
}
@implementation IOBluetoothHostController
+ (instancetype)defaultController {return controller() ? [[[self alloc] init] autorelease] : nil;}
- (NSString *)addressAsString {return controller()[@"Address"];}
- (NSString *)nameAsString {return controller()[@"Alias"];}
- (int)powerState {return [controller()[@"Powered"] boolValue]?1:0;}
- (BluetoothClassOfDevice)classOfDevice {return [controller()[@"Class"] unsignedIntValue];}
@end
@implementation IOBluetoothSDPUUID { NSData *_bytes; }
+ (instancetype)uuidWithBytes:(const void *)ptr length:(unsigned)n {
    if (!ptr || (n!=2 && n!=4 && n!=16)) return nil;
    IOBluetoothSDPUUID *uuid=[[[self alloc] init] autorelease];uuid->_bytes=[[NSData alloc] initWithBytes:ptr length:n];return uuid;
}
+ (instancetype)uuid16:(uint16_t)n {const uint8_t bytes[]={n>>8,n};return [self uuidWithBytes:bytes length:2];}
+ (instancetype)uuid32:(uint32_t)n {const uint8_t bytes[]={n>>24,n>>16,n>>8,n};return [self uuidWithBytes:bytes length:4];}
- (NSData *)canonical {
    if (_bytes.length==16) return _bytes;
    uint8_t bytes[]={0,0,0,0,0,0,0x10,0,0x80,0,0,0x80,0x5f,0x9b,0x34,0xfb};
    memcpy(bytes+4-_bytes.length,_bytes.bytes,_bytes.length);return [NSData dataWithBytes:bytes length:16];
}
- (instancetype)getUUIDWithLength:(unsigned)length {
    if (length==self.length) return self;
    NSData *full=self.canonical;
    if (length==16) return [IOBluetoothSDPUUID uuidWithBytes:full.bytes length:16];
    CBUUID *shorter=[CBUUID UUIDWithData:full];
    if (length==2 && shorter.data.length!=2) return nil;
    if (length!=2 && (length!=4 || shorter.data.length>4)) return nil;
    return [IOBluetoothSDPUUID uuidWithBytes:(const uint8_t *)full.bytes+4-length length:length];
}
- (NSUInteger)hash {return self.canonical.hash;}
- (BOOL)isEqual:(id)other {return [other isKindOfClass:IOBluetoothSDPUUID.class] && [self.canonical isEqual:[other canonical]];}
- (id)copyWithZone:(NSZone *)zone {(void)zone;return [self retain];}
- (const void *)bytes {return _bytes.bytes;}
- (NSUInteger)length {return _bytes.length;}
- (void)dealloc {[_bytes release];[super dealloc];}
@end
@interface IOBluetoothDevice (MineDevice)
+ (instancetype)fromRecord:(NSDictionary *)record;
@end
@interface IOBluetoothSDPServiceRecord (MineRecord)
- (instancetype)initForAddress:(NSString *)address uuid:(NSString *)uuid;
@end
@interface IOBluetoothChannel (MineChannel)
- (IOReturn)openDevice:(IOBluetoothDevice *)device port:(unsigned)port delegate:(id)delegate;
- (unsigned)portNumber;
@end
@implementation IOBluetoothDevice { NSString *_address; BluetoothDeviceAddress _bytes; }
+ (instancetype)deviceWithAddressString:(NSString *)input {
    NSString *value=[[input stringByReplacingOccurrencesOfString:@"-" withString:@":"] uppercaseString];
    if (value.length!=17) return nil;
    BluetoothDeviceAddress bytes;
    for (int i=0;i<6;i++) {
        NSString *part=[value substringWithRange:NSMakeRange(3*i,2)];
        const char *digits=part.UTF8String;
        if (strspn(digits,"0123456789ABCDEF")!=2 || (i<5 && [value characterAtIndex:3*i+2]!=':')) return nil;
        bytes.data[i]=(uint8_t)strtoul(digits,NULL,16);
    }
    IOBluetoothDevice *out=[[[self alloc] init] autorelease];out->_address=[value copy];out->_bytes=bytes;return out;
}
+ (instancetype)deviceWithAddress:(const BluetoothDeviceAddress *)a {
    if (!a) return nil;const uint8_t *b=a->data;
    return [self deviceWithAddressString:[NSString stringWithFormat:@"%02X:%02X:%02X:%02X:%02X:%02X",b[0],b[1],b[2],b[3],b[4],b[5]]];
}
+ (instancetype)fromRecord:(NSDictionary *)record {return [self deviceWithAddressString:record[@"Address"]];}
+ (NSArray *)pairedDevices {
    NSMutableArray *found=[NSMutableArray array];
    for (NSDictionary *record in mineBluetoothObjects(NULL)) if ([record[@"Paired"] boolValue]) {
        IOBluetoothDevice *peer=[self fromRecord:record];if (peer) [found addObject:peer];
    }
    return found;
}
- (NSDictionary *)record {
    for (NSDictionary *entry in mineBluetoothObjects(NULL)) if ([entry[@"Kind"] isEqual:@"org.bluez.Device1"] && [_address isEqual:entry[@"Address"]]) return entry;
    return nil;
}
- (const BluetoothDeviceAddress *)address {return &_bytes;}
- (NSString *)addressString {return _address;}
- (NSString *)name {NSDictionary *entry=self.record;return entry[@"Name"] ?: entry[@"Alias"];}
- (BOOL)isConnected {return [self.record[@"Connected"] boolValue];}
- (BOOL)isPaired {return [self.record[@"Paired"] boolValue];}
- (BluetoothClassOfDevice)classOfDevice {return [self.record[@"Class"] unsignedIntValue];}
- (NSArray *)services {
    NSMutableArray *values=[NSMutableArray array];
    for (NSString *uuid in self.record[@"UUIDs"]) [values addObject:[[[IOBluetoothSDPServiceRecord alloc] initForAddress:_address uuid:uuid] autorelease]];
    return values;
}
- (IOBluetoothSDPServiceRecord *)getServiceRecordForUUID:(IOBluetoothSDPUUID *)uuid {
    if (![uuid isKindOfClass:IOBluetoothSDPUUID.class]) return nil;
    NSString *target=[[[NSUUID alloc] initWithUUIDBytes:uuid.canonical.bytes] autorelease].UUIDString;
    for (NSString *value in self.record[@"UUIDs"]) if ([value caseInsensitiveCompare:target]==NSOrderedSame)
        return [[[IOBluetoothSDPServiceRecord alloc] initForAddress:_address uuid:value] autorelease];
    return nil;
}
- (IOReturn)performSDPQuery:(id)target {
    if (!target) return kIOReturnBadArgument;
    dispatch_async(dispatch_get_global_queue(0,0),^{
        @autoreleasepool {
            NSDictionary *entry=self.record;
            IOReturn status=entry ? kIOReturnSuccess : kIOReturnNoDevice;
            if (entry && ![entry[@"ServicesResolved"] boolValue]) status=failure(mine_bt_operation(MINE_BT_CONNECT,[entry[@"Path"] UTF8String],NULL,0));
            dispatch_async(dispatch_get_main_queue(),^{
                SEL s=@selector(sdpQueryComplete:status:);if ([target respondsToSelector:s]) ((void(*)(id,SEL,id,IOReturn))[target methodForSelector:s])(target,s,self,status);
            });
        }
    });return kIOReturnSuccess;
}
- (IOReturn)openRFCOMMChannelAsync:(IOBluetoothRFCOMMChannel **)out withChannelID:(BluetoothRFCOMMChannelID)n delegate:(id)delegate {
    if (!out) return kIOReturnBadArgument;*out=nil;if (!n || n>30) return kIOReturnBadArgument;
    IOBluetoothRFCOMMChannel *channel=[[[IOBluetoothRFCOMMChannel alloc]init] autorelease];
    IOReturn status=[channel openDevice:self port:n delegate:delegate];if (!status) *out=channel;return status;
}
- (IOReturn)openL2CAPChannelAsync:(IOBluetoothL2CAPChannel **)out withPSM:(BluetoothL2CAPPSM)n delegate:(id)delegate {
    if (!out) return kIOReturnBadArgument;*out=nil;if ((n&0x101)!=1) return kIOReturnBadArgument;
    IOBluetoothL2CAPChannel *channel=[[[IOBluetoothL2CAPChannel alloc]init] autorelease];
    IOReturn status=[channel openDevice:self port:n delegate:delegate];if (!status) *out=channel;return status;
}
- (void)dealloc {[_address release];[super dealloc];}
@end
@implementation IOBluetoothSDPServiceRecord { NSString *_address,*_uuid;unsigned _ports[2];BOOL _resolved; }
- (instancetype)initForAddress:(NSString *)address uuid:(NSString *)uuid {
    if ((self=[super init])) {_address=[address copy];_uuid=[uuid copy];} return self;
}
- (IOReturn)resolve {
    @synchronized(self) {
        if (_resolved) return kIOReturnSuccess;
        int status=mine_bt_service_ports(_address.UTF8String,_uuid.UTF8String,_ports);
        _resolved=status==0;return failure(status);
    }
}
- (IOReturn)getRFCOMMChannelID:(BluetoothRFCOMMChannelID *)out {if (!out)return kIOReturnBadArgument;*out=0;IOReturn e=[self resolve];if(!e)*out=_ports[0];return e ?: (*out?0:kIOReturnNotFound);}
- (IOReturn)getL2CAPPSM:(BluetoothL2CAPPSM *)out {if (!out)return kIOReturnBadArgument;*out=0;IOReturn e=[self resolve];if(!e)*out=_ports[1];return e ?: (*out?0:kIOReturnNotFound);}
- (void)dealloc {[_address release];[_uuid release];[super dealloc];}
@end

@implementation IOBluetoothDeviceInquiry {
    NSMutableArray *_found; NSMutableSet *_seen;
    NSString *_path; dispatch_source_t _timer; NSDate *_end;
}
+ (instancetype)inquiryWithDelegate:(id)delegate {IOBluetoothDeviceInquiry *inquiry=[[[self alloc]init] autorelease];inquiry.delegate=delegate;return inquiry;}
- (instancetype)init {if ((self=[super init])) {_found=[NSMutableArray new];_seen=[NSMutableSet new];_inquiryLength=10;_updateNewDeviceNames=YES;}return self;}
- (NSArray *)foundDevices {@synchronized(self) {return [[_found copy] autorelease];}}
- (void)clearFoundDevices {@synchronized(self) {[_found removeAllObjects];[_seen removeAllObjects];}}
- (void)finish:(BOOL)aborted {
    id delegate;
    @synchronized(self) {
        if (!_path) return;
        mine_bt_operation(MINE_BT_STOP,_path.UTF8String,NULL,0);
        [_path release];_path=nil;[_end release];_end=nil;
        if (_timer) { dispatch_source_cancel(_timer);dispatch_release(_timer);_timer=NULL; }
        delegate=[_delegate retain];
    }
    SEL s=@selector(deviceInquiryComplete:error:aborted:);
    if ([delegate respondsToSelector:s]) ((void(*)(id,SEL,id,IOReturn,BOOL))[delegate methodForSelector:s])(delegate,s,self,0,aborted);
    [delegate release];
}
- (void)tick {
    @autoreleasepool {
        if ([_end timeIntervalSinceNow]<=0) {[self finish:NO];return;}
        for (NSDictionary *entry in mineBluetoothObjects(NULL)) {
            NSString *address=entry[@"Address"];
            if (!entry[@"RSSI"] || !address) continue;
            IOBluetoothDevice *peer=[IOBluetoothDevice fromRecord:entry];
            @synchronized(self) {
                if (![_path isEqual:entry[@"Adapter"]] || [_seen containsObject:address] || !peer) continue;
                [_seen addObject:address];[_found addObject:peer];
            }
            id d=self.delegate;SEL s=@selector(deviceInquiryDeviceFound:device:);
            if ([d respondsToSelector:s]) ((void(*)(id,SEL,id,id))[d methodForSelector:s])(d,s,self,peer);
        }
    }
}
- (IOReturn)start {
    @synchronized(self) {
        if (_timer) return kIOReturnCannotLock;
        NSString *path=controller()[@"Path"];if (!path) return kIOReturnNoDevice;
        int status=mine_bt_operation(MINE_BT_FILTER,path.UTF8String,NULL,-1);
        if (!status) status=mine_bt_operation(MINE_BT_START,path.UTF8String,NULL,0);
        if (status) return failure(status);
        _path=[path copy];_end=[[NSDate dateWithTimeIntervalSinceNow:(_inquiryLength ?: 10)*1.28] retain];
        _timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
        if (!_timer) {[self finish:YES];return kIOReturnNoResources;}
        __weak IOBluetoothDeviceInquiry *owner=self;
        dispatch_source_set_event_handler(_timer,^{[owner tick];});
        dispatch_source_set_timer(_timer,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/3),NSEC_PER_SEC/2,NSEC_PER_SEC/10);
        dispatch_resume(_timer);
        dispatch_async(dispatch_get_main_queue(),^{
            id d=self.delegate;SEL s=@selector(deviceInquiryStarted:);
            if ([d respondsToSelector:s]) ((void(*)(id,SEL,id))[d methodForSelector:s])(d,s,self);
        });
    }
    return kIOReturnSuccess;
}
- (IOReturn)stop {[self finish:YES];return kIOReturnSuccess;}
- (void)dealloc {_delegate=nil;[self finish:YES];[_found release];[_seen release];[super dealloc];}
@end

@implementation IOBluetoothChannel {
    int _fd,_kind;unsigned _port;BOOL _closed;
    IOBluetoothDevice *_peer;dispatch_source_t _reader;dispatch_queue_t _writes;
}
- (instancetype)init {if ((self=[super init])) {_fd=-1;_writes=dispatch_queue_create("org.mine.bluetooth.write",DISPATCH_QUEUE_SERIAL);}return self;}
- (IOReturn)openDevice:(IOBluetoothDevice *)peer port:(unsigned)port delegate:(id)delegate {
    _peer=[peer retain];_port=port;_delegate=delegate;
    _kind=[self isKindOfClass:IOBluetoothRFCOMMChannel.class]?1:2;
    dispatch_async(dispatch_get_global_queue(0,0),^{
        @autoreleasepool {
            int fd=mine_bt_open_channel(self->_peer.addressString.UTF8String,self->_kind,self->_port);
            dispatch_async(dispatch_get_main_queue(),^{[self opened:fd];});
        }
    });
    return kIOReturnSuccess;
}
- (void)opened:(int)fd {
    IOReturn status=fd<0 ? failure(fd) : kIOReturnSuccess;
    @synchronized(self) {
        if (_closed) {if (fd>=0) close(fd);return;}
        if (fd>=0) {
            _reader=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,fd,0,dispatch_get_main_queue());
            if (!_reader) {close(fd);status=kIOReturnNoResources;}
            else {
                _fd=fd;
                __weak IOBluetoothChannel *owner=self;
                dispatch_source_set_event_handler(_reader,^{[owner readable];});
                dispatch_source_set_cancel_handler(_reader,^{close(fd);});
                dispatch_resume(_reader);
            }
        }
    }
    id d=self.delegate;SEL s=_kind==1?@selector(rfcommChannelOpenComplete:status:):@selector(l2capChannelOpenComplete:status:);
    if ([d respondsToSelector:s]) ((void(*)(id,SEL,id,IOReturn))[d methodForSelector:s])(d,s,self,status);
}
- (void)readable {
    uint8_t buffer[65535];ssize_t n;
    @synchronized(self) {if (_fd<0)return;n=recv(_fd,buffer,sizeof(buffer),MSG_DONTWAIT);}
    if (n<0 && (errno==EWOULDBLOCK || errno==EINTR)) return;
    if (n<=0) { [self closeChannel];return; }
    id d=self.delegate;SEL s=_kind==1?@selector(rfcommChannelData:data:length:):@selector(l2capChannelData:data:length:);
    if ([d respondsToSelector:s]) ((void(*)(id,SEL,id,void *,size_t))[d methodForSelector:s])(d,s,self,buffer,(size_t)n);
}
- (IOReturn)writeAsync:(void *)bytes length:(uint16_t)n refcon:(void *)context {
    if (!bytes && n) return kIOReturnBadArgument;
    int fd;
    @synchronized(self) {if (_fd<0) return kIOReturnNoDevice;fd=fcntl(_fd,F_DUPFD_CLOEXEC,0);}
    if (fd<0) return kIOReturnNoResources;
    NSData *data=[[NSData alloc] initWithBytes:bytes length:n];
    dispatch_async(_writes,^{
        @autoreleasepool {
            const uint8_t *p=data.bytes;size_t left=data.length;int err=0;
            while (left) {
                ssize_t count=send(fd,p,left,MSG_NOSIGNAL);
                if (count<0 && errno==EINTR) continue;
                if (count<0 && errno==EWOULDBLOCK) {
                    struct pollfd item={fd,POLLOUT,0};
                    if (poll(&item,1,5000)>0) continue;
                }
                if (count<=0) {err=errno ?: EIO;break;}
                left-=count;p+=count;
            }
            close(fd);
            dispatch_async(dispatch_get_main_queue(),^{
                id d=self.delegate;SEL s=self->_kind==1?@selector(rfcommChannelWriteComplete:refcon:status:):@selector(l2capChannelWriteComplete:refcon:status:);
                if ([d respondsToSelector:s]) ((void(*)(id,SEL,id,void *,IOReturn))[d methodForSelector:s])(d,s,self,context,failure(-err));
            });
        }
    });
    [data release];return kIOReturnSuccess;
}
- (IOReturn)closeChannel {
    BOOL connected;
    @synchronized(self) {
        if (_closed) return kIOReturnSuccess;
        _closed=YES;connected=_fd>=0;
        if (_reader) {shutdown(_fd,SHUT_RDWR);dispatch_source_cancel(_reader);dispatch_release(_reader);_reader=NULL;}
        _fd=-1;
    }
    if (connected && _delegate) dispatch_async(dispatch_get_main_queue(),^{
        id d=self.delegate;SEL s=self->_kind==1?@selector(rfcommChannelClosed:):@selector(l2capChannelClosed:);
        if ([d respondsToSelector:s]) ((void(*)(id,SEL,id))[d methodForSelector:s])(d,s,self);
    });
    return kIOReturnSuccess;
}
- (IOBluetoothDevice *)device {return _peer;}
- (IOBluetoothDevice *)getDevice {return _peer;}
- (uint16_t)getMTU {@synchronized(self) {return _fd>=0 ? mine_bt_channel_mtu(_fd,_kind) : 0;}}
- (uint16_t)outgoingMTU {return self.getMTU;}
- (unsigned)portNumber {return _port;}
- (void)dealloc {_delegate=nil;[self closeChannel];[_peer release];if (_writes) dispatch_release(_writes);[super dealloc];}
@end
@implementation IOBluetoothRFCOMMChannel
- (BluetoothRFCOMMChannelID)getChannelID {return self.portNumber;}
@end
@implementation IOBluetoothL2CAPChannel
- (BluetoothL2CAPPSM)getPSM {return self.portNumber;}
@end

IOReturn IOBluetoothPreferenceSetControllerPowerState(int state) {
    if (state != 0 && state != 1) return kIOReturnBadArgument;
    if (!controller()) return kIOReturnNoDevice;
    return kIOReturnSuccess;
}
