/* SPDX-License-Identifier: MIT */
#import <CoreBluetooth/CoreBluetooth.h>
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <mine/bluetooth.h>
#include <stdlib.h>
#include <string.h>

NSString *const CBAdvertisementDataLocalNameKey=@"kCBAdvDataLocalName",
    *const CBAdvertisementDataManufacturerDataKey=@"kCBAdvDataManufacturerData",
    *const CBAdvertisementDataOverflowServiceUUIDsKey=@"kCBAdvDataOverflowServiceUUIDs",
    *const CBAdvertisementDataServiceDataKey=@"kCBAdvDataServiceData",
    *const CBAdvertisementDataServiceUUIDsKey=@"kCBAdvDataServiceUUIDs",
    *const CBAdvertisementDataTxPowerLevelKey=@"kCBAdvDataTxPowerLevel",
    *const CBAdvertisementDataIsConnectable=@"kCBAdvDataIsConnectable",
    *const CBCentralManagerScanOptionAllowDuplicatesKey=@"kCBScanOptionAllowDuplicates";

@implementation CBUUID { NSData *_value; }
+ (instancetype)UUIDWithNSUUID:(NSUUID *)uuid {
    uint8_t bytes[16]; [uuid getUUIDBytes:bytes];
    return uuid ? [self UUIDWithData:[NSData dataWithBytes:bytes length:16]] : nil;
}
+ (instancetype)UUIDWithString:(NSString *)text {
    if (![text isKindOfClass:NSString.class]) return nil;
    if (text.length!=4 && text.length!=8) {
        NSUUID *uuid=[[[NSUUID alloc] initWithUUIDString:text] autorelease];
        return uuid ? [self UUIDWithNSUUID:uuid] : nil;
    }
    const char *digits=text.UTF8String;
    uint8_t bytes[4]={0};
    for (NSUInteger i=0;i<text.length;i++) {
        char c=digits[i];
        int n=c>='0' && c<='9' ? c-'0' : c>='a' && c<='f' ? c-'a'+10 : c>='A' && c<='F' ? c-'A'+10 : -1;
        if (n<0) return nil;
        bytes[i/2]=(uint8_t)((bytes[i/2]<<4)|n);
    }
    return [self UUIDWithData:[NSData dataWithBytes:bytes length:text.length/2]];
}
+ (instancetype)UUIDWithData:(NSData *)data {
    NSUInteger n=data.length;
    if (n!=2 && n!=4 && n!=16) return nil;
    CBUUID *uuid=[[[self alloc] init] autorelease];
    const uint8_t *bytes=data.bytes;
    static const uint8_t base[]={0,0,0x10,0,0x80,0,0,0x80,0x5f,0x9b,0x34,0xfb};
    if (n==16 && !memcmp(bytes+4,base,sizeof(base))) n=4;
    if (n==4 && !bytes[0] && !bytes[1]) {bytes+=2;n=2;}
    uuid->_value=[[NSData alloc] initWithBytes:bytes length:n];
    return uuid;
}
- (NSData *)data { return _value; }
- (NSString *)UUIDString {
    const uint8_t *b=_value.bytes;
    if (_value.length==16) return [[[NSUUID alloc] initWithUUIDBytes:b] autorelease].UUIDString;
    return _value.length==4 ? [NSString stringWithFormat:@"%02X%02X%02X%02X",b[0],b[1],b[2],b[3]] :
                              [NSString stringWithFormat:@"%02X%02X",b[0],b[1]];
}
- (NSString *)fullString {
    NSString *string=self.UUIDString;
    if (string.length==36) return string;
    if (string.length==4) string=[@"0000" stringByAppendingString:string];
    return [string stringByAppendingString:@"-0000-1000-8000-00805F9B34FB"];
}
- (id)copyWithZone:(NSZone *)zone { (void)zone;return [self retain]; }
- (NSUInteger)hash { return _value.hash; }
- (BOOL)isEqual:(id)other { return other==self || ([other isKindOfClass:CBUUID.class] && [_value isEqual:[other data]]); }
- (NSString *)description { return self.UUIDString; }
- (void)dealloc { [_value release];[super dealloc]; }
@end

