/* SPDX-License-Identifier: MIT -- private Mine arena integration, author implementation. */
#define _GNU_SOURCE
#include "native_arena.h"
#include <signal.h>
#include <stdint.h>
#include <stddef.h>
#include <stdatomic.h>
#include <errno.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <ucontext.h>
#include <linux/audit.h>
#include <linux/prctl.h>
#include <unistd.h>
#include <stdlib.h>
#ifndef SYS_USER_DISPATCH
#define SYS_USER_DISPATCH 2
#endif
#ifndef PR_SYS_DISPATCH_INCLUSIVE_ON
#define PR_SYS_DISPATCH_INCLUSIVE_ON 2
#endif
#ifndef PR_SYS_DISPATCH_EXCLUSIVE_ON
#define PR_SYS_DISPATCH_EXCLUSIVE_ON 1
#endif
#ifndef SYS_pidfd_open
#define SYS_pidfd_open 434
#endif
#ifndef SYS_readlinkat
#define SYS_readlinkat 267
#endif
#ifndef SYS_clock_gettime
#define SYS_clock_gettime 228
#endif
#ifndef SYS_clock_getres
#define SYS_clock_getres 229
#endif
#ifndef SYS_clock_nanosleep
#define SYS_clock_nanosleep 230
#endif
#ifndef SYS_getrandom
#define SYS_getrandom 318
#endif
#ifndef SYS_accept4
#define SYS_accept4 288
#endif
#ifndef SYS_pread64
#define SYS_pread64 17
#endif
#ifndef SYS_pwrite64
#define SYS_pwrite64 18
#endif
#ifndef SYS_stat
#define SYS_stat 4
#endif
#ifndef SYS_lstat
#define SYS_lstat 6
#endif
#ifndef SYS_access
#define SYS_access 21
#endif
#ifndef SYS_pipe
#define SYS_pipe 22
#endif
#ifndef SYS_select
#define SYS_select 23
#endif
#ifndef SYS_mremap
#define SYS_mremap 25
#endif
#ifndef SYS_dup2
#define SYS_dup2 33
#endif
#ifndef SYS_clone
#define SYS_clone 56
#endif
#ifndef SYS_exit
#define SYS_exit 60
#endif
#ifndef SYS_wait4
#define SYS_wait4 61
#endif
#ifndef SYS_brk
#define SYS_brk 12
#endif
#ifndef SYS_getrlimit
#define SYS_getrlimit 97
#endif
#ifndef SYS_sysinfo
#define SYS_sysinfo 99
#endif
#ifndef SYS_times
#define SYS_times 100
#endif
#ifndef SYS_getpgrp
#define SYS_getpgrp 111
#endif
#ifndef SYS_getpgid
#define SYS_getpgid 121
#endif
#ifndef SYS_getsid
#define SYS_getsid 124
#endif
#ifndef SYS_capget
#define SYS_capget 125
#endif
#ifndef SYS_statfs
#define SYS_statfs 137
#endif
#ifndef SYS_getpriority
#define SYS_getpriority 140
#endif
#ifndef SYS_setpriority
#define SYS_setpriority 141
#endif
#ifndef SYS_sched_setparam
#define SYS_sched_setparam 142
#endif
#ifndef SYS_sched_getparam
#define SYS_sched_getparam 143
#endif
#ifndef SYS_sched_setscheduler
#define SYS_sched_setscheduler 144
#endif
#ifndef SYS_sched_getscheduler
#define SYS_sched_getscheduler 145
#endif
#ifndef SYS_sched_get_priority_max
#define SYS_sched_get_priority_max 146
#endif
#ifndef SYS_sched_get_priority_min
#define SYS_sched_get_priority_min 147
#endif
#ifndef SYS_sched_rr_get_interval
#define SYS_sched_rr_get_interval 148
#endif
#ifndef SYS_mlock
#define SYS_mlock 149
#endif
#ifndef SYS_munlock
#define SYS_munlock 150
#endif
#ifndef SYS_mlockall
#define SYS_mlockall 151
#endif
#ifndef SYS_munlockall
#define SYS_munlockall 152
#endif
#ifndef SYS_sync
#define SYS_sync 162
#endif
#ifndef SYS_set_tid_address
#define SYS_set_tid_address 218
#endif
#ifndef SYS_fadvise64
#define SYS_fadvise64 221
#endif
#ifndef SYS_exit_group
#define SYS_exit_group 231
#endif
#ifndef SYS_utimes
#define SYS_utimes 235
#endif
#ifndef SYS_ioprio_set
#define SYS_ioprio_set 251
#endif
#ifndef SYS_ioprio_get
#define SYS_ioprio_get 252
#endif
#ifndef SYS_inotify_init
#define SYS_inotify_init 253
#endif
#ifndef SYS_inotify_add_watch
#define SYS_inotify_add_watch 254
#endif
#ifndef SYS_inotify_rm_watch
#define SYS_inotify_rm_watch 255
#endif
#ifndef SYS_mkdirat
#define SYS_mkdirat 258
#endif
#ifndef SYS_mknodat
#define SYS_mknodat 259
#endif
#ifndef SYS_fchownat
#define SYS_fchownat 260
#endif
#ifndef SYS_linkat
#define SYS_linkat 265
#endif
#ifndef SYS_symlinkat
#define SYS_symlinkat 266
#endif
#ifndef SYS_fchmodat
#define SYS_fchmodat 268
#endif
#ifndef SYS_faccessat
#define SYS_faccessat 269
#endif
#ifndef SYS_set_robust_list
#define SYS_set_robust_list 273
#endif
#ifndef SYS_get_robust_list
#define SYS_get_robust_list 274
#endif
#ifndef SYS_splice
#define SYS_splice 275
#endif
#ifndef SYS_tee
#define SYS_tee 276
#endif
#ifndef SYS_sync_file_range
#define SYS_sync_file_range 277
#endif
#ifndef SYS_vmsplice
#define SYS_vmsplice 278
#endif
#ifndef SYS_utimensat
#define SYS_utimensat 280
#endif
#ifndef SYS_timerfd_gettime
#define SYS_timerfd_gettime 287
#endif
#ifndef SYS_eventfd
#define SYS_eventfd 284
#endif
#ifndef SYS_fallocate
#define SYS_fallocate 285
#endif
#ifndef SYS_inotify_init1
#define SYS_inotify_init1 294
#endif
#ifndef SYS_preadv
#define SYS_preadv 295
#endif
#ifndef SYS_pwritev
#define SYS_pwritev 296
#endif
#ifndef SYS_recvmmsg
#define SYS_recvmmsg 299
#endif
#ifndef SYS_sendmmsg
#define SYS_sendmmsg 307
#endif
#ifndef SYS_syncfs
#define SYS_syncfs 306
#endif
#ifndef SYS_getcpu
#define SYS_getcpu 309
#endif
#ifndef SYS_renameat2
#define SYS_renameat2 316
#endif
#ifndef SYS_membarrier
#define SYS_membarrier 324
#endif
#ifndef SYS_mlock2
#define SYS_mlock2 325
#endif
#ifndef SYS_copy_file_range
#define SYS_copy_file_range 326
#endif
#ifndef SYS_preadv2
#define SYS_preadv2 327
#endif
#ifndef SYS_pwritev2
#define SYS_pwritev2 328
#endif
#ifndef SYS_rseq
#define SYS_rseq 334
#endif
#ifndef SYS_clone3
#define SYS_clone3 435
#endif
#ifndef SYS_close_range
#define SYS_close_range 436
#endif
#ifndef SYS_openat2
#define SYS_openat2 437
#endif
#ifndef SYS_faccessat2
#define SYS_faccessat2 439
#endif
#ifndef SYS_futex_waitv
#define SYS_futex_waitv 449
#endif
typedef long(*Trusted)(long,...);
struct KernelAction{void(*handler)(int,siginfo_t*,void*);uint64_t flags;void(*restorer)(void);uint64_t mask;};
_Static_assert(sizeof(struct KernelAction)==32,"native x86_64 action ABI");
static unsigned char *arena;static size_t page,arena_bytes;
static Trusted trusted;static void(*restorer)(void);
static unsigned char selector=SYSCALL_DISPATCH_FILTER_BLOCK;
static uint64_t inclusive_base, inclusive_size;
enum DispatchMode { DispatchUnselected, DispatchExclusive, DispatchInclusive };
static enum DispatchMode dispatch_mode;
// Selected by the initial thread before any guest workers are created.
__attribute__((visibility("hidden"))) unsigned char mine_native_bridge_gate_required;
enum{MAX_SITES=255};
struct Site{uintptr_t original,entry;unsigned kind,bytes;};static _Thread_local struct Site sites[MAX_SITES];
static _Thread_local volatile sig_atomic_t site_count;
static _Atomic unsigned next_page=1;enum{ARENA_PAGES=4096};
/* Ordinary restart entries contain just an original PC. Wait entries embed
 * thread-local addresses and are intentionally never published here. */
