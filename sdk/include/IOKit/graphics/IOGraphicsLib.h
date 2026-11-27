/* SPDX-License-Identifier: MIT -- public IODisplay parameter query subset. */
#pragma once
#include <IOKit/IOKitLib.h>
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kDisplayBrightness;
enum { kIODisplayMatchingInfo = 0x100, kIODisplayOnlyPreferredName = 0x200, kIODisplayNoProductName = 0x400 };
CFDictionaryRef IODisplayCreateInfoDictionary(io_service_t framebuffer, IOOptionBits options);
IOReturn IODisplayGetFloatParameter(io_service_t service, IOOptionBits options, CFStringRef parameterName, float *value);
#ifdef __cplusplus
}
#endif
