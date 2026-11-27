/* SPDX-License-Identifier: MIT -- public Carbon/CF time conversion ABI. */
#pragma once
#include <CoreServices/Files.h>
#include <CoreFoundation/CFDate.h>
enum { kUTCUnderflowErr=-8850, kUTCOverflowErr=-8851, kIllegalClockValueErr=-8852 };
#ifdef __cplusplus
extern "C" {
#endif
OSStatus UCConvertCFAbsoluteTimeToSeconds(CFAbsoluteTime time, uint32_t *seconds);
OSStatus UCConvertSecondsToCFAbsoluteTime(uint32_t seconds, CFAbsoluteTime *time);
OSStatus UCConvertCFAbsoluteTimeToUTCDateTime(CFAbsoluteTime time, UTCDateTime *date);
OSStatus UCConvertUTCDateTimeToCFAbsoluteTime(const UTCDateTime *date, CFAbsoluteTime *time);
#ifdef __cplusplus
}
#endif