static _Atomic uintptr_t published_continuations[ARENA_PAGES];
static _Thread_local unsigned char recent_native_sites[64];
static int legacy_mode=0,projection_enabled=1,mask_feature=1;
static _Thread_local int mask_active;
static int bridge_fast_enabled;
static _Thread_local uintptr_t bridge_syscall_site;
extern unsigned char mine_native_bridge_syscall_continuation[];
static _Atomic int startup16_state=-1;
static int (*guest_role)(uint64_t);
static void (*guest_trap)(void*);
static void (*record_event)(int);
/* Disabled unless a normal-context caller binds pre-fork shared storage.
 * Every handler operation is bounded and uses native lock-free atomics.
 * A claimed slot is immutable after release publication; another signal never
 * waits for a half-published slot (it may create a duplicate, merged at report).
 * Saturation retains exact totals and nr counts while charging site overflow. */
_Static_assert(ATOMIC_LONG_LOCK_FREE==2&&ATOMIC_LLONG_LOCK_FREE==2&&ATOMIC_INT_LOCK_FREE==2,
               "SIGSYS profile requires native lock-free 32/64-bit atomics");
struct ProfileSlot { _Atomic unsigned ready;uint64_t number,continuation,kernel_address,stack_word;int64_t stack_read_result;_Atomic uint64_t count; };
struct NativeProfile {
 _Atomic uint64_t total,overflow,other_numbers,stack_reads,stack_read_failures;
 _Atomic uint64_t numbers[MINE_NATIVE_PROFILE_NUMBERS];
 struct ProfileSlot slots[MINE_NATIVE_PROFILE_SLOTS];
};
static struct NativeProfile *native_profile;
static int profile_return_enabled;
static _Thread_local long profile_self_pid;
size_t mine_native_profile_size(void){return sizeof(struct NativeProfile);}
void mine_native_profile_initialize(void*storage){native_profile=storage;}
void mine_native_profile_set_return(int enabled){profile_return_enabled=!!enabled;}
static void profile_native(long number,uintptr_t continuation,uintptr_t kernel_address,uintptr_t original_sp){
 struct NativeProfile*p=native_profile;if(!p)return;
 uint64_t stack_word=0;int64_t stack_read_result=0;
 if(profile_return_enabled){
  stack_read_result=INT64_MIN; // no normal-context attach PID, never guess one
  if(profile_self_pid>0){
   struct iovec local={&stack_word,sizeof(stack_word)},remote={(void*)original_sp,sizeof(stack_word)};
   atomic_fetch_add_explicit(&p->stack_reads,1,memory_order_relaxed);
   stack_read_result=trusted(SYS_process_vm_readv,profile_self_pid,&local,1,&remote,1,0);
   if(stack_read_result!=sizeof(stack_word)){
    stack_word=0;atomic_fetch_add_explicit(&p->stack_read_failures,1,memory_order_relaxed);
   }
  }
 }
 uint64_t nr=(uint64_t)number;
 uint64_t hash=(continuation>>2)^(kernel_address>>4)^(nr*UINT64_C(0x9e3779b97f4a7c15));
 if(profile_return_enabled)hash^=(stack_word>>3)^((uint64_t)stack_read_result*UINT64_C(0xbf58476d1ce4e5b9));
 hash^=hash>>32;unsigned first=(unsigned)hash&(MINE_NATIVE_PROFILE_SLOTS-1);
 int counted=0;
 for(unsigned probe=0;probe<32;++probe){
  struct ProfileSlot*s=p->slots+((first+probe)&(MINE_NATIVE_PROFILE_SLOTS-1));
  unsigned ready=atomic_load_explicit(&s->ready,memory_order_acquire);
  if(!ready){unsigned empty=0;
   if(atomic_compare_exchange_strong_explicit(&s->ready,&empty,1,memory_order_acq_rel,memory_order_acquire)){
    s->number=nr;s->continuation=continuation;s->kernel_address=kernel_address;s->stack_word=stack_word;s->stack_read_result=stack_read_result;
    atomic_store_explicit(&s->ready,2,memory_order_release);ready=2;
   }else ready=empty;
  }
  if(ready==2&&s->number==nr&&s->continuation==continuation&&s->kernel_address==kernel_address&&s->stack_word==stack_word&&s->stack_read_result==stack_read_result){
   atomic_fetch_add_explicit(&s->count,1,memory_order_relaxed);counted=1;break;
  }
 }
 if(!counted)atomic_fetch_add_explicit(&p->overflow,1,memory_order_relaxed);
 if(nr<MINE_NATIVE_PROFILE_NUMBERS)atomic_fetch_add_explicit(p->numbers+nr,1,memory_order_relaxed);
 else atomic_fetch_add_explicit(&p->other_numbers,1,memory_order_relaxed);
 atomic_fetch_add_explicit(&p->total,1,memory_order_relaxed);
}
struct MineNativeProfileSummary mine_native_profile_summary(void){
 if(!native_profile)return(struct MineNativeProfileSummary){0,0,0,0,0};
 return(struct MineNativeProfileSummary){atomic_load(&native_profile->total),atomic_load(&native_profile->overflow),atomic_load(&native_profile->other_numbers),atomic_load(&native_profile->stack_reads),atomic_load(&native_profile->stack_read_failures)};
}
uint64_t mine_native_profile_number(unsigned index){return native_profile&&index<MINE_NATIVE_PROFILE_NUMBERS?atomic_load(native_profile->numbers+index):0;}
int mine_native_profile_row(unsigned index,struct MineNativeProfileRow*out){
 if(!native_profile||index>=MINE_NATIVE_PROFILE_SLOTS)return 0;
 struct ProfileSlot*s=native_profile->slots+index;
 if(atomic_load_explicit(&s->ready,memory_order_acquire)!=2)return 0;
 *out=(struct MineNativeProfileRow){s->number,s->continuation,s->kernel_address,atomic_load(&s->count),s->stack_word,s->stack_read_result};return 1;
}
static _Thread_local int incoming_physical;
static void die(int code){trusted(SYS_exit_group,code);__builtin_unreachable();}
static uintptr_t shared_native_entry(uintptr_t continuation){
 unsigned used=atomic_load_explicit(&next_page,memory_order_relaxed);
 if(used>ARENA_PAGES)used=ARENA_PAGES;
 for(unsigned i=1;i<used;++i){
  if(atomic_load_explicit(&published_continuations[i],memory_order_acquire)==continuation)
   return (uintptr_t)(arena+i*page);
 }
 /* Concurrent first use may produce two equivalent immutable pages. Never
  * wait in SIGSYS for another thread to finish writing its entry. */
 unsigned index=atomic_fetch_add_explicit(&next_page,1,memory_order_relaxed);if(index>=ARENA_PAGES)die(120);unsigned char*p=arena+index*page;
 if(trusted(SYS_mprotect,p,page,PROT_READ|PROT_WRITE))die(122);
 /* syscall; movabs original-continuation,rcx; jmp rcx. No RSP/flags or other GPR mutation. */
 p[0]=0x0f;p[1]=0x05;p[2]=0x48;p[3]=0xb9;
 for(int n=0;n<8;++n){p[4+n]=(unsigned char)(continuation>>(8*n));}p[12]=0xff;p[13]=0xe1;
 if(trusted(SYS_mprotect,p,page,PROT_READ|PROT_EXEC))die(123);
 atomic_store_explicit(&published_continuations[index],continuation,memory_order_release);
 return (uintptr_t)p;
}
static uintptr_t native_thunk(uintptr_t continuation){
 unsigned bucket=(unsigned)((continuation>>2)^(continuation>>9))&63;
 unsigned recent=recent_native_sites[bucket];
 if(recent && sites[recent-1].original==continuation)return sites[recent-1].entry;
 for(int i=0;i<site_count;++i){
  if(sites[i].original==continuation&&!sites[i].kind){
   recent_native_sites[bucket]=(unsigned char)(i+1);
   return sites[i].entry;
  }
 }
 if(site_count==MAX_SITES)die(121);
 uintptr_t entry=shared_native_entry(continuation);
 int index=site_count;
 sites[index]=(struct Site){continuation,entry,0,14};
 site_count=index+1;
 recent_native_sites[bucket]=(unsigned char)(index+1);
 return entry;
}
/* Mine-owned passthrough syscalls that do not rewrite arguments or the
 * 31↔16 signal protocol. Exclusive SUD still intercepts Native libc text;
 * these numbers only skip SIGSYS when Mine jumps to the trusted restart
 * page. Signal/mask/sigreturn and any wait that carries a temporary mask
 * (ppoll/pselect/epoll_pwait/sigsuspend) stay on the classified path. */
