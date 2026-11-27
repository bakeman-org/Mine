/* SPDX-License-Identifier: MIT
 * DTrace-disabled configuration for the two probes in objc-probes.d.
 * This controls optional instrumentation, not Objective-C exception handling. */
#ifndef MINE_OBJC_PROBES_H
#define MINE_OBJC_PROBES_H
#define OBJC_RUNTIME_OBJC_EXCEPTION_THROW_ENABLED() 0
#define OBJC_RUNTIME_OBJC_EXCEPTION_RETHROW_ENABLED() 0
#define OBJC_RUNTIME_OBJC_EXCEPTION_THROW(...) ((void)0)
#define OBJC_RUNTIME_OBJC_EXCEPTION_RETHROW(...) ((void)0)
#endif
