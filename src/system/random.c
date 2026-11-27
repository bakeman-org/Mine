/* SPDX-License-Identifier: MIT */
#include <stdlib.h>
#include <stdint.h>

/* The pinned Darwin BSD state table lives in guest memory. Serialize state
 * changes across threads without transferring a host random state or handle. */
#include <pthread.h>
static pthread_mutex_t bsdRandomLock=PTHREAD_MUTEX_INITIALIZER;
extern long mine_bsd_random(void);
extern void mine_bsd_srandom(unsigned);
extern void mine_bsd_srandomdev(void);
extern char *mine_bsd_initstate(unsigned,char *,size_t);
extern char *mine_bsd_setstate(const char *);
long random(void) {
    pthread_mutex_lock(&bsdRandomLock);long value=mine_bsd_random();pthread_mutex_unlock(&bsdRandomLock);
    return value;
}
void srandom(unsigned seed) {
    pthread_mutex_lock(&bsdRandomLock);mine_bsd_srandom(seed);pthread_mutex_unlock(&bsdRandomLock);
}
void srandomdev(void) {
    pthread_mutex_lock(&bsdRandomLock);mine_bsd_srandomdev();pthread_mutex_unlock(&bsdRandomLock);
}
char *initstate(unsigned seed,char *state,size_t length) {
    pthread_mutex_lock(&bsdRandomLock);char *previous=mine_bsd_initstate(seed,state,length);pthread_mutex_unlock(&bsdRandomLock);
    return previous;
}
char *setstate(const char *state) {
    pthread_mutex_lock(&bsdRandomLock);char *previous=mine_bsd_setstate(state);pthread_mutex_unlock(&bsdRandomLock);
    return previous;
}