enum{FAST_NR_WORDS=8};
static uint64_t fast_nr[FAST_NR_WORDS];
static void admit_fast(int number){
 unsigned n=(unsigned)number;if(n<FAST_NR_WORDS*64)fast_nr[n>>6]|=1ull<<(n&63);
}
static int classified_passthrough(long number){
 unsigned n=(unsigned)number;return n<FAST_NR_WORDS*64&&(fast_nr[n>>6]>>(n&63))&1;
}
__attribute__((visibility("hidden"))) uintptr_t mine_native_bridge_syscall_gate(long number){
 if(!mask_active||!bridge_syscall_site||!classified_passthrough(number))return 0;
 record_event(3);return bridge_syscall_site;
}

int mine_native_bridge_fast_enabled(void){return bridge_fast_enabled;}

/* Fixed per-thread mask records, no allocation from the signal handler. */
struct WaitContext{uint64_t original_mask,physical_mask,epoch,flags,original_sp;struct WaitContext*previous;int active;uint64_t original_rdi,original_rsi,original_r10,number;};
_Static_assert(offsetof(struct WaitContext,previous)==40&&offsetof(struct WaitContext,active)==48&&offsetof(struct WaitContext,number)==80,"own RX postlude fields");
static _Thread_local struct WaitContext waits[64],*current_wait;
static _Thread_local _Atomic uint64_t signal_epoch;
extern unsigned char mine_wait_begin[],mine_wait_saved_flags[],mine_wait_after_clear[],mine_wait_context_end[],mine_wait_code_end[],mine_wait_end[],mine_wait_current[],mine_wait_epoch[],mine_wait_continuation[];
static uintptr_t wait_thunk(uintptr_t continuation){
 for(int i=0;i<site_count;++i)if(sites[i].original==continuation&&sites[i].kind==1)return sites[i].entry;
 if(site_count==MAX_SITES)die(121);
 unsigned index=atomic_fetch_add_explicit(&next_page,1,memory_order_relaxed);if(index>=ARENA_PAGES)die(120);
 unsigned char*p=arena+index*page;if(trusted(SYS_mprotect,p,page,PROT_READ|PROT_WRITE))die(122);
 size_t bytes=(size_t)(mine_wait_end-mine_wait_begin);if(bytes>page)die(106);
 for(size_t k=0;k<bytes;++k)((volatile unsigned char*)p)[k]=mine_wait_begin[k];
 uintptr_t value=(uintptr_t)&current_wait;memcpy(p+(mine_wait_current-mine_wait_begin),&value,8);
 value=(uintptr_t)&signal_epoch;memcpy(p+(mine_wait_epoch-mine_wait_begin),&value,8);
 memcpy(p+(mine_wait_continuation-mine_wait_begin),&continuation,8);
 if(trusted(SYS_mprotect,p,page,PROT_READ|PROT_EXEC))die(123);
 sites[site_count++]=(struct Site){continuation,(uintptr_t)p,1,(unsigned)(mine_wait_code_end-mine_wait_begin)};return(uintptr_t)p;
}
/* Immutable action entries avoid a mutable per-signal "current handler" race. */
enum{MAX_ACTIONS=256};

