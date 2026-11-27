/* SPDX-License-Identifier: MIT -- public SecureTransport cipher ABI. */
#pragma once
#include <TargetConditionals.h>
#include <stdint.h>

/* macOS retains its original 32-bit cipher ABI on Intel. */
#if (TARGET_OS_IPHONE && !TARGET_OS_MACCATALYST) || (TARGET_OS_OSX && TARGET_CPU_ARM64)
typedef uint16_t SSLCipherSuite;
#else
typedef uint32_t SSLCipherSuite;
#endif
