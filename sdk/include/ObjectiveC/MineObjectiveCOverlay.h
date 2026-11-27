/* SPDX-License-Identifier: MIT -- real existing runtime autorelease entrypoints. */
#pragma once
void *objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *);
static inline void *_swift_objc_autoreleasePoolPush(void) { return objc_autoreleasePoolPush(); }
static inline void _swift_objc_autoreleasePoolPop(void *pool) { objc_autoreleasePoolPop(pool); }