struct ActionRecord{int visible_signal;struct KernelAction original;uintptr_t entry;_Atomic int ready;};
static struct ActionRecord actions[MAX_ACTIONS];static _Atomic unsigned action_count;static _Atomic int initial_done;
static long copy_memory(void*to,const void*from,size_t bytes,int write_user){
 struct iovec local={write_user?(void*)from:to,bytes},remote={write_user?to:(void*)from,bytes};
 return trusted(write_user?SYS_process_vm_writev:SYS_process_vm_readv,trusted(SYS_getpid),&local,1,&remote,1,0);
}

#define BIT_SIGNAL(s) (1ull<<((s)-1))
static _Thread_local int mask_prepared;static _Thread_local uint64_t entry_physical_mask;
static uint64_t physical_mask(uint64_t logical){uint64_t p=logical&~(BIT_SIGNAL(SIGSYS)|BIT_SIGNAL(SIGSTKFLT)|BIT_SIGNAL(SIGKILL)|BIT_SIGNAL(SIGSTOP));if(logical&BIT_SIGNAL(SIGSYS))p|=BIT_SIGNAL(SIGSTKFLT);return p;}
static uint64_t logical_mask(uint64_t physical){uint64_t l=physical&~(BIT_SIGNAL(SIGSYS)|BIT_SIGNAL(SIGSTKFLT));if(physical&BIT_SIGNAL(SIGSTKFLT))l|=BIT_SIGNAL(SIGSYS);return l;}
static int input_mask(uint64_t in,uint64_t*out){
 uint64_t available=~(BIT_SIGNAL(SIGSTKFLT)|BIT_SIGNAL(SIGKILL)|BIT_SIGNAL(SIGSTOP)|BIT_SIGNAL(32)|BIT_SIGNAL(33));
 /* Native16 is reserved. A full-domain mask normalizes reserved bits; an
  * independently requested16 operation fails rather than pretending support. */
 if((in&BIT_SIGNAL(SIGSTKFLT))&&(in&available)!=available)return -EOPNOTSUPP;
 *out=in&~(BIT_SIGNAL(SIGSTKFLT)|BIT_SIGNAL(SIGKILL)|BIT_SIGNAL(SIGSTOP));return 0;
}
static void native_mask_begin(void){
 if(!mask_feature||legacy_mode||mask_active)return;
 uint64_t old=0,all=~0ull;if(trusted(SYS_rt_sigprocmask,SIG_SETMASK,&all,&old,8))die(113);
 int unset=-1,original=!!(old&BIT_SIGNAL(SIGSTKFLT));atomic_compare_exchange_strong(&startup16_state,&unset,original);
 entry_physical_mask=incoming_physical?old:physical_mask(old);entry_physical_mask&=~BIT_SIGNAL(SIGSYS);mask_prepared=1;
}
static void native_mask_activate(void){if(mask_prepared){mask_active=1;mask_prepared=0;if(trusted(SYS_rt_sigprocmask,SIG_SETMASK,&entry_physical_mask,0,8))die(112);}}
static void disable(int retiring){
 if(mask_feature&&!legacy_mode&&mask_active){uint64_t old=0,all=~0ull;if(trusted(SYS_rt_sigprocmask,SIG_SETMASK,&all,&old,8))die(111);uint64_t canonical=logical_mask(old);if(retiring||atomic_load(&startup16_state)>0)canonical|=BIT_SIGNAL(SIGSTKFLT);mask_active=0;if(trusted(SYS_prctl,PR_SET_SYSCALL_USER_DISPATCH,PR_SYS_DISPATCH_OFF,0,0,0))die(126);if(trusted(SYS_rt_sigprocmask,SIG_SETMASK,&canonical,0,8))die(110);}
 else if(trusted(SYS_prctl,PR_SET_SYSCALL_USER_DISPATCH,PR_SYS_DISPATCH_OFF,0,0,0))die(126);
}
/* The kernel already delivered this handler with exactly `action->mask` plus
 * the delivered signal, so the incoming frame mask is the physical mask Mine
 * wants the handler to observe. Only the projection back to the guest's logical
 * numbering is needed; re-reading and re-applying the live thread mask cost two
 * extra syscalls on every signal delivery and changed nothing. */
/* The kernel already delivered this handler with exactly `action->mask` plus
 * the delivered signal, so the incoming frame mask is the physical mask the
 * handler must observe; only the projection back to the guest's logical
 * numbering is needed. The pre-optimization path re-read and re-applied the
 * live thread mask, two extra syscalls per delivery that changed nothing.
 * MINE_SIGNAL_MASK_SYSCALLS=1 keeps that path for same-build A/B measurement. */
