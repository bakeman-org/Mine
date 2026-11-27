/* SPDX-License-Identifier: MIT */
#ifndef MINE_AVAILABILITY_MACROS_H
#define MINE_AVAILABILITY_MACROS_H
#include <Availability.h>
#define MAC_OS_X_VERSION_MIN_REQUIRED __MAC_OS_X_VERSION_MIN_REQUIRED
#define MAC_OS_X_VERSION_MAX_ALLOWED __MAC_OS_X_VERSION_MAX_ALLOWED
#define AVAILABLE_MAC_OS_X_VERSION_10_6_AND_LATER                                                  \
    __attribute__((availability(macos, introduced = 10.6)))
#ifndef DEPRECATED_ATTRIBUTE
#define DEPRECATED_ATTRIBUTE __attribute__((deprecated))
#endif
#ifndef UNAVAILABLE_ATTRIBUTE
#define UNAVAILABLE_ATTRIBUTE __attribute__((unavailable))
#endif
#ifndef WEAK_IMPORT_ATTRIBUTE
#define WEAK_IMPORT_ATTRIBUTE __attribute__((weak_import))
#endif
#endif
