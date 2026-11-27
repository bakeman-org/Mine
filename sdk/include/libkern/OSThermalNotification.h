/* SPDX-License-Identifier: MIT */
#pragma once

typedef enum {
    kOSThermalPressureLevelNominal = 0,
    kOSThermalPressureLevelModerate = 1,
    kOSThermalPressureLevelHeavy = 2,
    kOSThermalPressureLevelTrapping = 3,
    kOSThermalPressureLevelSleeping = 4
} OSThermalPressureLevel;

#ifdef __cplusplus
extern "C" {
#endif
extern const char *const kOSThermalNotificationPressureLevelName;
#ifdef __cplusplus
}
#endif
