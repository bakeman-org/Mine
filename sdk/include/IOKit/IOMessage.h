/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
typedef uint32_t IOMessage;
enum {
    kIOMessageCanSystemSleep = 0xe0000270u,
    kIOMessageSystemWillSleep = 0xe0000280u,
    kIOMessageSystemWillNotSleep = 0xe0000290u,
    kIOMessageSystemHasPoweredOn = 0xe0000300u,
    kIOMessageSystemWillPowerOn = 0xe0000320u,
};
