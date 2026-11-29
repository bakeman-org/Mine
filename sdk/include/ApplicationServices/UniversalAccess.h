/* SPDX-License-Identifier: MIT -- public Universal Access ABI subset. */
#pragma once
#include <Foundation/NSGeometry.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef uint32_t UAZoomFocusType;
enum { kUAZoomFocusTypeInsertionPoint = 0, kUAZoomFocusTypeOther = 1 };

Boolean UAZoomEnabled(void);
void UAZoomChangeFocus(const CGRect *sourceRect, const CGRect *focusRect, UAZoomFocusType type);

#ifdef __cplusplus
}
#endif
