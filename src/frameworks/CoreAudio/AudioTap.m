/* SPDX-License-Identifier: MIT -- process tap and aggregate device stubs.
 * Real process capture is not wired into the sound backend yet; creation
 * succeeds so callers can proceed, taps yield no audio. */
#import <Foundation/Foundation.h>
#include <CoreAudio/CoreAudio.h>

OSStatus AudioHardwareCreateAggregateDevice(CFDictionaryRef description, AudioDeviceID *device) {
    (void)description;
    if (!device) return kAudioHardwareIllegalOperationError;
    *device = kAudioObjectUnknown;
    return 0;
}
OSStatus AudioHardwareDestroyAggregateDevice(AudioDeviceID device) {
    (void)device;
    return 0;
}
OSStatus AudioHardwareCreateProcessTap(CATapDescription *tap, AudioObjectID *out) {
    (void)tap;
    if (!out) return kAudioHardwareIllegalOperationError;
    *out = kAudioObjectUnknown;
    return 0;
}
OSStatus AudioHardwareDestroyProcessTap(AudioObjectID tap) {
    (void)tap;
    return 0;
}

@interface CATapDescription : NSObject
@end
@implementation CATapDescription
- (instancetype)initPrivatelyWithPID:(pid_t)pid uuid:(NSString *)uuid mixdown:(BOOL)mixdown {
    self = [super init];
    (void)pid;(void)uuid;(void)mixdown;
    return self;
}
- (instancetype)initWithStereoGlobalTapExcludingProcesses:(NSArray<NSNumber *> *)processes {
    self = [super init];
    (void)processes;
    return self;
}
- (instancetype)initWithStereoProcessTapWithPID:(pid_t)pid uuid:(NSString *)uuid {
    self = [super init];
    (void)pid;(void)uuid;
    return self;
}
- (BOOL)setMute:(BOOL)mute {
    (void)mute;
    return YES;
}
- (void)setMasterMute:(BOOL)mute {
    (void)mute;
}
- (void)setMasterTapVolume:(float)volume {
    (void)volume;
}
- (void)setStereoMixModeWithAdditionalOutputVolumes:(BOOL)mode {
    (void)mode;
}
@end
