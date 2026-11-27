/* SPDX-License-Identifier: MIT -- independently implemented epoch conversions. */
#include <CoreServices/DateTimeUtils.h>
#include <math.h>
#include <stdint.h>

/* Seconds from 1904-01-01 to 2001-01-01, with both epochs in UTC. */
static const double carbonToCFEpoch = 3061152000.0;

static OSStatus splitCFTime(CFAbsoluteTime time, uint64_t limit,
                            uint64_t *seconds, uint16_t *fraction) {
    if (!isfinite(time)) return kIllegalClockValueErr;
    double whole = floor(time);
    if (whole < -carbonToCFEpoch) return kUTCUnderflowErr;
    if (whole >= (double)limit - carbonToCFEpoch) return kUTCOverflowErr;
    *seconds = (uint64_t)(whole + carbonToCFEpoch);
    /* Split before the epoch addition to avoid rounding a near-integer
       fraction up at the much larger Carbon epoch. */
    *fraction = (uint16_t)((time - whole) * 65536.0);
    return 0;
}

OSStatus UCConvertCFAbsoluteTimeToSeconds(CFAbsoluteTime time, uint32_t *seconds) {
    if (!seconds) return -50;
    uint64_t whole;
    uint16_t fraction;
    OSStatus status = splitCFTime(time, UINT64_C(1) << 32, &whole, &fraction);
    if (!status) *seconds = (uint32_t)whole;
    return status;
}

OSStatus UCConvertSecondsToCFAbsoluteTime(uint32_t seconds, CFAbsoluteTime *time) {
    if (!time) return -50;
    *time = (double)seconds - carbonToCFEpoch;
    return 0;
}

OSStatus UCConvertCFAbsoluteTimeToUTCDateTime(CFAbsoluteTime time, UTCDateTime *date) {
    if (!date) return -50;
    uint64_t seconds;
    uint16_t fraction;
    OSStatus status = splitCFTime(time, UINT64_C(1) << 48, &seconds, &fraction);
    if (!status) {
        date->highSeconds = (uint16_t)(seconds >> 32);
        date->lowSeconds = (uint32_t)seconds;
        date->fraction = fraction;
    }
    return status;
}

OSStatus UCConvertUTCDateTimeToCFAbsoluteTime(const UTCDateTime *date, CFAbsoluteTime *time) {
    if (!date || !time) return -50;
    uint64_t seconds = ((uint64_t)date->highSeconds << 32) | date->lowSeconds;
    *time = (double)seconds - carbonToCFEpoch + (double)date->fraction / 65536.0;
    return 0;
}