NSArray *mineBluetoothObjects(int *error) {
    size_t size=4096;
    for (;;) {
        if (size>UINT32_MAX) return nil;
        char *bytes=malloc(size);
        if (!bytes) {if (error) *error=-ENOMEM;return nil;}
        int length=mine_bt_snapshot(bytes,(uint32_t)size);
        if (length>0 && (size_t)length<=size) {
            NSData *data=[NSData dataWithBytesNoCopy:bytes length:(NSUInteger)length-1];
            return [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        }
        free(bytes);
        if (length<=0) {if(error) *error=length;return nil;}
        size=(size_t)length;
    }
}
#define snapshot mineBluetoothObjects
static NSDictionary *adapter(NSArray *records) {
    NSDictionary *first=nil;
    for (NSDictionary *record in records) if ([record[@"Kind"] isEqual:@"org.bluez.Adapter1"]) {
        if ([record[@"Powered"] boolValue]) return record;
        if (!first) first=record;
    }
    return first;
}
static BOOL device(NSDictionary *record) {return [record[@"Kind"] isEqual:@"org.bluez.Device1"];}
static NSUUID *identity(NSString *address) {
    if (!address.length) return nil;
    NSData *key=[[@"Mine.CoreBluetooth/" stringByAppendingString:address.uppercaseString] dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t hash[32];CC_SHA256(key.bytes,(CC_LONG)key.length,hash);
    hash[6]=(hash[6]&15)|0x80;hash[8]=(hash[8]&63)|0x80;
    return [[[NSUUID alloc] initWithUUIDBytes:hash] autorelease];
}
static NSArray *serviceUUIDs(NSDictionary *record) {
    NSMutableArray *services=[NSMutableArray array];
    for (NSString *string in record[@"UUIDs"]) {
        CBUUID *uuid=[CBUUID UUIDWithString:string]; if (uuid) [services addObject:uuid];
    }
    return services;
}
static BOOL matches(NSArray *services,NSDictionary *record) {
    if (!services.count) return YES;
    NSArray *actual=serviceUUIDs(record);
    for (CBUUID *uuid in services) if ([actual containsObject:uuid]) return YES;
    return NO;
}
static NSData *octets(NSArray *numbers) {
    if (![numbers isKindOfClass:NSArray.class]) return nil;
    NSMutableData *data=[NSMutableData dataWithLength:numbers.count];
    for (NSUInteger i=0;i<numbers.count;i++) ((uint8_t *)data.mutableBytes)[i]=[numbers[i] unsignedIntValue];
    return data;
}
static NSDictionary *advertisement(NSDictionary *entry) {
    NSMutableDictionary *data=[NSMutableDictionary dictionary];
    if (entry[@"Name"]) data[CBAdvertisementDataLocalNameKey]=entry[@"Name"];
    if (entry[@"TxPower"]) data[CBAdvertisementDataTxPowerLevelKey]=entry[@"TxPower"];
    NSArray *services=serviceUUIDs(entry);
    if (services.count) data[CBAdvertisementDataServiceUUIDsKey]=services;
    NSDictionary *manufacturer=entry[@"ManufacturerData"];
    for (NSString *company in manufacturer) {
        uint16_t idNumber=(uint16_t)company.integerValue;
        uint8_t prefix[]={(uint8_t)idNumber,(uint8_t)(idNumber>>8)};
        NSData *bytes=octets(manufacturer[company]);
        if (!bytes) continue;
        NSMutableData *payload=[NSMutableData dataWithBytes:prefix length:2];
        [payload appendData:bytes];data[CBAdvertisementDataManufacturerDataKey]=payload;break;
    }
    NSMutableDictionary *serviceData=[NSMutableDictionary dictionary];
    for (NSString *key in entry[@"ServiceData"]) {
        CBUUID *uuid=[CBUUID UUIDWithString:key];NSData *value=octets(entry[@"ServiceData"][key]);
        if (uuid && value) serviceData[uuid]=value;
    }
    if (serviceData.count) data[CBAdvertisementDataServiceDataKey]=serviceData;
    return data;
}
@implementation CBPeer { @protected NSUUID *_identifier; }
- (NSUUID *)identifier {return _identifier;}
- (instancetype)initWithIdentifier:(NSUUID *)identifier {if ((self=[super init])) _identifier=[identifier copy];return self;}
- (void)dealloc {[_identifier release];[super dealloc];}
@end
@implementation CBPeripheral { @public NSDictionary *_record; }
- (void)update:(NSDictionary *)record {@synchronized(self) {[_record release];_record=[record copy];}}
- (NSDictionary *)record {@synchronized(self) {return [[_record retain] autorelease];}}
- (NSString *)name {NSDictionary *record=self.record;return record[@"Alias"] ?: record[@"Name"];}
- (CBPeripheralState)state {return [self.record[@"Connected"] boolValue] ? CBPeripheralStateConnected : CBPeripheralStateDisconnected;}
- (void)dealloc {[_record release];[super dealloc];}
@end
@implementation CBManager
+ (CBManagerAuthorization)authorization {
    int error=0;NSArray *objects=snapshot(&error);
    return error==-EACCES ? CBManagerAuthorizationDenied : objects ? CBManagerAuthorizationAllowedAlways : CBManagerAuthorizationNotDetermined;
}
- (CBManagerState)state {
    int error=0;NSDictionary *controller=adapter(snapshot(&error));
    if (!controller) return error==-EACCES ? CBManagerStateUnauthorized : CBManagerStateUnsupported;
    return [controller[@"Powered"] boolValue] ? CBManagerStatePoweredOn : CBManagerStatePoweredOff;
}
@end
@implementation CBCentralManager {
    dispatch_queue_t _queue;dispatch_source_t _discovery;
    NSMutableDictionary *_peers,*_seen;
    NSString *_adapterPath;
    NSArray *_filter;
    BOOL _duplicates;
}
- (instancetype)initWithDelegate:(id<CBCentralManagerDelegate>)delegate queue:(dispatch_queue_t)queue {
    return [self initWithDelegate:delegate queue:queue options:nil];
}
- (instancetype)initWithDelegate:(id<CBCentralManagerDelegate>)delegate queue:(dispatch_queue_t)queue options:(NSDictionary *)options {
    (void)options;
    if ((self=[super init])) {
        _delegate=delegate;_queue=queue ?: dispatch_get_main_queue();dispatch_retain(_queue);
        _peers=[NSMutableDictionary new];_seen=[NSMutableDictionary new];
        dispatch_async(_queue,^{[self.delegate centralManagerDidUpdateState:self];});
    }
    return self;
}
- (CBPeripheral *)peer:(NSDictionary *)record {
    @synchronized(self) {
        NSString *path=record[@"Path"];
        CBPeripheral *peer=_peers[path];
        if (!peer) {
            peer=[[[CBPeripheral alloc] initWithIdentifier:identity(record[@"Address"])] autorelease];
            _peers[path]=peer;
        }
        [peer update:record];
        return peer;
    }
}
- (NSArray *)retrievePeripheralsWithIdentifiers:(NSArray *)identifiers {
    NSMutableArray *values=[NSMutableArray array];
    for (NSDictionary *record in snapshot(NULL)) if (device(record) && [identifiers containsObject:identity(record[@"Address"])])
        [values addObject:[self peer:record]];
    return values;
}
- (NSArray *)retrieveConnectedPeripheralsWithServices:(NSArray *)services {
    NSMutableArray *values=[NSMutableArray array];
    for (NSDictionary *record in snapshot(NULL)) if (device(record) && [record[@"Connected"] boolValue] && matches(services,record))
        [values addObject:[self peer:record]];
    return values;
}
- (void)discover {
    id<CBCentralManagerDelegate> delegate=self.delegate;
    if (![delegate respondsToSelector:@selector(centralManager:didDiscoverPeripheral:advertisementData:RSSI:)]) return;
    for (NSDictionary *entry in snapshot(NULL)) {
        if (!device(entry) || !entry[@"RSSI"]) continue;
        @synchronized(self) {
            if (!_discovery || ![entry[@"Adapter"] isEqual:_adapterPath] || !matches(_filter,entry)) continue;
            if (!_duplicates && _seen[entry[@"Path"]]) continue;
            _seen[entry[@"Path"]]=@YES;
        }
        [delegate centralManager:self didDiscoverPeripheral:[self peer:entry] advertisementData:advertisement(entry) RSSI:entry[@"RSSI"]];
    }
}
- (void)scanForPeripheralsWithServices:(NSArray *)services options:(NSDictionary *)options {
    @synchronized(self) {
        [self stopScan];
        NSDictionary *controller=adapter(snapshot(NULL));
        NSString *path=controller[@"Path"];if (!path) return;
        NSMutableArray *uuids=[NSMutableArray array];
        for (CBUUID *uuid in services) if ([uuid isKindOfClass:CBUUID.class]) [uuids addObject:uuid.fullString];
        _duplicates=[options[CBCentralManagerScanOptionAllowDuplicatesKey] boolValue];
        if (mine_bt_operation(MINE_BT_FILTER,path.UTF8String,[uuids componentsJoinedByString:@","].UTF8String,_duplicates) ||
            mine_bt_operation(MINE_BT_START,path.UTF8String,NULL,0)) return;
        _adapterPath=[path copy];_filter=[services copy];[_seen removeAllObjects];
        _discovery=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,_queue);
        if (!_discovery) { [self stopScan]; return; }
        __weak CBCentralManager *owner=self;
        dispatch_source_set_event_handler(_discovery,^{@autoreleasepool {[owner discover];}});
        dispatch_source_set_timer(_discovery,DISPATCH_TIME_NOW,NSEC_PER_SEC/2,NSEC_PER_SEC/10);
        dispatch_resume(_discovery);
    }
}
- (BOOL)isScanning {@synchronized(self) {return _discovery!=NULL;}}
- (void)stopScan {
    @synchronized(self) {
        if (_discovery) {dispatch_source_cancel(_discovery);dispatch_release(_discovery);_discovery=NULL;}
        if (_adapterPath) mine_bt_operation(MINE_BT_STOP,_adapterPath.UTF8String,NULL,0);
        [_adapterPath release];_adapterPath=nil;[_filter release];_filter=nil;
    }
}
- (void)connection:(CBPeripheral *)peer start:(BOOL)start {
    if (![peer isKindOfClass:CBPeripheral.class]) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        @autoreleasepool {
            NSString *path=peer.record[@"Path"];
            int status=mine_bt_operation(start?MINE_BT_CONNECT:MINE_BT_DISCONNECT,path.UTF8String,NULL,0);
            for (NSDictionary *record in snapshot(NULL)) if ([record[@"Path"] isEqual:path]) {[self peer:record];break;}
            dispatch_async(self->_queue,^{
                id<CBCentralManagerDelegate> delegate=self.delegate;
                NSError *error=status ? [NSError errorWithDomain:NSPOSIXErrorDomain code:-status userInfo:nil] : nil;
                if (!start && [delegate respondsToSelector:@selector(centralManager:didDisconnectPeripheral:error:)])
                    [delegate centralManager:self didDisconnectPeripheral:peer error:error];
                else if (start && status && [delegate respondsToSelector:@selector(centralManager:didFailToConnectPeripheral:error:)])
                    [delegate centralManager:self didFailToConnectPeripheral:peer error:error];
                else if (start && !status && [delegate respondsToSelector:@selector(centralManager:didConnectPeripheral:)])
                    [delegate centralManager:self didConnectPeripheral:peer];
            });
        }
    });
}
- (void)connectPeripheral:(CBPeripheral *)peer options:(NSDictionary *)options {(void)options;[self connection:peer start:YES];}
- (void)cancelPeripheralConnection:(CBPeripheral *)peer {[self connection:peer start:NO];}
- (void)dealloc {
    [self stopScan];[_peers release];[_seen release];if (_queue) dispatch_release(_queue);[super dealloc];
}
@end
@implementation CBPeripheralManager
- (instancetype)initWithDelegate:(id<CBPeripheralManagerDelegate>)delegate queue:(dispatch_queue_t)queue {
    return [self initWithDelegate:delegate queue:queue options:nil];
}
- (instancetype)initWithDelegate:(id<CBPeripheralManagerDelegate>)delegate queue:(dispatch_queue_t)queue options:(NSDictionary *)options {
    (void)options;
    if ((self=[super init])) { _delegate=delegate; dispatch_async(queue ?: dispatch_get_main_queue(),^{[self.delegate peripheralManagerDidUpdateState:self];}); }
    return self;
}
@end
