/* SPDX-License-Identifier: MIT -- public Darwin QoS ABI. */
#pragma once
#include <stdint.h>
typedef enum qos_class : unsigned int {QOS_CLASS_UNSPECIFIED=0,QOS_CLASS_BACKGROUND=0x09,QOS_CLASS_UTILITY=0x11,QOS_CLASS_DEFAULT=0x15,QOS_CLASS_USER_INITIATED=0x19,QOS_CLASS_USER_INTERACTIVE=0x21} qos_class_t;
#define QOS_MIN_RELATIVE_PRIORITY (-15)
#ifdef __cplusplus
extern "C" {
#endif
qos_class_t qos_class_self(void);
#ifdef __cplusplus
}
#endif
