/* SPDX-License-Identifier: MIT -- independent callback serialization oracle. */
#include "ConcurrencyProbe.h"
#include <pthread.h>
#include <stdlib.h>
#include <stdio.h>
static unsigned active, count, overlap;
void probe_reset(void) { active=count=overlap=0; }
void probe_enter(void) {
    if (__atomic_fetch_add(&active,1,__ATOMIC_SEQ_CST)) __atomic_fetch_add(&overlap,1,__ATOMIC_SEQ_CST);
    __atomic_fetch_add(&count,1,__ATOMIC_SEQ_CST);
    for (volatile unsigned i=0;i<5000;i++) {}
}
void probe_leave(void) { __atomic_fetch_sub(&active,1,__ATOMIC_SEQ_CST); }
unsigned probe_count(void) { return __atomic_load_n(&count,__ATOMIC_SEQ_CST); }
unsigned probe_overlap(void) { return __atomic_load_n(&overlap,__ATOMIC_SEQ_CST); }
struct Worker { void (*callback)(unsigned); unsigned index; };
static void *worker(void *value) { struct Worker *w=value;w->callback(w->index);return 0; }
int probe_threads(void (*callback)(unsigned)) {
    pthread_t threads[4]; struct Worker values[4]; unsigned created=0; int error=0;
    for(unsigned i=0;i<4;i++) { values[i]=(struct Worker){callback,i};error=pthread_create(&threads[i],0,worker,&values[i]);if(error)break;created++; }
    for(unsigned i=0;i<created;i++) { int e=pthread_join(threads[i],0);if(!error)error=e; }
    return error;
}
void probe_fail(void) { exit(1); }
void probe_phase(unsigned phase) { fprintf(stderr,"dataflow phase=%u\n",phase); }
