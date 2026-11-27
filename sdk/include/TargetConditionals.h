/* SPDX-License-Identifier: MIT -- macOS guest target properties. */
#pragma once
#ifndef TARGET_OS_MAC
#define TARGET_OS_MAC 1
#endif
#ifndef TARGET_OS_OSX
#define TARGET_OS_OSX 1
#endif
#ifndef TARGET_OS_IPHONE
#define TARGET_OS_IPHONE 0
#endif
#ifndef TARGET_OS_IOS
#define TARGET_OS_IOS 0
#endif
#ifndef TARGET_OS_TV
#define TARGET_OS_TV 0
#endif
#ifndef TARGET_OS_WATCH
#define TARGET_OS_WATCH 0
#endif
#ifndef TARGET_OS_SIMULATOR
#define TARGET_OS_SIMULATOR 0
#endif
#ifndef TARGET_OS_MACCATALYST
#define TARGET_OS_MACCATALYST 0
#endif
#ifndef TARGET_OS_DRIVERKIT
#define TARGET_OS_DRIVERKIT 0
#endif
#ifndef TARGET_CPU_X86_64
#if defined(__x86_64__)
#define TARGET_CPU_X86_64 1
#else
#define TARGET_CPU_X86_64 0
#endif
#endif

#ifndef TARGET_OS_MACOS
#define TARGET_OS_MACOS 1
#endif

#ifndef TARGET_OS_UNIX
#define TARGET_OS_UNIX 0
#endif

#ifndef TARGET_OS_BRIDGE
#define TARGET_OS_BRIDGE 0
#endif

#ifndef TARGET_OS_EMBEDDED
#define TARGET_OS_EMBEDDED 0
#endif

#ifndef TARGET_OS_WIN32
#define TARGET_OS_WIN32 0
#endif

#ifndef TARGET_OS_LINUX
#define TARGET_OS_LINUX 0
#endif

#ifndef TARGET_IPHONE_SIMULATOR
#define TARGET_IPHONE_SIMULATOR 0
#endif

#ifndef TARGET_CPU_X86
#define TARGET_CPU_X86 0
#endif

#ifndef TARGET_CPU_ARM64
#if defined(__aarch64__) || defined(__arm64__)
#define TARGET_CPU_ARM64 1
#else
#define TARGET_CPU_ARM64 0
#endif
#endif

#ifndef TARGET_CPU_ARM
#define TARGET_CPU_ARM 0
#endif

#ifndef TARGET_CPU_PPC
#define TARGET_CPU_PPC 0
#endif

#ifndef TARGET_CPU_PPC64
#define TARGET_CPU_PPC64 0
#endif

#ifndef TARGET_RT_64_BIT
#define TARGET_RT_64_BIT 1
#endif

#ifndef TARGET_RT_LITTLE_ENDIAN
#define TARGET_RT_LITTLE_ENDIAN 1
#endif

#ifndef TARGET_RT_BIG_ENDIAN
#define TARGET_RT_BIG_ENDIAN 0
#endif

#ifndef TARGET_RT_MAC_MACHO
#define TARGET_RT_MAC_MACHO 1
#endif

#ifndef TARGET_RT_MAC_CFM
#define TARGET_RT_MAC_CFM 0
#endif
