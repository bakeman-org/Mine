/* SPDX-License-Identifier: MIT -- ordinary signals and private sampling interrupts. */
#include <mine/system.h>
#include <pthread.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdatomic.h>
#include <errno.h>
#include <unistd.h>
#include <mach/mach.h>
#include <mach/i386/thread_status.h>
struct State {atomic_int entered;int result,error;mach_port_t port;};
static volatile sig_atomic_t seen;
static void handler(int signal){if(signal==SIGUSR1)seen++;}
static void *worker(void*opaque){struct State*s=opaque;s->port=mach_thread_self();atomic_store(&s->entered,1);s->result=poll(0,0,1000);s->error=errno;return 0;}
int main(void){int good=1;if(signal(SIGUSR1,handler)==SIG_ERR)return 2;
 for(int sample=0;sample<2;sample++){
  struct State s={0};pthread_t t;if(pthread_create(&t,0,worker,&s))return 3;
  while(!atomic_load(&s.entered))usleep(1000);usleep(50000);int injected=0;
  if(sample){x86_thread_state64_t regs;mach_msg_type_number_t count=x86_THREAD_STATE64_COUNT;injected=thread_get_state(s.port,x86_THREAD_STATE64,(thread_state_t)&regs,&count);if(!injected&&(!regs.__rip||count!=x86_THREAD_STATE64_COUNT))injected=-1;}
  else injected=pthread_kill(t,SIGUSR1);
  if(pthread_join(t,0))return 4;int ok=!injected&&s.result==-1&&s.error==EINTR&&(sample||seen==1);
  printf("{\"case\":\"%s\",\"injected\":%d,\"result\":%d,\"errno\":%d,\"handler_count\":%d,\"pass\":%d}\n",sample?"private_sampling_existing_eintr":"guest_signal_eintr",injected,s.result,s.error,seen,ok);good=good&&ok;
  if(mach_port_deallocate(mach_task_self(),s.port))return 5;
 }
 return good?0:1;}
