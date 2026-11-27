/* SPDX-License-Identifier: MIT -- Darwin ABI declarations. */
#pragma once
#include <sys/cdefs.h>
#include <time.h>
typedef int sem_t;
__BEGIN_DECLS
#define SEM_FAILED ((sem_t *)-1)
sem_t *sem_open(const char *, int, ...);
int sem_close(sem_t *);
int sem_unlink(const char *);
int sem_init(sem_t *, int, unsigned);
int sem_destroy(sem_t *);
int sem_wait(sem_t *);
int sem_trywait(sem_t *);
int sem_timedwait(sem_t *, const struct timespec *);
int sem_post(sem_t *);
int sem_getvalue(sem_t *, int *);
#define SEM_VALUE_MAX 32767
__END_DECLS