static int signal_mask_syscalls(void){
 static int enabled=-1;
 if(enabled<0){const char*v=getenv("MINE_SIGNAL_MASK_SYSCALLS");enabled=v&&!strcmp(v,"1");}
 return enabled;
}
static void mask_frame_enter(ucontext_t*uc){
 if(!mask_feature||legacy_mode||!mask_active)return;
 uint64_t old=0;
 if(signal_mask_syscalls()){
  uint64_t all=~0ull;if(trusted(SYS_rt_sigprocmask,SIG_SETMASK,&all,&old,8))die(109);
 }
 uint64_t frame;memcpy(&frame,&uc->uc_sigmask,8);frame=logical_mask(frame);memcpy(&uc->uc_sigmask,&frame,8);
 if(signal_mask_syscalls()){old&=~BIT_SIGNAL(SIGSYS);if(trusted(SYS_rt_sigprocmask,SIG_SETMASK,&old,0,8))die(108);}
}
static long native_mask_call(ucontext_t*uc){
 greg_t*r=uc->uc_mcontext.gregs;if(r[REG_R10]!=8)return -EINVAL;
 uint64_t physical,old;memcpy(&physical,&uc->uc_sigmask,8);old=logical_mask(physical);uint64_t desired=old;
 if(r[REG_RSI]){uint64_t requested;if(copy_memory(&requested,(void*)r[REG_RSI],8,0)!=8)return -EFAULT;int error=input_mask(requested,&requested);if(error)return error;
  if(r[REG_RDI]==SIG_BLOCK)desired|=requested;else if(r[REG_RDI]==SIG_UNBLOCK)desired&=~requested;else if(r[REG_RDI]==SIG_SETMASK)desired=requested;else return -EINVAL;
  physical=physical_mask(desired);memcpy(&uc->uc_sigmask,&physical,8);
 }
 if(r[REG_RDX]&&copy_memory((void*)r[REG_RDX],&old,8,1)!=8)return -EFAULT;
 return 0;
}
static long native_pending_call(ucontext_t*uc){
 greg_t*r=uc->uc_mcontext.gregs;size_t size=(size_t)r[REG_RSI];if(size>8)return -EINVAL;uint64_t pending=0;if(trusted(SYS_rt_sigpending,&pending,8))return -EINVAL;uint64_t blocked;memcpy(&blocked,&uc->uc_sigmask,8);
 uint64_t logical=logical_mask(pending&blocked);if((pending&BIT_SIGNAL(SIGSYS))&&(logical_mask(blocked)&BIT_SIGNAL(SIGSYS)))logical|=BIT_SIGNAL(SIGSYS);
 if(size&&copy_memory((void*)r[REG_RDI],&logical,size,1)!=(long)size)return -EFAULT;
 return 0;
}
static long prepare_wait(ucontext_t*uc){
 greg_t*r=uc->uc_mcontext.gregs;int suspend=r[REG_RAX]==SYS_rt_sigsuspend;
 if((suspend?r[REG_RSI]:r[REG_R8])!=8)return -EINVAL;
 uintptr_t pointer=suspend?r[REG_RDI]:r[REG_R10];
 uint64_t logical;if(copy_memory(&logical,(void*)pointer,8,0)!=8)return -EFAULT;
 int error=input_mask(logical,&logical);if(error)return error;
 /* Normal downward native stack. Same/higher RSP at a new wait means a prior
  * projected wait was abandoned by a handler jump; no unbounded TLS nesting. */
 while(current_wait&&(!current_wait->active||(uintptr_t)r[REG_RSP]>=current_wait->original_sp)){
  struct WaitContext*previous=current_wait->previous;current_wait->active=0;current_wait=previous;
 }
 struct WaitContext*w=0;for(unsigned i=0;i<64;++i)if(!waits[i].active){w=waits+i;break;}
 if(!w)die(104);
 *w=(struct WaitContext){pointer,physical_mask(logical),atomic_load_explicit(&signal_epoch,memory_order_relaxed),0,(uint64_t)r[REG_RSP],current_wait,1,(uint64_t)r[REG_RDI],(uint64_t)r[REG_RSI],(uint64_t)r[REG_R10],(uint64_t)r[REG_RAX]};
 current_wait=w;r[suspend?REG_RDI:REG_R10]=(uintptr_t)&w->physical_mask;r[REG_RIP]=wait_thunk((uintptr_t)r[REG_RIP]);return 0;
}
static int native_sigreturn_mask(ucontext_t*uc){
 greg_t*r=uc->uc_mcontext.gregs;void*address=(void*)((uintptr_t)r[REG_RSP]+offsetof(ucontext_t,uc_sigmask));uint64_t logical;
 if(copy_memory(&logical,address,8,0)!=8)return 0;
 uint64_t normalized;int error=input_mask(logical,&normalized);if(error){static const char text[]="unsupported reserved Native16 in rt_sigreturn mask\n";trusted(SYS_write,2,text,sizeof text-1);die(125);}uint64_t physical=physical_mask(normalized);
 if(copy_memory(address,&physical,8,1)!=8)die(107);
 /* No application callback may inspect the converted frame before the real
  * rt_sigreturn consumes it. Internal31 alone stays available during this tail. */
 uint64_t transition=~(BIT_SIGNAL(SIGSYS)|BIT_SIGNAL(SIGKILL)|BIT_SIGNAL(SIGSTOP));memcpy(&uc->uc_sigmask,&transition,8);return 1;
}

