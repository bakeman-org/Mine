/* SPDX-License-Identifier: MIT -- authored cancellation, wakeup and poll ABI test. */
#include <mine/system.h>
#include <poll.h>
#include <stdio.h>
#include <stdatomic.h>
#include <unistd.h>
#include <sys/time.h>
#include <dirent.h>
struct State {int fd,mode;atomic_int entered,gate,phase,cleaned,pollresult;};
static void cleanup(void *p){struct State*s=p;atomic_fetch_add(&s->cleaned,1);}
static double now(void){struct timeval t;gettimeofday(&t,0);return t.tv_sec+t.tv_usec/1.e6;}
static void *worker(void *p){struct State*s=p;int value=-2;
 pthread_cleanup_push(cleanup,s);
 if(s->mode==2)pthread_setcancelstate(PTHREAD_CANCEL_DISABLE,0);
 atomic_store(&s->entered,1);
 if(s->mode==1)while(!atomic_load(&s->gate)){}
 struct pollfd f={s->fd,POLLIN,0};value=poll(&f,1,s->mode==0?4000:500);
 atomic_store(&s->pollresult,value);atomic_store(&s->phase,1);
 if(s->mode==2){pthread_setcancelstate(PTHREAD_CANCEL_ENABLE,0);value=poll(&f,1,500);}
 pthread_cleanup_pop(0);
 return (void*)0x1234;
}
static int fdcount(void){DIR*d=opendir("/proc/self/fd");if(!d)return -1;int n=0;while(readdir(d))n++;closedir(d);return n;}
static void *empty(void*p){(void)p;return (void*)(long)(poll(0,0,1)+2);}
int main(void){int all=1;poll(0,0,1);int before=fdcount();
 for(int mode=0;mode<3;mode++){
  int pipefd[2];if(pipe(pipefd))return 2;struct State s={.fd=pipefd[0],.mode=mode};pthread_t t;if(pthread_create(&t,0,worker,&s))return 3;
  while(!atomic_load(&s.entered))usleep(1000);usleep(50000);double start=now();pthread_cancel(t);
  int disabledStayed=1;
  if(mode==1)atomic_store(&s.gate,1);
  if(mode==2){usleep(50000);disabledStayed=!atomic_load(&s.phase);if(write(pipefd[1],"x",1)!=1)return 4;}
  void*result=0;int joined=pthread_join(t,&result);double ms=(now()-start)*1000;
  int ok=!joined&&result==PTHREAD_CANCELED&&atomic_load(&s.cleaned)==1&&ms<250&&disabledStayed&&(mode!=2||atomic_load(&s.pollresult)==1);
  printf("{\"case\":\"poll_cancel_%d\",\"join_ms\":%.3f,\"cancelled\":%d,\"cleanup_count\":%d,\"disabled_waited\":%d,\"pass\":%d}\n",mode,ms,result==PTHREAD_CANCELED,atomic_load(&s.cleaned),disabledStayed,ok);fflush(stdout);all=all&&ok;close(pipefd[0]);close(pipefd[1]);
 }
 int pipefd[2];if(pipe(pipefd)||write(pipefd[1],"a",1)!=1)return 5;struct pollfd f[3]={{pipefd[0],POLLIN,0},{pipefd[0],POLLIN,0},{-1,POLLIN,0}};int ready=poll(f,3,100);int normal=ready==2&&(f[0].revents&POLLIN)&&(f[1].revents&POLLIN)&&!f[2].revents;close(pipefd[0]);close(pipefd[1]);double start=now();int timeout=poll(0,0,20);double ms=(now()-start)*1000;normal=normal&&!timeout&&ms>=10;
 printf("{\"case\":\"poll_ready_count_timeout\",\"ready_count\":%d,\"timeout_ms\":%.3f,\"pass\":%d}\n",ready,ms,normal);all=all&&normal;
 for(int i=0;i<24;i++){pthread_t t;void*value;if(pthread_create(&t,0,empty,0)||pthread_join(t,&value)||value!=(void*)2)return 6;}
 int after=fdcount();int noleak=before>=0&&after==before;printf("{\"case\":\"poll_join_no_fd_growth\",\"before_fds\":%d,\"after_fds\":%d,\"threads\":24,\"pass\":%d}\n",before,after,noleak);all=all&&noleak;return all?0:1;}
