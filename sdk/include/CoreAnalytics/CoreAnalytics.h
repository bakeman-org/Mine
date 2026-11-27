/* SPDX-License-Identifier: MIT -- compatible lazy event entry and Mine local inspection. */
#pragma once
#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef NSDictionary<NSString *,id> *(^AnalyticsEventBuilder)(void);
FOUNDATION_EXPORT void AnalyticsSendEventLazy(NSString *name, AnalyticsEventBuilder builder);

/* Mine-only: return retained in-process event snapshots, optionally draining them. */
FOUNDATION_EXPORT NSArray<NSDictionary *> *MineCoreAnalyticsCopyEvents(BOOL drain)
    __attribute__((ns_returns_retained));

#ifdef __cplusplus
}
#endif