static struct ActionRecord*record_for_entry(uintptr_t entry){unsigned n=atomic_load_explicit(&action_count,memory_order_acquire);if(n>MAX_ACTIONS)n=MAX_ACTIONS;for(unsigned k=0;k<n;++k)if(atomic_load_explicit(&actions[k].ready,memory_order_acquire)&&actions[k].entry==entry)return actions+k;return 0;}
static void unwrap_action(struct KernelAction*a){struct ActionRecord*r=record_for_entry((uintptr_t)a->handler);if(r){a->handler=r->original.handler;}}
static void native_signal_proxy(int sig,siginfo_t*info,void*opaque,const struct ActionRecord*action){
 if(!atomic_load_explicit(&action->ready,memory_order_acquire))die(117);
 atomic_fetch_add_explicit(&signal_epoch,1,memory_order_relaxed);
 ucontext_t*uc=opaque;mask_frame_enter(uc);uintptr_t pc=(uintptr_t)uc->uc_mcontext.gregs[REG_RIP];
 /* Exact owned instruction boundaries, never guessed offsets in original code. */
 for(int k=0;k<site_count;++k){uintptr_t entry=sites[k].entry,original=sites[k].original;
  if(projection_enabled&&sites[k].kind==1&&pc>=entry&&pc<entry+sites[k].bytes){
   struct WaitContext*w=pc<entry+(uintptr_t)(mine_wait_after_clear-mine_wait_begin)?current_wait:(struct WaitContext*)(uintptr_t)uc->uc_mcontext.gregs[REG_RCX];
   if(pc<entry+(uintptr_t)(mine_wait_context_end-mine_wait_begin)){
    if(w<waits||w>=waits+64)die(105);
    uc->uc_mcontext.gregs[REG_RDI]=w->original_rdi;uc->uc_mcontext.gregs[REG_RSI]=w->original_rsi;uc->uc_mcontext.gregs[REG_R10]=w->original_r10;
    if(pc>=entry+(uintptr_t)(mine_wait_saved_flags-mine_wait_begin)){uc->uc_mcontext.gregs[REG_R11]=w->flags;uc->uc_mcontext.gregs[REG_EFL]=w->flags;}
    current_wait=w->previous;w->active=0;
   }
   uc->uc_mcontext.gregs[REG_RIP]=pc==entry?original-2:original;
   uc->uc_mcontext.gregs[REG_RCX]=original;
   if(action->visible_signal==SIGSYS&&pc==entry&&!(action->original.flags&SA_RESTART)){uc->uc_mcontext.gregs[REG_RIP]=original;uc->uc_mcontext.gregs[REG_RAX]=-EINTR;}
   break;
  }

  if(projection_enabled&&(pc==entry||pc==entry+2||pc==entry+12)){
   uc->uc_mcontext.gregs[REG_RIP]=pc==entry?original-2:original;if(mask_feature&&!legacy_mode&&action->visible_signal==SIGSYS&&pc==entry&&!(action->original.flags&SA_RESTART)){uc->uc_mcontext.gregs[REG_RIP]=original;uc->uc_mcontext.gregs[REG_RAX]=-EINTR;}
   if((uintptr_t)uc->uc_mcontext.gregs[REG_RCX]==entry+2)uc->uc_mcontext.gregs[REG_RCX]=original;
   break;
  }
 }
 /* Project the actual kernel frame: forced unwinding must read the original PC.
  * Honor every handler edit. A resumed original syscall re-traps through its
  * existing immutable cache entry; post-syscall context resumes directly. */
 if(mask_feature&&!legacy_mode){sig=action->visible_signal;if(info)info->si_signo=sig;}
 if(action->original.flags&SA_SIGINFO)action->original.handler(sig,info,opaque);
 else {void(*fn)(int);_Static_assert(sizeof fn==sizeof action->original.handler,"kernel function address ABI");memcpy(&fn,&action->original.handler,sizeof fn);fn(sig);}
}
static int make_proxy(struct KernelAction*out,const struct KernelAction*in,int visible){
 unsigned n=atomic_fetch_add_explicit(&action_count,1,memory_order_relaxed);if(n>=MAX_ACTIONS)return -EAGAIN;
 unsigned index=atomic_fetch_add_explicit(&next_page,1,memory_order_relaxed);if(index>=ARENA_PAGES)die(120);
 unsigned char*p=arena+index*page;if(trusted(SYS_mprotect,p,page,PROT_READ|PROT_WRITE))die(122);
 struct ActionRecord*r=actions+n;r->visible_signal=visible;r->original=*in;r->entry=(uintptr_t)p;
 unsigned off=0;if(!(in->flags&SA_SIGINFO)){const unsigned char frame[]={0x48,0x8d,0x54,0x24,0x08,0x31,0xf6};memcpy(p,frame,sizeof frame);off=sizeof frame;}
 p[off]=0x48;p[off+1]=0xb9;uintptr_t a=(uintptr_t)r;for(int k=0;k<8;++k)p[off+2+k]=(unsigned char)(a>>(8*k));p[off+10]=0x48;p[off+11]=0xb8;a=(uintptr_t)native_signal_proxy;for(int k=0;k<8;++k)p[off+12+k]=(unsigned char)(a>>(8*k));p[off+20]=0xff;p[off+21]=0xe0;
 if(trusted(SYS_mprotect,p,page,PROT_READ|PROT_EXEC))die(123);
 atomic_store_explicit(&r->ready,1,memory_order_release);*out=*in;out->handler=(void(*)(int,siginfo_t*,void*))p;return 0;
}
static long apply_action(int sig,const struct KernelAction*in,struct KernelAction*out){
 struct KernelAction replacement,normal,old;const struct KernelAction*actual=in;int kernel_signal=sig;
 if (mask_feature && !legacy_mode) {
     if (sig == SIGSTKFLT)
         return -EOPNOTSUPP;
     if (sig == SIGSYS)
         kernel_signal = SIGSTKFLT;
     if (in) {
         normal = *in;
         // A handler mask describes delivery while a handler is running.
         // The carrier has no independent native delivery in this domain,
         // even when a caller fills the set and then removes some signals.
         normal.mask &= ~(BIT_SIGNAL(SIGSTKFLT) | BIT_SIGNAL(SIGKILL) | BIT_SIGNAL(SIGSTOP));
         in = &normal;
         actual = in;
     }
 }
 if(in&&(uintptr_t)in->handler>1){int error=make_proxy(&replacement,in,sig);if(error)return error;actual=&replacement;}
 else if(in){replacement=*in;actual=&replacement;}
 if(in&&mask_feature&&!legacy_mode)replacement.mask=physical_mask(in->mask);
 long result=trusted(SYS_rt_sigaction,kernel_signal,actual,out?&old:0,8);
 if(result==0&&out){unwrap_action(&old);if(mask_feature&&!legacy_mode){old.mask=logical_mask(old.mask);}*out=old;}return result;
}
static long native_action(long sig,const greg_t*r){if(sig==32){static const char text[]="native-action32 intercepted\n";trusted(SYS_write,2,text,sizeof text-1);}
 if(r[REG_R10]!=8||sig<=0||sig>64||sig==SIGKILL||sig==SIGSTOP)return trusted(SYS_rt_sigaction,sig,r[REG_RSI],r[REG_RDX],r[REG_R10]);
 struct KernelAction in,old;if(r[REG_RSI]&&copy_memory(&in,(void*)r[REG_RSI],sizeof in,0)!=sizeof in)return -EFAULT;
 /* Virtual signal16 remains owned by this prototype's explicit Guest path. */
 if(sig==SIGSTKFLT)return mask_feature&&!legacy_mode?-EOPNOTSUPP:trusted(SYS_rt_sigaction,sig,r[REG_RSI],r[REG_RDX],r[REG_R10]);
 long result=apply_action((int)sig,r[REG_RSI]?&in:0,r[REG_RDX]?&old:0);
 if(result==0&&r[REG_RDX]&&copy_memory((void*)r[REG_RDX],&old,sizeof old,1)!=sizeof old)return -EFAULT;
 return result;
}
static void initial_native_actions(void){
 if((!projection_enabled&&!mask_feature)||legacy_mode)return;
 int state=atomic_load_explicit(&initial_done,memory_order_acquire);if(state==2)return;
 int zero=0;if(!atomic_compare_exchange_strong(&initial_done,&zero,1))die(116);
 for(int sig=1;sig<=64;++sig){if(sig==SIGSYS||sig==SIGSTKFLT||sig==SIGKILL||sig==SIGSTOP)continue;struct KernelAction old;
  if(!trusted(SYS_rt_sigaction,sig,0,&old,8)&&(uintptr_t)old.handler>1&&!record_for_entry((uintptr_t)old.handler))if(apply_action(sig,&old,0))die(115);
 }
 atomic_store_explicit(&initial_done,2,memory_order_release);
}


/* Known-own Native sends use the same physical signal domain as Native
 * action/mask calls. Queue the carrier synchronously: an extra SIGSYS handler
 * hop would make a blocked pthread_kill appear absent when its target unblocks. */
static int native_self_signal(ucontext_t*uc,long*result){
 greg_t*r=uc->uc_mcontext.gregs;long call=r[REG_RAX];int logical;
 if(call==SYS_kill){if((int)r[REG_RDI]!=(int)trusted(SYS_getpid))return 0;logical=(int)r[REG_RSI];}
 else if(call==SYS_tgkill){if((int)r[REG_RDI]!=(int)trusted(SYS_getpid))return 0;logical=(int)r[REG_RDX];}
 else if(call==SYS_tkill){if((int)r[REG_RDI]!=(int)trusted(SYS_gettid))return 0;logical=(int)r[REG_RSI];}
 else return 0;
 if(logical==SIGSTKFLT){*result=-EOPNOTSUPP;return 1;}
 if(logical!=SIGSYS)return 0;
 long second=r[REG_RSI],third=r[REG_RDX];
 if(call==SYS_tgkill)third=SIGSTKFLT;else second=SIGSTKFLT;
 *result=trusted(call,r[REG_RDI],second,third,r[REG_R10],r[REG_R8],r[REG_R9]);return 1;
}

