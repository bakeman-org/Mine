/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <AVFoundation/AVFoundation.h>
#include <string.h>

int main(void) {
    @autoreleasepool {
        CHECK(!strcmp(AVMediaTypeAudio.UTF8String, "soun") &&
              !strcmp(AVMediaTypeVideo.UTF8String, "vide"));
        AVMediaType types[] = {AVMediaTypeAudio, AVMediaTypeVideo, AVMediaTypeMuxed};
        for (unsigned i = 0; i < 3; ++i) {
            NSArray *devices = [AVCaptureDevice devicesWithMediaType:types[i]];
            CHECK(devices);
            for (AVCaptureDevice *device in devices)
                CHECK(device.uniqueID.length && device.localizedName.length);
            AVCaptureDevice *first = devices.firstObject;
            AVCaptureDevice *selected = [AVCaptureDevice defaultDeviceWithMediaType:types[i]];
            CHECK((!first && !selected) || [first.uniqueID isEqualToString:selected.uniqueID]);
        }
    }
    puts("capture:enumerated input endpoints and default");
    return 0;
}
