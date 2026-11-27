/* SPDX-License-Identifier: MIT -- select layout/readiness/errors and real own priority. */
#include <sys/select.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <sys/utsname.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <stddef.h>
_Static_assert(sizeof(fd_set)==128,"Darwin fd_set");
_Static_assert(sizeof(struct timeval)==16&&offsetof(struct timeval,tv_usec)==8,"Darwin timeval");
_Static_assert(sizeof(struct utsname)==1280,"Darwin utsname");
static int checks;
#define CHECK(c) do{checks++;if(!(c)){fprintf(stderr,"network-probe:%d:%s errno=%d\n",__LINE__,#c,errno);return 1;}}while(0)
static double now(void){struct timeval t;gettimeofday(&t,0);return t.tv_sec+t.tv_usec/1.e6;}
static int niceValue(void){FILE*f=fopen("/proc/self/stat","r");if(!f)return 999;char text[4096];char*s=fgets(text,sizeof(text),f);fclose(f);if(!s)return 999;s=strrchr(s,')');if(!s)return 999;s++;for(int field=3;field<=19;field++){while(*s==' ')s++;if(field==19)return (int)strtol(s,NULL,10);while(*s&&*s!=' ')s++;}return 999;}
struct Worker{atomic_int entered,cleanups,go;int invalid;};
static void cleanup(void*p){struct Worker*s=p;atomic_fetch_add(&s->cleanups,1);}
static void*blocked(void*p){struct Worker*s=p;pthread_cleanup_push(cleanup,s);atomic_store(&s->entered,1);if(s->invalid)while(!atomic_load(&s->go)){}struct timeval t={2,0};select(s->invalid?1025:0,NULL,NULL,NULL,&t);pthread_cleanup_pop(0);return (void*)0x1234;}
int main(void){fd_set readers,writers,except;int p[2];CHECK(!pipe(p));CHECK(write(p[1],"a",1)==1);FD_ZERO(&readers);FD_ZERO(&writers);FD_ZERO(&except);FD_SET(p[0],&readers);FD_SET(p[1],&writers);FD_SET(p[0],&except);struct timeval t={1,0},saved=t;
 CHECK(select(p[1]+1,&readers,&writers,&except,&t)==2);CHECK(FD_ISSET(p[0],&readers)&&FD_ISSET(p[1],&writers)&&!FD_ISSET(p[0],&except));CHECK(!memcmp(&t,&saved,sizeof(t)));char c;CHECK(read(p[0],&c,1)==1&&c=='a');
 t=(struct timeval){0,20000};double start=now();CHECK(select(0,NULL,NULL,NULL,&t)==0);CHECK((now()-start)*1000>=10);
 int dead=p[0];CHECK(!close(dead));FD_ZERO(&readers);FD_SET(dead,&readers);t=(struct timeval){0,0};errno=0;CHECK(select(dead+1,&readers,NULL,NULL,&t)==-1&&errno==EBADF);CHECK(!close(p[1]));
 errno=0;CHECK(select(-1,NULL,NULL,NULL,&t)==-1&&errno==EINVAL);t=(struct timeval){0,1000000};CHECK(select(0,NULL,NULL,NULL,&t)==-1&&errno==EINVAL);t=(struct timeval){-1,0};CHECK(select(0,NULL,NULL,NULL,&t)==-1&&errno==EINVAL);
 CHECK(__darwin_check_fd_set_overflow(-1,&readers,0)==0);CHECK(__darwin_check_fd_set_overflow(1024,&readers,0)==0);CHECK(__darwin_check_fd_set_overflow(1024,&readers,1)==1);void*heap=malloc(256);CHECK(heap&&__darwin_check_fd_set_overflow(1024,heap,0)==1);free(heap);
 FD_ZERO(&readers);FD_SET(7,&readers);fd_set savedSet;FD_COPY(&readers,&savedSet);t=(struct timeval){0,0};
 errno=0;CHECK(select(1025,&readers,NULL,NULL,&t)==-1&&errno==EINVAL);CHECK(!memcmp(&savedSet,&readers,sizeof(readers)));
 CHECK(FD_ISSET(7,&savedSet));FD_CLR(7,&savedSet);CHECK(!FD_ISSET(7,&savedSet));
 int before=niceValue();CHECK(before>=-20&&before<=19);int target=before<19?before+1:19;CHECK(!setpriority(PRIO_PROCESS,0,target));CHECK(niceValue()==target);errno=0;CHECK(setpriority(123,0,0)==-1&&errno==EINVAL);
 struct Worker s={0};pthread_t thread;CHECK(!pthread_create(&thread,NULL,blocked,&s));while(!atomic_load(&s.entered))usleep(1000);usleep(50000);start=now();CHECK(!pthread_cancel(thread));void*result;CHECK(!pthread_join(thread,&result));CHECK(result==PTHREAD_CANCELED&&atomic_load(&s.cleanups)==1&&(now()-start)*1000<250);
 struct Worker pending={.invalid=1};CHECK(!pthread_create(&thread,NULL,blocked,&pending));while(!atomic_load(&pending.entered))usleep(1000);CHECK(!pthread_cancel(thread));atomic_store(&pending.go,1);CHECK(!pthread_join(thread,&result));CHECK(result==PTHREAD_CANCELED&&atomic_load(&pending.cleanups)==1);
 struct utsname identity;CHECK(!uname(&identity)&&identity.sysname[0]&&identity.release[0]&&identity.machine[0]);printf("{\"case\":\"network_select_priority\",\"checks\":%d,\"nice_before\":%d,\"nice_after\":%d,\"pass\":1}\n",checks,before,target);return 0;}