static void dispatch(int sig,siginfo_t*info,void*opaque){
 (void)sig;int saved=errno;ucontext_t*uc=opaque;greg_t*r=uc->uc_mcontext.gregs;
 if(info->si_code!=SYS_USER_DISPATCH){
  record_event(2);
  if(info->si_code==SI_USER||info->si_code==SI_QUEUE)trusted(SYS_kill,trusted(SYS_getpid),SIGSTKFLT);
  else trusted(SYS_tgkill,trusted(SYS_getpid),trusted(SYS_gettid),SIGSTKFLT);
  errno=saved;return;
 }
 if(info->si_arch!=AUDIT_ARCH_X86_64)die(124);
 if(guest_role((uintptr_t)r[REG_RIP]-2)){record_event(1);guest_trap(uc);errno=saved;return;}
 record_event(0);
 profile_native(r[REG_RAX],(uintptr_t)r[REG_RIP],(uintptr_t)info->si_call_addr,(uintptr_t)r[REG_RSP]);
 if(mask_feature&&!legacy_mode&&(r[REG_RAX]==SYS_kill||r[REG_RAX]==SYS_tgkill||r[REG_RAX]==SYS_tkill)){
  long result;if(native_self_signal(uc,&result)){r[REG_RAX]=result;errno=saved;return;}
 }
 if(r[REG_RAX]==SYS_rt_sigprocmask){r[REG_RAX]=native_mask_call(uc);errno=saved;return;}
 if(r[REG_RAX]==SYS_rt_sigpending){r[REG_RAX]=native_pending_call(uc);errno=saved;return;}
 if(r[REG_RAX]==SYS_rt_sigreturn)native_sigreturn_mask(uc);
 if(r[REG_RAX]==SYS_rt_sigaction){r[REG_RAX]=native_action(r[REG_RDI],r);errno=saved;return;}
 /* Temporary-mask calls need their own argument/context protocol. They are
  * explicit stage boundaries, never treated as a mask-free raw syscall. */
 if((r[REG_RAX]==SYS_ppoll&&r[REG_R10])||r[REG_RAX]==SYS_rt_sigsuspend){long error=prepare_wait(uc);if(error)r[REG_RAX]=error;errno=saved;return;}
 if(
    (r[REG_RAX]==SYS_epoll_pwait&&r[REG_R8])||
    r[REG_RAX]==SYS_pselect6||r[REG_RAX]==SYS_rt_sigtimedwait){
  char m[128]="{\"error\":\"sud_arena_temporary_mask_unimplemented\",\"syscall\":";unsigned count=sizeof("{\"error\":\"sud_arena_temporary_mask_unimplemented\",\"syscall\":")-1;char digits[24];unsigned n=0;uint64_t value=r[REG_RAX];do{digits[n++]=(char)('0'+value%10);value/=10;}while(value);while(n)m[count++]=digits[--n];m[count++]='}';m[count++]='\n';
  trusted(SYS_write,2,m,count);die(125);
 }
 r[REG_RIP]=native_thunk((uintptr_t)r[REG_RIP]);errno=saved;
}
int mine_arena_initialize(int (*role)(uint64_t),void(*guest)(void*),void(*event)(int),int original16){
 guest_role=role;guest_trap=guest;record_event=event;atomic_store(&startup16_state,!!original16);
 /* The exact boundary gate preserves the existing signal/restart projection.
  * Keep an explicit diagnostic opt-out without making production pay SIGSYS
  * for every Mine-owned futex, identity query and descriptor control. */
 const char *option=getenv("MINE_NATIVE_BRIDGE_FAST");bridge_fast_enabled=!option||strcmp(option,"0");
 static const int admitted[]={
  SYS_read,SYS_write,SYS_close,SYS_fstat,SYS_lseek,SYS_mmap,SYS_mprotect,SYS_munmap,
  SYS_ioctl,SYS_fcntl,SYS_flock,SYS_dup,SYS_dup3,SYS_pipe2,SYS_openat,
  SYS_getpid,SYS_getppid,SYS_getuid,SYS_geteuid,SYS_getgid,SYS_getegid,SYS_gettid,
  SYS_socket,SYS_socketpair,SYS_bind,SYS_listen,SYS_shutdown,
  SYS_getsockname,SYS_getpeername,SYS_setsockopt,SYS_getsockopt,
  SYS_uname,SYS_futex,SYS_newfstatat,SYS_statx,SYS_readlink,SYS_readlinkat,
  SYS_epoll_create1,SYS_epoll_ctl,SYS_epoll_wait,SYS_eventfd2,SYS_timerfd_create,SYS_timerfd_settime,
  SYS_getdents64,SYS_fstatfs,SYS_prlimit64,SYS_memfd_create,SYS_pidfd_open,
  SYS_arch_prctl,SYS_sched_yield,SYS_sched_setaffinity,SYS_sched_getaffinity,
  SYS_sched_setattr,SYS_sched_getattr,SYS_madvise,SYS_getrusage,SYS_poll,
  SYS_connect,SYS_accept4,SYS_recvfrom,SYS_sendto,SYS_recvmsg,SYS_sendmsg,SYS_readv,SYS_writev,
  SYS_pread64,SYS_pwrite64,SYS_clock_gettime,SYS_clock_getres,SYS_nanosleep,SYS_clock_nanosleep,
  SYS_getrandom,SYS_ftruncate,SYS_fsync,SYS_fdatasync,SYS_getcwd,SYS_chdir,SYS_mkdir,SYS_unlinkat,
  SYS_renameat,SYS_fchmod,SYS_fchown,
   SYS_stat,SYS_lstat,SYS_access,SYS_pipe,SYS_select,SYS_mremap,SYS_dup2,SYS_clone,SYS_exit,SYS_wait4,
   SYS_brk,SYS_getrlimit,SYS_sysinfo,SYS_times,SYS_getpgrp,SYS_getpgid,SYS_getsid,SYS_capget,SYS_statfs,
   SYS_getpriority,SYS_setpriority,SYS_sched_setparam,SYS_sched_getparam,SYS_sched_setscheduler,
   SYS_sched_getscheduler,SYS_sched_get_priority_max,SYS_sched_get_priority_min,SYS_sched_rr_get_interval,
   SYS_mlock,SYS_munlock,SYS_mlockall,SYS_munlockall,SYS_sync,SYS_set_tid_address,SYS_fadvise64,
   SYS_exit_group,SYS_utimes,SYS_ioprio_set,SYS_ioprio_get,SYS_inotify_init,SYS_inotify_add_watch,
   SYS_inotify_rm_watch,SYS_mkdirat,SYS_mknodat,SYS_fchownat,SYS_linkat,SYS_symlinkat,SYS_fchmodat,
   SYS_faccessat,SYS_set_robust_list,SYS_get_robust_list,SYS_splice,SYS_tee,SYS_sync_file_range,
   SYS_vmsplice,SYS_utimensat,SYS_timerfd_gettime,SYS_eventfd,SYS_fallocate,SYS_inotify_init1,
   SYS_preadv,SYS_pwritev,SYS_recvmmsg,SYS_sendmmsg,SYS_syncfs,SYS_getcpu,SYS_renameat2,SYS_membarrier,
   SYS_mlock2,SYS_copy_file_range,SYS_preadv2,SYS_pwritev2,SYS_rseq,SYS_clone3,SYS_close_range,
   SYS_openat2,SYS_faccessat2,SYS_futex_waitv
  };
 for(unsigned i=0;i<sizeof admitted/sizeof *admitted;++i)admit_fast(admitted[i]);
 page=(size_t)sysconf(_SC_PAGESIZE);arena_bytes=page*ARENA_PAGES;
 arena=mmap(0,arena_bytes,PROT_NONE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);if(arena==MAP_FAILED)return errno;
 if(mprotect(arena,page,PROT_READ|PROT_WRITE))return errno;
 const unsigned char helper[]={0x48,0x89,0xf8,0x48,0x89,0xf7,0x48,0x89,0xd6,0x48,0x89,0xca,0x4d,0x89,0xc2,0x4d,0x89,0xc8,0x4c,0x8b,0x4c,0x24,0x08,0x0f,0x05,0xc3};
 const unsigned char restore[]={0x48,0xc7,0xc0,15,0,0,0,0x0f,0x05,0x0f,0x0b};
 memcpy(arena,helper,sizeof helper);memcpy(arena+64,restore,sizeof restore);
 if(mprotect(arena,page,PROT_READ|PROT_EXEC))return errno;
 trusted=(Trusted)arena;restorer=(void(*)(void))(arena+64);
 struct KernelAction action={dispatch,SA_SIGINFO|SA_RESTART|0x04000000,restorer,~0ull};
 long result=trusted(SYS_rt_sigaction,SIGSYS,&action,0,8);return result<0?(int)-result:0;
}
int mine_arena_enter(int physical){
 if(mask_active)return 0;
 incoming_physical=physical||dispatch_mode==DispatchInclusive;
 native_mask_begin();
 if(dispatch_mode!=DispatchExclusive&&inclusive_size){
  long result=trusted(SYS_prctl,PR_SET_SYSCALL_USER_DISPATCH,PR_SYS_DISPATCH_INCLUSIVE_ON,(unsigned long)inclusive_base,(unsigned long)inclusive_size,&selector);
  if(result==0){
   if(dispatch_mode==DispatchUnselected)dispatch_mode=DispatchInclusive;
   native_mask_activate();
   return 0;
  }
  // Every attached thread shares the same carrier for Darwin signal 12.
  if(dispatch_mode==DispatchInclusive){
   trusted(SYS_rt_sigprocmask,SIG_SETMASK,&entry_physical_mask,0,8);
   mask_prepared=0;
   return (int)-result;
  }
 }
 initial_native_actions();
 /* Cache an actual kernel process identity in normal thread attach context.
  * Disabled profiling does not add an identity query or any memory read. */
 if(native_profile&&profile_return_enabled)profile_self_pid=trusted(SYS_getpid);
 /* Publish the immutable restart/projection site while native signals remain
  * blocked. The hot path never allocates a site or changes executable memory. */
 if(bridge_fast_enabled&&!legacy_mode&&projection_enabled&&mask_feature)
  bridge_syscall_site=native_thunk((uintptr_t)mine_native_bridge_syscall_continuation);
 long result=trusted(SYS_prctl,PR_SET_SYSCALL_USER_DISPATCH,PR_SYS_DISPATCH_EXCLUSIVE_ON,arena,arena_bytes,&selector);
 if(result<0){trusted(SYS_rt_sigprocmask,SIG_SETMASK,&entry_physical_mask,0,8);mask_prepared=0;return(int)-result;}
 if(dispatch_mode==DispatchUnselected){
  dispatch_mode=DispatchExclusive;
  mine_native_bridge_gate_required=bridge_fast_enabled;
 }
 native_mask_activate();return 0;
}
int mine_arena_fork_begin(uint64_t *mask) {
    uint64_t held = ~0ull;
    long error = trusted(SYS_rt_sigprocmask, SIG_SETMASK, &held, mask, 8);
    if (error < 0)
        return (int)-error;
    // libc's atfork internals operate on a raw kernel mask. Keep signals
    // blocked until both processes have a dispatch selector again.
    error = trusted(SYS_prctl, PR_SET_SYSCALL_USER_DISPATCH, PR_SYS_DISPATCH_OFF, 0, 0, 0);
    if (error < 0) {
        trusted(SYS_rt_sigprocmask, SIG_SETMASK, mask, 0, 8);
        return (int)-error;
    }
    mask_active = 0;
    mask_prepared = 0;
    return 0;
}
int mine_arena_fork_attach(int child) {
    if (child)
        current_wait = 0;
    return mine_arena_enter(1);
}
void mine_arena_fork_restore(uint64_t mask) {
    if (trusted(SYS_rt_sigprocmask, SIG_SETMASK, &mask, 0, 8))
        die(125);
}
void mine_arena_leave(void){if(mask_active)disable(0);}
/* A completed Guest worker still executes the Native pthread exit tail. Keep
 * the reserved carrier blocked until Linux removes this thread, so process
 * signals cannot be stolen after the Guest join has already completed. */
void mine_arena_retire(void){if(mask_active)disable(1);}
void mine_arena_use_inclusive(uint64_t base, uint64_t size){
  const char *option=getenv("MINE_SUD_INCLUSIVE");
  if(!base||!size||size>UINT64_MAX-base||(option&&!strcmp(option,"0"))){inclusive_base=inclusive_size=0;return;}
  inclusive_base=base;inclusive_size=size;
}
int mine_arena_inclusive(void){return dispatch_mode==DispatchInclusive;}
int mine_arena_attached(void){return mask_active;}
long mine_arena_syscall(long call,long a,long b,long c,long d,long e,long f){return trusted(call,a,b,c,d,e,f);}
uint64_t mine_arena_address(void){return(uintptr_t)arena;}
uint64_t mine_arena_size(void){return arena_bytes;}
