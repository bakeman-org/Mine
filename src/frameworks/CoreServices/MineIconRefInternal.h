/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreServices/IconsCore.h>
#include <CoreFoundation/CFData.h>

/* Borrowed PNG data follows the lifetime of an owned IconRef. */
CFDataRef MineIconRefPNGData(IconRef icon);
