/* SPDX-License-Identifier: MIT -- independently declared bounded x86_64 ABI. */
#pragma once
#include <stdint.h>
#include <sys/types.h>
#include <mach/mach.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Only this native-observed flag is supported. The opaque bytes do not
 * constitute zero energy measurements when their corresponding flags are off.
 * CPU, wakeups, GPU, I/O, QoS, process age and energy sampling are unsupported. */
#define PM_SAMPLE_NAME UINT64_C(1)
typedef struct pm_task_energy_data {
    int32_t pid;
    char name[128];
    unsigned char unselected[252];
} pm_task_energy_data_t;
typedef struct pm_samples pm_samples_t;

int pm_sample_pid(pid_t, pm_task_energy_data_t *, uint64_t, uint64_t);
int pm_sample_pid_version(pid_t, pm_task_energy_data_t *, uint64_t, uint64_t);
int pm_sample_task(task_t, pm_task_energy_data_t *, uint64_t, uint64_t);
int pm_sample_task_version(task_t, pm_task_energy_data_t *, uint64_t, uint64_t);
int pm_sample_task_and_pid(task_t, pid_t, pm_task_energy_data_t *, uint64_t, uint64_t);
int pm_sample_task_and_pid_version(task_t, pid_t, pm_task_energy_data_t *, uint64_t, uint64_t);
pm_samples_t *pm_samples_init(uint64_t);
pm_samples_t *pm_samples_init_version(uint64_t);
void pm_samples_destroy(pm_samples_t *);
void pm_samples_destroy_version(pm_samples_t *);
int pm_samples_num_tasks(const pm_samples_t *);
int pm_samples_num_tasks_version(const pm_samples_t *);
pm_task_energy_data_t *pm_samples_get(pm_samples_t *, int);
pm_task_energy_data_t *pm_samples_get_version(pm_samples_t *, int);
void *pm_samples_to_array(const pm_samples_t *, pm_task_energy_data_t *);
void *pm_samples_to_array_version(const pm_samples_t *, pm_task_energy_data_t *);
int pm_samples_copy(pm_samples_t *, const pm_samples_t *);
int pm_samples_copy_version(pm_samples_t *, const pm_samples_t *);
/* Returns the number of genuinely enumerated Linux processes, or -1/errno.
 * These containers implement only identity/name snapshots, not energy data. */
int pm_samples_sample(pm_samples_t *);
int pm_samples_sample_version(pm_samples_t *);
int pm_samples_delta(const pm_samples_t *, const pm_samples_t *, pm_samples_t *);
int pm_samples_delta_version(const pm_samples_t *, const pm_samples_t *, pm_samples_t *, unsigned int);
#ifdef __cplusplus
}
#endif
