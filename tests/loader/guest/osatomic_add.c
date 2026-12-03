/* SPDX-License-Identifier: MIT -- actual exported RMW, unique tickets and publication checks. */
#include <libkern/OSAtomic.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
_Static_assert(__atomic_always_lock_free(4,0), "native x86_64 atomic32");
enum { workers=4, each=25000, rounds=10000 };
static volatile int32_t counter, state;
static volatile int64_t counter64;
static unsigned char seen[workers*each+1];
static int32_t payload[3];
static void *increment(void *unused){
 (void)unused;unsigned errors=0;
 for(unsigned i=0;i<each;i++){
  int32_t ticket=OSAtomicAdd32Barrier(1,&counter);
  if(ticket<=0||ticket>workers*each)errors++;
  else if(__atomic_exchange_n(&seen[ticket],1,__ATOMIC_RELAXED))errors++;
  if(OSAtomicAdd64Barrier(1,&counter64)<=0)errors++;
 }
 return (void *)(uintptr_t)errors;
}
static void *publish(void *unused){
 (void)unused;
 for(int32_t i=1;i<=rounds;i++){
  while(OSAtomicAdd32Barrier(0,&state)!=0){}
  payload[0]=i;payload[1]=i^0x123456;payload[2]=i+37;
  OSAtomicAdd32Barrier(1,&state);
 }
 return NULL;
}
static void *consume(void *unused){
 (void)unused;unsigned errors=0;
 for(int32_t i=1;i<=rounds;i++){
  while(OSAtomicAdd32Barrier(0,&state)!=1){}
  if(payload[0]!=i||payload[1]!=(i^0x123456)||payload[2]!=i+37)errors++;
  OSAtomicAdd32Barrier(-1,&state);
 }
 return (void *)(uintptr_t)errors;
}
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"osatomic-add:%d %s\n",__LINE__,#x);return 1;}}while(0)
int main(void){
 volatile int32_t n=7;
 CHECK(OSAtomicAdd32Barrier(5,&n)==12 && n==12);
 CHECK(OSAtomicAdd32Barrier(-20,&n)==-8 && n==-8);
 CHECK(OSAtomicAdd32Barrier(0,&n)==-8 && n==-8);
 n=INT32_MAX;CHECK(OSAtomicAdd32Barrier(1,&n)==INT32_MIN && n==INT32_MIN);
 CHECK(OSAtomicAdd32Barrier(-1,&n)==INT32_MAX && n==INT32_MAX);
 n=0;CHECK(OSAtomicAdd32Barrier(INT32_MIN,&n)==INT32_MIN);
 CHECK(OSAtomicAdd32Barrier(INT32_MAX,&n)==-1);
 volatile int64_t n64=7;
 CHECK(OSAtomicAdd64Barrier(5,&n64)==12 && n64==12);
 CHECK(OSAtomicAdd64Barrier(-20,&n64)==-8 && n64==-8);
 CHECK(OSAtomicAdd64Barrier(0,&n64)==-8 && n64==-8);
 n64=INT64_MAX;CHECK(OSAtomicAdd64Barrier(1,&n64)==INT64_MIN && n64==INT64_MIN);
 n64=0;CHECK(OSAtomicAdd64Barrier(INT64_MIN,&n64)==INT64_MIN && n64==INT64_MIN);
 pthread_t threads[workers];
 for(unsigned i=0;i<workers;i++)CHECK(pthread_create(&threads[i],NULL,increment,NULL)==0);
 for(unsigned i=0;i<workers;i++){void *status;CHECK(pthread_join(threads[i],&status)==0 && status==NULL);}
 CHECK(OSAtomicAdd32Barrier(0,&counter)==workers*each);
 CHECK(OSAtomicAdd64Barrier(0,&counter64)==workers*each);
 for(unsigned i=1;i<=workers*each;i++)CHECK(seen[i]==1);
 pthread_t writer,reader;CHECK(pthread_create(&writer,NULL,publish,NULL)==0);CHECK(pthread_create(&reader,NULL,consume,NULL)==0);
 void *status;CHECK(pthread_join(writer,&status)==0 && status==NULL);CHECK(pthread_join(reader,&status)==0 && status==NULL);
 CHECK(OSAtomicAdd32Barrier(0,&state)==0);
 printf("osatomic-add:%u checks return-new wrap 4-thread100000unique 10000-publications\n",checks);return 0;
}
