/* SPDX-License-Identifier: MIT -- IODisplay float parameters from the host backlight. */
#import <Foundation/Foundation.h>
#include <IOKit/graphics/IOGraphicsLib.h>
#include <mine/display_abi.h>
#include <mine/iokit_abi.h>

const CFStringRef kDisplayBrightness = (CFStringRef)@"brightness";

IOReturn IODisplayGetFloatParameter(io_service_t service, IOOptionBits options, CFStringRef parameterName, float *value) {
    if (!value || ![(id)parameterName isKindOfClass:NSString.class]) return kIOReturnBadArgument;
    *value = 0;
    if (options) return kIOReturnUnsupported;
    if (service) {
        struct mine_iokit_info info;
        if (mine_iokit_info(service, &info) || (info.flags & MINE_IOKIT_ITERATOR)) return kIOReturnNoDevice;
    }
    if (![(NSString *)parameterName isEqual:(id)kDisplayBrightness] &&
        ![(NSString *)parameterName isEqual:@"brightness"])
        return kIOReturnUnsupported;
    return mine_display_brightness(value) ? kIOReturnNoDevice : kIOReturnSuccess;
}

CFDictionaryRef IODisplayCreateInfoDictionary(io_service_t service, IOOptionBits options) {
    struct mine_iokit_display_info info;
    if (!service || mine_iokit_get_display(service, &info)) return NULL;
    NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
    if (info.has_edid) {
        dictionary[@"DisplayVendorID"] = @(info.vendor);
        dictionary[@"DisplayProductID"] = @(info.product);
        if (info.serial) dictionary[@"DisplaySerialNumber"] = @(info.serial);
    }
    if (!(options & kIODisplayMatchingInfo)) {
        dictionary[@"PixelsWide"] = @(info.pixel_width);
        dictionary[@"PixelsHigh"] = @(info.pixel_height);
        if (info.width_mm) dictionary[@"DisplayHorizontalImageSize"] = @(info.width_mm);
        if (info.height_mm) dictionary[@"DisplayVerticalImageSize"] = @(info.height_mm);
        if (info.refresh_millihz) dictionary[@"PerpendicularRefreshRate"] = @((CGFloat)info.refresh_millihz / 1000.0);
        if (info.subpixel_layout) {
            dictionary[@"DisplaySubPixelLayout"] = @(info.subpixel_layout);
            dictionary[@"DisplaySubPixelConfiguration"] = @2;  // Horizontal stripe.
        }
        if (!(options & kIODisplayNoProductName) && info.name[0]) {
            NSString *name = [NSString stringWithUTF8String:info.name];
            if (name) dictionary[@"DisplayProductName"] = @{@"en": name};
        }
    }
    return (CFDictionaryRef)[dictionary copy];
}
