// SPDX-License-Identifier: MIT
#ifndef MINE_COREWLAN_H
#define MINE_COREWLAN_H

#import <Foundation/Foundation.h>

typedef enum CWInterfaceMode : NSInteger {
    kCWInterfaceModeNone = 0,
    kCWInterfaceModeStation = 1,
    kCWInterfaceModeIBSS = 2,
    kCWInterfaceModeHostAP = 3,
} CWInterfaceMode;

typedef enum CWPHYMode : NSInteger {
    kCWPHYModeNone = 0,
    kCWPHYMode11a = 1,
    kCWPHYMode11b = 2,
    kCWPHYMode11g = 3,
    kCWPHYMode11n = 4,
    kCWPHYMode11ac = 5,
    kCWPHYMode11ax = 6,
    kCWPHYMode11be = 7,
} CWPHYMode;

typedef enum CWChannelBand : NSInteger {
    kCWChannelBandUnknown = 0,
    kCWChannelBand2GHz = 1,
    kCWChannelBand5GHz = 2,
    kCWChannelBand6GHz = 3,
} CWChannelBand;

@interface CWChannel : NSObject
@property(readonly) NSInteger channelNumber;
@property(readonly) CWChannelBand channelBand;
@end

@interface CWInterface : NSObject
@property(readonly, copy) NSString *interfaceName;
/* The host bridge does not yet expose the associated network name or BSSID.
 * Return nil rather than raising for guests that query these opportunistically. */
@property(readonly, copy) NSString *ssid;
@property(readonly, copy) NSData *ssidData;
@property(readonly, copy) NSString *bssid;
@property(readonly) CWInterfaceMode interfaceMode;
@property(readonly) CWChannel *wlanChannel;
@property(readonly) NSInteger rssiValue;
@property(readonly) NSInteger noiseMeasurement;
@property(readonly) double transmitRate;
@property(readonly) CWPHYMode activePHYMode;
@property(readonly) BOOL powerOn;
@end

@interface CWWiFiClient : NSObject
+ (instancetype)sharedWiFiClient;
- (CWInterface *)interface;
- (CWInterface *)interfaceWithName:(NSString *)interfaceName;
- (NSArray<CWInterface *> *)interfaces;
@end

#endif
