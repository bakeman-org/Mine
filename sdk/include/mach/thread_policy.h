/* SPDX-License-Identifier: MIT -- Darwin Mach thread policy ABI. */
#ifndef MINE_MACH_THREAD_POLICY_H
#define MINE_MACH_THREAD_POLICY_H
#include "mach_types.h"

typedef int thread_policy_flavor_t;
typedef integer_t *thread_policy_t;

#define THREAD_STANDARD_POLICY 1
#define THREAD_EXTENDED_POLICY 1
#define THREAD_TIME_CONSTRAINT_POLICY 2
#define THREAD_PRECEDENCE_POLICY 3
#define THREAD_AFFINITY_POLICY 4
#define THREAD_LATENCY_QOS_POLICY 7
#define THREAD_THROUGHPUT_QOS_POLICY 8

typedef struct thread_standard_policy { } thread_standard_policy_data_t, *thread_standard_policy_t;
typedef struct thread_extended_policy {
    boolean_t timeshare;
} thread_extended_policy_data_t, *thread_extended_policy_t;
typedef struct thread_time_constraint_policy {
    uint32_t period, computation, constraint;
    boolean_t preemptible;
} thread_time_constraint_policy_data_t, *thread_time_constraint_policy_t;
typedef struct thread_precedence_policy {
    integer_t importance;
} thread_precedence_policy_data_t, *thread_precedence_policy_t;
typedef struct thread_affinity_policy {
    integer_t affinity_tag;
} thread_affinity_policy_data_t, *thread_affinity_policy_t;
typedef struct thread_latency_qos_policy {
    integer_t thread_latency_qos_tier;
} thread_latency_qos_policy_data_t, *thread_latency_qos_policy_t;
typedef struct thread_throughput_qos_policy {
    integer_t thread_throughput_qos_tier;
} thread_throughput_qos_policy_data_t, *thread_throughput_qos_policy_t;

#define THREAD_STANDARD_POLICY_COUNT 0
#define THREAD_EXTENDED_POLICY_COUNT 1
#define THREAD_TIME_CONSTRAINT_POLICY_COUNT 4
#define THREAD_PRECEDENCE_POLICY_COUNT 1
#define THREAD_AFFINITY_POLICY_COUNT 1
#define THREAD_LATENCY_QOS_POLICY_COUNT 1
#define THREAD_THROUGHPUT_QOS_POLICY_COUNT 1
#define THREAD_AFFINITY_TAG_NULL 0
#endif
