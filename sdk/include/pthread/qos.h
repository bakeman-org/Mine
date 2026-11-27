/* SPDX-License-Identifier: MIT */
#pragma once
#include <pthread.h>
#include <sys/qos.h>

typedef struct pthread_override_s *pthread_override_t;
#ifdef __cplusplus
extern "C" {
#endif
int pthread_get_qos_class_np(pthread_t, qos_class_t *, int *);
int pthread_set_qos_class_self_np(qos_class_t, int);
int pthread_attr_set_qos_class_np(pthread_attr_t *, qos_class_t, int);
int pthread_attr_get_qos_class_np(pthread_attr_t *, qos_class_t *, int *);
pthread_override_t pthread_override_qos_class_start_np(pthread_t, qos_class_t, int);
int pthread_override_qos_class_end_np(pthread_override_t);
#ifdef __cplusplus
}
#endif
