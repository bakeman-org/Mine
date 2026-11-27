/* SPDX-License-Identifier: MIT -- real guest non-local jump semantics. */
#include <setjmp.h>
#include <signal.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sched.h>
#include <limits.h>
_Static_assert(sizeof(jmp_buf)==148,"Darwin x86_64 jmp_buf ABI");
_Static_assert(sizeof(sigjmp_buf)==152,"Darwin x86_64 sigjmp_buf ABI");
_Static_assert(_Alignof(jmp_buf)==4,"Darwin buffer alignment");
static int checks;
#define CHECK(x) do{++checks;if(!(x)){fprintf(stderr,"check %d line %d: %s\n",checks,__LINE__,#x);exit(1);}}while(0)
extern int test_jump_registers(void);
static __attribute__((noinline,noreturn)) void recurse(jmp_buf env,int depth,int value){volatile unsigned char pad[93];memset((void *)pad,depth,sizeof pad);if(depth)recurse(env,depth-1,value);longjmp(env,value);}
static void basic(void){
 struct {uint32_t before;jmp_buf env;uint32_t after;} guarded={.before=0xabcdef01,.after=0x76543210};
 volatile int stage=0;int value=setjmp(guarded.env);if(!value){stage=1;recurse(guarded.env,7,37);}CHECK(stage==1&&value==37);CHECK(guarded.before==0xabcdef01&&guarded.after==0x76543210);
 value=_setjmp(guarded.env);if(!value)_longjmp(guarded.env,0);CHECK(value==1);
 value=_setjmp(guarded.env);if(!value)_longjmp(guarded.env,INT_MIN);CHECK(value==INT_MIN);
 jmp_buf outer,inner;volatile int reached=0;value=setjmp(outer);if(!value){int nested=setjmp(inner);if(!nested)longjmp(inner,5);CHECK(nested==5);reached=1;longjmp(outer,11);}CHECK(value==11&&reached==1);CHECK(!test_jump_registers());
}
static int blocked(int signal){sigset_t mask;if(pthread_sigmask(SIG_BLOCK,NULL,&mask))return -1;return sigismember(&mask,signal);}
static void masks(void){
 sigset_t original,one;CHECK(!pthread_sigmask(SIG_BLOCK,NULL,&original));sigemptyset(&one);sigaddset(&one,SIGUSR1);CHECK(!pthread_sigmask(SIG_BLOCK,&one,NULL));CHECK(blocked(SIGUSR1)==1);
 jmp_buf env;int v=setjmp(env);if(!v){CHECK(!pthread_sigmask(SIG_UNBLOCK,&one,NULL));longjmp(env,12);}CHECK(v==12&&blocked(SIGUSR1)==1);
 v=_setjmp(env);if(!v){CHECK(!pthread_sigmask(SIG_UNBLOCK,&one,NULL));_longjmp(env,13);}CHECK(v==13&&blocked(SIGUSR1)==0);
 v=_setjmp(env);if(!v){CHECK(!pthread_sigmask(SIG_BLOCK,&one,NULL));_longjmp(env,14);}CHECK(v==14&&blocked(SIGUSR1)==1);
 sigjmp_buf sig;v=sigsetjmp(sig,0);if(!v){CHECK(!pthread_sigmask(SIG_UNBLOCK,&one,NULL));siglongjmp(sig,15);}CHECK(v==15&&blocked(SIGUSR1)==0);
 v=sigsetjmp(sig,1);if(!v){CHECK(!pthread_sigmask(SIG_BLOCK,&one,NULL));siglongjmp(sig,16);}CHECK(v==16&&blocked(SIGUSR1)==0);
 v=sigsetjmp(sig,17);if(!v){CHECK(!pthread_sigmask(SIG_BLOCK,&one,NULL));siglongjmp(sig,0);}CHECK(v==1&&blocked(SIGUSR1)==0);CHECK(!pthread_sigmask(SIG_SETMASK,&original,NULL));
}
static sigjmp_buf signal_env;static volatile sig_atomic_t delivered;
static void handle(int signal){if(signal==SIGUSR1){++delivered;siglongjmp(signal_env,23);}}
static void signals(void){
 struct sigaction action={.sa_handler=handle},old;sigemptyset(&action.sa_mask);CHECK(!sigaction(SIGUSR1,&action,&old));sigset_t saved,one;sigemptyset(&one);sigaddset(&one,SIGUSR1);CHECK(!pthread_sigmask(SIG_UNBLOCK,&one,&saved));
 for(int i=0;i<2;i++){int v=sigsetjmp(signal_env,1);if(!v){CHECK(!kill(getpid(),SIGUSR1));CHECK(0);}CHECK(v==23&&delivered==i+1&&blocked(SIGUSR1)==0);}
 CHECK(!pthread_sigmask(SIG_SETMASK,&saved,NULL));CHECK(!sigaction(SIGUSR1,&old,NULL));
}
static void floating(void){
 unsigned short originalCW,savedCW,nowCW,status;unsigned originalMX,savedMX,nowMX;__asm__ volatile("fnstcw %0":"=m"(originalCW));__asm__ volatile("stmxcsr %0":"=m"(originalMX));
 savedCW=(originalCW&~0xc00u)|0x400u;savedMX=(originalMX&~0x6000u)|0x4000u;__asm__ volatile("fldcw %0"::"m"(savedCW));__asm__ volatile("ldmxcsr %0"::"m"(savedMX));
 jmp_buf env;int v=_setjmp(env);if(!v){unsigned short alteredCW=(originalCW&~0xc00u)|0x800u;unsigned alteredMX=(originalMX&~0x6000u)|0x2000u|1u;__asm__ volatile("fldcw %0"::"m"(alteredCW));__asm__ volatile("ldmxcsr %0"::"m"(alteredMX));__asm__ volatile("fldz; fldz; fdivp %%st,%%st(1)":::"st");__asm__ volatile("std":::"cc");_longjmp(env,31);}
 __asm__ volatile("fnstcw %0":"=m"(nowCW));__asm__ volatile("stmxcsr %0":"=m"(nowMX));__asm__ volatile("fnstsw %0":"=m"(status));unsigned long flags;__asm__ volatile("pushfq; popq %0":"=r"(flags));
 // Restore the test caller before assertions/stdio use any FP state.
 __asm__ volatile("fninit; fldcw %0; ldmxcsr %1"::"m"(originalCW),"m"(originalMX));
 CHECK(v==31&&nowCW==savedCW&&nowMX==savedMX);CHECK(!(status&0x3f));CHECK(!(flags&(1ul<<10)));
}
struct Worker {int index,result;};
static void *worker(void *opaque){struct Worker *w=opaque;for(int i=0;i<250;i++){struct {uint32_t a;jmp_buf env;uint32_t b;} guard={.a=0x12345678,.b=0x87654321};int n=_setjmp(guard.env);if(!n){sched_yield();_longjmp(guard.env,w->index+1);}if(n!=w->index+1||guard.a!=0x12345678||guard.b!=0x87654321){w->result=1;break;}}return NULL;}
static void threads(void){pthread_t threads[4];struct Worker work[4]={{0}};for(int i=0;i<4;i++){work[i].index=i;CHECK(!pthread_create(&threads[i],NULL,worker,&work[i]));}for(int i=0;i<4;i++){CHECK(!pthread_join(threads[i],NULL));CHECK(!work[i].result);}}
int main(void){basic();masks();floating();threads();signals();printf("setjmp: %d checks; Darwin contexts masks nested threads signals and FP state passed\n",checks);return 0;}
