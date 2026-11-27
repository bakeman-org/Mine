/* SPDX-License-Identifier: MIT -- direct Native boundary semantics and timing. */
#define _GNU_SOURCE
#include "native_arena.h"
#include <errno.h>
#include <linux/futex.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/syscall.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <string.h>
#include <time.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/timerfd.h>
#include <ucontext.h>
#include <unistd.h>

extern unsigned char mine_native_bridge_syscall_continuation[];
static _Atomic uint64_t counts[4];
static _Atomic int phase, finished, signals_seen, projected, nested_ok;
static _Atomic uint32_t waiting;
static pthread_t main_thread;
static unsigned checks;
static void check(int ok, int line) {
    ++checks;
    if (!ok) { int saved=errno; mine_arena_leave(); fprintf(stderr,"line %d errno %d\n",line,saved);exit(1); }
}
#define CHECK(x) check(!!(x),__LINE__)
static int role(uint64_t pc) { (void)pc; return 0; }
static void guest(void *ctx) { (void)ctx; _exit(91); }
static void event(int kind) { if (kind>=0&&kind<4)atomic_fetch_add_explicit(counts+kind,1,memory_order_relaxed); }
static long call(long n,long a,long b,long c,long d,long e,long f) {
    return mine_native_bridge_syscall(n,a,b,c,d,e,f);
}
static uint64_t now(void) {
    struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);
    return (uint64_t)t.tv_sec*1000000000ull+t.tv_nsec;
}
static void handler(int sig,siginfo_t *info,void *context) {
    (void)sig;(void)info;int saved=errno;
    uintptr_t pc=((ucontext_t*)context)->uc_mcontext.gregs[REG_RIP];
    uintptr_t lo=(uintptr_t)&mine_native_bridge_syscall;
    uintptr_t hi=(uintptr_t)mine_native_bridge_syscall_continuation;
    if(pc>=lo&&pc<=hi)atomic_fetch_add(&projected,1);
    if(call(SYS_gettid,0,0,0,0,0,0)>0)atomic_fetch_add(&nested_ok,1);
    atomic_fetch_add(&signals_seen,1);errno=saved;
}
static void *waker(void *unused) {
    (void)unused;
    for(int i=1;i<=2;++i) {
        while(atomic_load_explicit(&phase,memory_order_acquire)!=i)sched_yield();
        usleep(20000);pthread_kill(main_thread,SIGUSR1);
        if(i==2) {
            usleep(20000);atomic_store(&waiting,1);
            syscall(SYS_futex,&waiting,FUTEX_WAKE_PRIVATE,1,0,0,0);
        }
        atomic_store_explicit(&finished,i,memory_order_release);
    }
    return NULL;
}
int main(void) {
    main_thread=pthread_self();struct sigaction sa={0};sa.sa_sigaction=handler;sa.sa_flags=SA_SIGINFO;sigemptyset(&sa.sa_mask);
    CHECK(sigaction(SIGUSR1,&sa,NULL)==0);
    pthread_t worker;CHECK(pthread_create(&worker,NULL,waker,NULL)==0);
    CHECK(mine_arena_initialize(role,guest,event,0)==0);
    CHECK(mine_arena_enter(0)==0);
    long tid=syscall(SYS_gettid);errno=EDOM;
    CHECK(call(SYS_gettid,0,0,0,0,0,0)==tid&&errno==EDOM);
    uint32_t word=4,other=0;
    CHECK(call(SYS_futex,(long)&word,FUTEX_WAKE_PRIVATE,1,0,0,0)==0);
    errno=0;CHECK(call(SYS_futex,(long)&word,FUTEX_WAIT_PRIVATE,3,0,0,0)==-1&&errno==EAGAIN);
    struct timespec timeout={0,1000000};errno=0;
    CHECK(call(SYS_futex,(long)&word,FUTEX_WAIT_PRIVATE,4,(long)&timeout,0,0)==-1&&errno==ETIMEDOUT);
    errno=0;CHECK(call(SYS_futex,0,FUTEX_WAIT_PRIVATE,0,0,0,0)==-1&&errno==EFAULT);
    errno=0;CHECK(call(SYS_futex,(long)((char*)&word+1),FUTEX_WAIT_PRIVATE,4,0,0,0)==-1&&errno==EINVAL);
    CHECK(call(SYS_futex,(long)&word,FUTEX_CMP_REQUEUE_PRIVATE,0,0,(long)&other,4)==0);
    errno=0;CHECK(call(SYS_futex,(long)&word,FUTEX_CMP_REQUEUE_PRIVATE,0,0,(long)&other,5)==-1&&errno==EAGAIN);
    CHECK(call(SYS_futex,(long)&word,FUTEX_WAKE_OP_PRIVATE,0,0,(long)&other,FUTEX_OP(FUTEX_OP_SET,1,FUTEX_OP_CMP_EQ,0))==0);
    CHECK(other==1);
    uint64_t direct_before=atomic_load(counts+3),traps_before=atomic_load(counts);
    CHECK(call(SYS_getpid,0,0,0,0,0,0)==getpid());
    CHECK(mine_native_bridge_fast_enabled() ? (atomic_load(counts+3)==direct_before+1&&atomic_load(counts)==traps_before+1) : (atomic_load(counts+3)==direct_before&&atomic_load(counts)==traps_before+2));
    int ep=(int)call(SYS_epoll_create1,EPOLL_CLOEXEC,0,0,0,0,0);CHECK(ep>=0);
    int ev=(int)call(SYS_eventfd2,0,EFD_CLOEXEC|EFD_NONBLOCK,0,0,0,0);CHECK(ev>=0);
    struct epoll_event e={.events=EPOLLIN,.data.u64=0x123456789abcdef0ULL},got={0};
    CHECK(call(SYS_epoll_ctl,ep,EPOLL_CTL_ADD,ev,(long)&e,0,0)==0);
    CHECK(eventfd_write(ev,7)==0&&epoll_wait(ep,&got,1,0)==1&&got.data.u64==e.data.u64);
    uint64_t value=0;CHECK(eventfd_read(ev,&value)==0&&value==7);
    int timer=(int)call(SYS_timerfd_create,CLOCK_MONOTONIC,TFD_CLOEXEC|TFD_NONBLOCK,0,0,0,0);CHECK(timer>=0);
    struct itimerspec next={.it_value={.tv_sec=1}},old={0};
    CHECK(call(SYS_timerfd_settime,timer,0,(long)&next,(long)&old,0,0)==0&&old.it_value.tv_sec==0);
    CHECK(timerfd_gettime(timer,&old)==0&&(old.it_value.tv_sec||old.it_value.tv_nsec));
    CHECK(close(timer)==0&&close(ev)==0&&close(ep)==0);
    struct statx direct_stat={0},libc_stat={0};
    CHECK(statx(AT_FDCWD,"/proc/self/exe",0,STATX_BASIC_STATS,&libc_stat)==0);
    CHECK(call(SYS_statx,AT_FDCWD,(long)"/proc/self/exe",0,STATX_BASIC_STATS,(long)&direct_stat,0)==0);
    CHECK(direct_stat.stx_ino==libc_stat.stx_ino&&direct_stat.stx_size==libc_stat.stx_size&&direct_stat.stx_mode==libc_stat.stx_mode);
    char direct_link[512],libc_link[512];ssize_t link_length=readlink("/proc/self/exe",libc_link,sizeof(libc_link));CHECK(link_length>0);
    CHECK(call(SYS_readlink,(long)"/proc/self/exe",(long)direct_link,sizeof(direct_link),0,0,0)==link_length&&memcmp(direct_link,libc_link,link_length)==0);
    errno=0;CHECK(call(SYS_readlink,(long)"/proc/self/exe",(long)direct_link,0,0,0,0)==-1&&errno==EINVAL);
    errno=0;CHECK(call(SYS_statx,AT_FDCWD,(long)"/mine-no-such-metadata-file",0,STATX_BASIC_STATS,(long)&direct_stat,0)==-1&&errno==ENOENT);
    atomic_store_explicit(&phase,1,memory_order_release);errno=0;
    CHECK(call(SYS_futex,(long)&waiting,FUTEX_WAIT_PRIVATE,0,0,0,0)==-1&&errno==EINTR);
    CHECK(atomic_load(&signals_seen)==1&&atomic_load(&projected)==1&&atomic_load(&nested_ok)==1);
    while(atomic_load(&finished)!=1)sched_yield();
    sa.sa_flags=SA_SIGINFO|SA_RESTART;CHECK(sigaction(SIGUSR1,&sa,NULL)==0);
    atomic_store_explicit(&phase,2,memory_order_release);
    CHECK(call(SYS_futex,(long)&waiting,FUTEX_WAIT_PRIVATE,0,0,0,0)==0);
    CHECK(atomic_load(&signals_seen)==2&&atomic_load(&projected)==2&&atomic_load(&nested_ok)==2);
    CHECK(pthread_join(worker,NULL)==0);
    const unsigned iterations=100000;uint64_t before=atomic_load(counts),direct=atomic_load(counts+3),start=now();
    long total=0;
    for(unsigned i=0;i<iterations;++i) {
        total+=call(SYS_gettid,0,0,0,0,0,0);
        total+=call(SYS_futex,(long)&word,FUTEX_WAKE_PRIVATE,0,0,0,0);
    }
    uint64_t elapsed=now()-start,native=atomic_load(counts)-before,fast=atomic_load(counts+3)-direct;
    CHECK(total==tid*iterations);
    int enabled=mine_native_bridge_fast_enabled();
    CHECK(enabled?(native==0&&fast==iterations*2):(native==iterations*2&&fast==0));
    mine_arena_leave();
    printf("{\"checks\":%u,\"fast\":%d,\"calls\":%u,\"native_traps\":%llu,\"fast_entries\":%llu,\"nanoseconds\":%llu,\"signal_callbacks\":%d,\"projected_callbacks\":%d}\n",checks,enabled,iterations*2,(unsigned long long)native,(unsigned long long)fast,(unsigned long long)elapsed,atomic_load(&signals_seen),atomic_load(&projected));
    return 0;
}
