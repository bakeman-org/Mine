/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
typedef NSInteger CBManagerState, CBPeripheralState, CBManagerAuthorization;
enum { CBManagerStateUnknown,CBManagerStateResetting,CBManagerStateUnsupported,CBManagerStateUnauthorized,
       CBManagerStatePoweredOff,CBManagerStatePoweredOn };
enum { CBPeripheralStateDisconnected,CBPeripheralStateConnecting,CBPeripheralStateConnected,CBPeripheralStateDisconnecting };
enum { CBManagerAuthorizationNotDetermined,CBManagerAuthorizationRestricted,CBManagerAuthorizationDenied,CBManagerAuthorizationAllowedAlways };
FOUNDATION_EXPORT NSString *const CBAdvertisementDataLocalNameKey,*const CBAdvertisementDataManufacturerDataKey,
    *const CBAdvertisementDataOverflowServiceUUIDsKey,*const CBAdvertisementDataServiceDataKey,
    *const CBAdvertisementDataServiceUUIDsKey,*const CBAdvertisementDataTxPowerLevelKey,
    *const CBAdvertisementDataIsConnectable,*const CBCentralManagerScanOptionAllowDuplicatesKey;
@interface CBUUID : NSObject <NSCopying>
+ (instancetype)UUIDWithString:(NSString *)value;
+ (instancetype)UUIDWithData:(NSData *)data;
+ (instancetype)UUIDWithNSUUID:(NSUUID *)value;
@property(readonly,copy) NSString *UUIDString;
@property(readonly,copy) NSData *data;
@end
@interface CBPeer : NSObject
@property(readonly,copy) NSUUID *identifier;
@end
@interface CBPeripheral : CBPeer
@property(readonly,copy) NSString *name;
@property(readonly) CBPeripheralState state;
@property(weak) id delegate;
@end
@class CBCentralManager,CBPeripheralManager;
@protocol CBCentralManagerDelegate <NSObject>
- (void)centralManagerDidUpdateState:(CBCentralManager *)central;
@optional
- (void)centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)peripheral
     advertisementData:(NSDictionary *)advertisement RSSI:(NSNumber *)rssi;
- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral;
- (void)centralManager:(CBCentralManager *)central didFailToConnectPeripheral:(CBPeripheral *)peripheral error:(NSError *)error;
- (void)centralManager:(CBCentralManager *)central didDisconnectPeripheral:(CBPeripheral *)peripheral error:(NSError *)error;
@end
@protocol CBPeripheralManagerDelegate <NSObject>
- (void)peripheralManagerDidUpdateState:(CBPeripheralManager *)manager;
@end
@interface CBManager : NSObject
@property(readonly) CBManagerState state;
+ (CBManagerAuthorization)authorization;
@end
@interface CBCentralManager : CBManager
@property(weak) id<CBCentralManagerDelegate> delegate;
@property(readonly,getter=isScanning) BOOL scanning;
- (instancetype)initWithDelegate:(id<CBCentralManagerDelegate>)delegate queue:(dispatch_queue_t)queue;
- (instancetype)initWithDelegate:(id<CBCentralManagerDelegate>)delegate queue:(dispatch_queue_t)queue options:(NSDictionary *)options;
- (void)scanForPeripheralsWithServices:(NSArray *)services options:(NSDictionary *)options;
- (void)stopScan;
- (NSArray *)retrievePeripheralsWithIdentifiers:(NSArray *)identifiers;
- (NSArray *)retrieveConnectedPeripheralsWithServices:(NSArray *)services;
- (void)connectPeripheral:(CBPeripheral *)peripheral options:(NSDictionary *)options;
- (void)cancelPeripheralConnection:(CBPeripheral *)peripheral;
@end
@interface CBPeripheralManager : CBManager
@property(weak) id<CBPeripheralManagerDelegate> delegate;
- (instancetype)initWithDelegate:(id<CBPeripheralManagerDelegate>)delegate queue:(dispatch_queue_t)queue;
- (instancetype)initWithDelegate:(id<CBPeripheralManagerDelegate>)delegate queue:(dispatch_queue_t)queue options:(NSDictionary *)options;
@end
