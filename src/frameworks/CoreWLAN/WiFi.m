// SPDX-License-Identifier: MIT
#import <CoreWLAN/CoreWLAN.h>
#include <mine/wifi_abi.h>
#include <pthread.h>
#include <stdlib.h>

_Static_assert(sizeof(mine_wifi_interface) == 44, "Wi-Fi host/guest ABI");
_Static_assert((int)kCWInterfaceModeHostAP == MINE_WIFI_MODE_AP &&
               (int)kCWPHYMode11be == MINE_WIFI_PHY_11BE, "Wi-Fi mode ABI");

@interface CWChannel () {
    NSInteger _channelNumber;
    CWChannelBand _channelBand;
}
- (instancetype)mine_initWithFrequency:(uint32_t)frequency;
@end

@implementation CWChannel
- (instancetype)mine_initWithFrequency:(uint32_t)frequency {
    self = [super init];
    if (!self)
        return nil;
    if (frequency == 2484) {
        _channelNumber = 14;
        _channelBand = kCWChannelBand2GHz;
    } else if (frequency >= 2412 && frequency <= 2472 && (frequency - 2407) % 5 == 0) {
        _channelNumber = (frequency - 2407) / 5;
        _channelBand = kCWChannelBand2GHz;
    } else if (frequency >= 4910 && frequency <= 4980 && frequency % 5 == 0) {
        _channelNumber = (frequency - 4000) / 5;
        _channelBand = kCWChannelBand5GHz;
    } else if (frequency >= 5005 && frequency <= 5895 && frequency % 5 == 0) {
        _channelNumber = (frequency - 5000) / 5;
        _channelBand = kCWChannelBand5GHz;
    } else if (frequency == 5935) {
        _channelNumber = 2;
        _channelBand = kCWChannelBand6GHz;
    } else if (frequency >= 5955 && frequency <= 7115 && (frequency - 5950) % 5 == 0) {
        _channelNumber = (frequency - 5950) / 5;
        _channelBand = kCWChannelBand6GHz;
    } else {
        [self release];
        return nil;
    }
    return self;
}
- (NSInteger)channelNumber { return _channelNumber; }
- (CWChannelBand)channelBand { return _channelBand; }
@end

@interface CWInterface () {
    NSString *_name;
}
- (instancetype)mine_initWithName:(NSString *)name;
@end

static mine_wifi_interface currentState(NSString *interfaceName) {
    mine_wifi_interface state = {0};
    const char *name = [interfaceName UTF8String];
    if (name)
        mine_host_wifi_interfaces(name, &state, 1);
    return state;
}

@implementation CWInterface
- (instancetype)mine_initWithName:(NSString *)name {
    self = [super init];
    if (self)
        _name = [name copy];
    return self;
}
- (void)dealloc {
    [_name release];
    [super dealloc];
}
- (NSString *)interfaceName { return _name; }
- (NSString *)ssid { return nil; }
- (NSData *)ssidData { return nil; }
- (NSString *)bssid { return nil; }
- (CWInterfaceMode)interfaceMode { return (CWInterfaceMode)currentState(_name).mode; }
- (CWChannel *)wlanChannel {
    uint32_t frequency = currentState(_name).frequency_mhz;
    return frequency ? [[[CWChannel alloc] mine_initWithFrequency:frequency] autorelease] : nil;
}
- (NSInteger)rssiValue { return currentState(_name).signal_dbm; }
- (NSInteger)noiseMeasurement { return currentState(_name).noise_dbm; }
- (double)transmitRate { return currentState(_name).transmit_100kbps / 10.0; }
- (CWPHYMode)activePHYMode { return (CWPHYMode)currentState(_name).phy; }
- (BOOL)powerOn { return (currentState(_name).flags & MINE_WIFI_POWERED) != 0; }
@end

static CWWiFiClient *sharedClient;
static pthread_once_t sharedClientOnce = PTHREAD_ONCE_INIT;
static void createSharedClient(void) {
    sharedClient = [CWWiFiClient new];
}

static CWInterface *makeInterface(const mine_wifi_interface *state) {
    NSString *name = [NSString stringWithUTF8String:state->name];
    return name ? [[[CWInterface alloc] mine_initWithName:name] autorelease] : nil;
}

@implementation CWWiFiClient
+ (instancetype)sharedWiFiClient {
    pthread_once(&sharedClientOnce, createSharedClient);
    return sharedClient;
}
- (CWInterface *)interface {
    mine_wifi_interface state;
    return mine_host_wifi_interfaces(NULL, &state, 1) ? makeInterface(&state) : nil;
}
- (CWInterface *)interfaceWithName:(NSString *)name {
    if (!name)
        return [self interface];
    const char *utf8 = [name UTF8String];
    mine_wifi_interface state;
    return utf8 && mine_host_wifi_interfaces(utf8, &state, 1) ? makeInterface(&state) : nil;
}
- (NSArray<CWInterface *> *)interfaces {
    size_t count = mine_host_wifi_interfaces(NULL, NULL, 0);
    if (!count)
        return nil;
    mine_wifi_interface *state = calloc(count, sizeof(*state));
    if (!state)
        return nil;
    count = mine_host_wifi_interfaces(NULL, state, count);
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; ++i) {
        CWInterface *interface = makeInterface(&state[i]);
        if (interface)
            [result addObject:interface];
    }
    free(state);
    return [result count] ? [NSArray arrayWithArray:result] : nil;
}
@end
