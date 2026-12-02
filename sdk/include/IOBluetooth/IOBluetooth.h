/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#include <IOKit/IOReturn.h>
typedef uint8_t BluetoothRFCOMMChannelID, BluetoothHCIInquiryLength;
typedef uint16_t BluetoothL2CAPPSM;
typedef uint32_t BluetoothClassOfDevice;
typedef struct { uint8_t data[6]; } BluetoothDeviceAddress;
#ifdef __cplusplus
extern "C" {
#endif
IOReturn IOBluetoothPreferenceSetControllerPowerState(int state);
#ifdef __cplusplus
}
#endif
@class IOBluetoothDevice,IOBluetoothL2CAPChannel,IOBluetoothRFCOMMChannel,IOBluetoothSDPServiceRecord;
@interface IOBluetoothHostController : NSObject
+ (instancetype)defaultController;
@property(readonly,copy) NSString *addressAsString,*nameAsString;
@property(readonly) int powerState;
@property(readonly) BluetoothClassOfDevice classOfDevice;
@end
@interface IOBluetoothSDPUUID : NSObject <NSCopying>
+ (instancetype)uuidWithBytes:(const void *)bytes length:(unsigned)length;
+ (instancetype)uuid16:(uint16_t)value;
+ (instancetype)uuid32:(uint32_t)value;
- (instancetype)getUUIDWithLength:(unsigned)length;
@property(readonly) const void *bytes;
@property(readonly) NSUInteger length;
@end
@interface IOBluetoothDevice : NSObject
+ (NSArray *)pairedDevices;
+ (instancetype)deviceWithAddressString:(NSString *)address;
+ (instancetype)deviceWithAddress:(const BluetoothDeviceAddress *)address;
@property(readonly) const BluetoothDeviceAddress *address;
@property(readonly,copy) NSString *name,*addressString;
@property(readonly) BluetoothClassOfDevice classOfDevice;
@property(readonly,getter=isConnected) BOOL connected;
@property(readonly,getter=isPaired) BOOL paired;
@property(readonly,copy) NSArray *services;
- (IOReturn)performSDPQuery:(id)target;
- (IOBluetoothSDPServiceRecord *)getServiceRecordForUUID:(IOBluetoothSDPUUID *)uuid;
- (IOReturn)openRFCOMMChannelAsync:(IOBluetoothRFCOMMChannel **)out withChannelID:(BluetoothRFCOMMChannelID)channel delegate:(id)delegate;
- (IOReturn)openL2CAPChannelAsync:(IOBluetoothL2CAPChannel **)out withPSM:(BluetoothL2CAPPSM)psm delegate:(id)delegate;
@end
@interface IOBluetoothSDPServiceRecord : NSObject
- (IOReturn)getRFCOMMChannelID:(BluetoothRFCOMMChannelID *)channel;
- (IOReturn)getL2CAPPSM:(BluetoothL2CAPPSM *)psm;
@end
@interface IOBluetoothDeviceInquiry : NSObject
+ (instancetype)inquiryWithDelegate:(id)delegate;
@property(assign) id delegate;
@property BluetoothHCIInquiryLength inquiryLength;
@property BOOL updateNewDeviceNames;
@property(readonly,copy) NSArray *foundDevices;
- (void)clearFoundDevices;
- (IOReturn)start;
- (IOReturn)stop;
@end
@interface IOBluetoothChannel : NSObject
@property(assign) id delegate;
@property(readonly) IOBluetoothDevice *device;
- (IOBluetoothDevice *)getDevice;
- (uint16_t)getMTU;
- (uint16_t)outgoingMTU;
- (IOReturn)writeAsync:(void *)bytes length:(uint16_t)length refcon:(void *)context;
- (IOReturn)closeChannel;
@end
@interface IOBluetoothRFCOMMChannel : IOBluetoothChannel
- (BluetoothRFCOMMChannelID)getChannelID;
@end
@interface IOBluetoothL2CAPChannel : IOBluetoothChannel
- (BluetoothL2CAPPSM)getPSM;
@end
