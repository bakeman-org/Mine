/* SPDX-License-Identifier: MIT -- authored Mine signed-integer cache contract.
 * Every Create/Retain has exactly one balancing Release. Pointer addresses are
 * compared after release only after a new owned Create has reacquired the value.
 * No raw dictionary callback or caller ownership contract is changed here. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
static unsigned checks;
#define CHECK(x) do{__atomic_add_fetch(&checks,1,__ATOMIC_RELAXED);if(!(x)){fprintf(stderr,"cfnumber-cache line%d: %s\n",__LINE__,#x);exit(1);}}while(0)
static const CFNumberType integerTypes[]={kCFNumberSInt8Type,kCFNumberSInt16Type,kCFNumberSInt32Type,kCFNumberSInt64Type,kCFNumberCharType,kCFNumberShortType,kCFNumberIntType,kCFNumberLongType,kCFNumberLongLongType,kCFNumberCFIndexType,kCFNumberNSIntegerType};
#define COUNT(a) (sizeof(a)/sizeof(*(a)))
static CFNumberRef integer(CFNumberType type,long long value){
#define CREATE(T) do{T x=(T)value;return CFNumberCreate(NULL,type,&x);}while(0)
 switch(type){
 case kCFNumberSInt8Type:case kCFNumberCharType:CREATE(int8_t);
 case kCFNumberSInt16Type:case kCFNumberShortType:CREATE(int16_t);
 case kCFNumberSInt32Type:case kCFNumberIntType:CREATE(int32_t);
 case kCFNumberSInt64Type:case kCFNumberLongLongType:CREATE(int64_t);
 case kCFNumberLongType:case kCFNumberCFIndexType:case kCFNumberNSIntegerType:CREATE(long);
 default:return NULL;
 }
#undef CREATE
}
static const char *integerEncoding(CFNumberType type){switch(type){
 case kCFNumberSInt8Type:case kCFNumberCharType:return @encode(int8_t);
 case kCFNumberSInt16Type:case kCFNumberShortType:return @encode(int16_t);
 case kCFNumberSInt32Type:case kCFNumberIntType:return @encode(int32_t);
 case kCFNumberSInt64Type:case kCFNumberLongLongType:return @encode(int64_t);
 default:return @encode(long);
}}
static void exactInteger(CFNumberRef number,CFNumberType type,long long wanted){
#define GET(T) do{T x=99;CHECK(CFNumberGetValue(number,type,&x));CHECK(x==(T)wanted);break;}while(0)
 CHECK(number);
 switch(type){
 case kCFNumberSInt8Type:case kCFNumberCharType:GET(int8_t);break;
 case kCFNumberSInt16Type:case kCFNumberShortType:GET(int16_t);break;
 case kCFNumberSInt32Type:case kCFNumberIntType:GET(int32_t);break;
 case kCFNumberSInt64Type:case kCFNumberLongLongType:GET(int64_t);break;
 default:GET(long);break;
 }
 CHECK([(NSNumber *)number longLongValue]==wanted);
#undef GET
}
static void pressure(void){@autoreleasepool{
 NSMutableArray *values=[NSMutableArray arrayWithCapacity:256];
 for(unsigned i=0;i<256;i++)[values addObject:[NSNumber numberWithLongLong:100000+(long long)i]];
 CHECK(values.count==256);
}}
struct Race {pthread_mutex_t mutex;pthread_cond_t changed;unsigned ready,created,phase;uintptr_t first[8];};
static struct Race race={PTHREAD_MUTEX_INITIALIZER,PTHREAD_COND_INITIALIZER,0,0,0,{0}};
static void *worker(void *argument){@autoreleasepool{
 unsigned index=(unsigned)(uintptr_t)argument;
 CHECK(!pthread_mutex_lock(&race.mutex));race.ready++;CHECK(!pthread_cond_broadcast(&race.changed));
 while(race.phase<1)CHECK(!pthread_cond_wait(&race.changed,&race.mutex));CHECK(!pthread_mutex_unlock(&race.mutex));
 CFNumberRef first=integer(integerTypes[index],7);CHECK(first);exactInteger(first,kCFNumberSInt64Type,7);
 CHECK(!pthread_mutex_lock(&race.mutex));race.first[index]=(uintptr_t)first;race.created++;CHECK(!pthread_cond_broadcast(&race.changed));
 while(race.phase<2)CHECK(!pthread_cond_wait(&race.changed,&race.mutex));CHECK(!pthread_mutex_unlock(&race.mutex));
 // All eight original Create results remain owned while identities are checked,
 // preventing allocator address reuse from making an uncached baseline pass.
 for(unsigned i=0;i<64;i++){
  CFNumberRef n=integer(integerTypes[(i+index)%COUNT(integerTypes)],7);CHECK(n==first);exactInteger(n,kCFNumberSInt64Type,7);CFRelease(n);
 }
 CFRelease(first);
 }return NULL;}
static void firstUseRace(void){
 pthread_t threads[8];for(unsigned i=0;i<8;i++)CHECK(!pthread_create(threads+i,NULL,worker,(void *)(uintptr_t)i));
 CHECK(!pthread_mutex_lock(&race.mutex));while(race.ready<8)CHECK(!pthread_cond_wait(&race.changed,&race.mutex));race.phase=1;CHECK(!pthread_cond_broadcast(&race.changed));
 while(race.created<8)CHECK(!pthread_cond_wait(&race.changed,&race.mutex));for(unsigned i=1;i<8;i++)CHECK(race.first[i]==race.first[0]);race.phase=2;CHECK(!pthread_cond_broadcast(&race.changed));CHECK(!pthread_mutex_unlock(&race.mutex));
 for(unsigned i=0;i<8;i++){void *result=(void *)1;CHECK(!pthread_join(threads[i],&result)&&!result);}
 pressure();CFNumberRef again=integer(kCFNumberNSIntegerType,7);CHECK((uintptr_t)again==race.first[0]);exactInteger(again,kCFNumberSInt64Type,7);CFRelease(again);
 CHECK(!pthread_cond_destroy(&race.changed));CHECK(!pthread_mutex_destroy(&race.mutex));
}
static void cachedValues(void){
 for(long long value=-1;value<=12;value++){
  CFNumberRef owner=integer(kCFNumberSInt64Type,value);CHECK(owner);uintptr_t identity=(uintptr_t)owner;
  for(unsigned source=0;source<COUNT(integerTypes);source++){
   CFNumberRef n=integer(integerTypes[source],value);CHECK(n==owner);
   for(unsigned target=0;target<COUNT(integerTypes);target++)exactInteger(n,integerTypes[target],value);
   CHECK([(NSNumber *)n isEqualToNumber:[NSNumber numberWithLongLong:value]]);CFRelease(n);
  }
  // Owned Create and two independent Retains can be balanced separately.
  CFNumberRef second=(CFNumberRef)CFRetain(owner),third=(CFNumberRef)CFRetain(owner);CHECK(second==owner&&third==owner);
  CFRelease(owner);exactInteger(second,kCFNumberSInt64Type,value);CFRelease(second);exactInteger(third,kCFNumberSInt64Type,value);CFRelease(third);
  pressure();CFNumberRef again=integer(kCFNumberIntType,value);CHECK((uintptr_t)again==identity);exactInteger(again,kCFNumberSInt64Type,value);CFRelease(again);
 }
}
static void outsideRange(void){
 const long long values[]={-2,13};
 for(unsigned v=0;v<COUNT(values);v++)for(unsigned t=0;t<COUNT(integerTypes);t++){
  CFNumberRef first=integer(integerTypes[t],values[v]),second=integer(integerTypes[t],values[v]);CHECK(first&&second&&first!=second);
  CHECK(!strcmp([(NSNumber *)first objCType],integerEncoding(integerTypes[t])));CHECK(CFEqual(first,second));
  for(unsigned target=0;target<COUNT(integerTypes);target++)exactInteger(first,integerTypes[target],values[v]);CFRelease(first);CFRelease(second);
 }
}
static void floatingValues(void){
 const CFNumberType types[]={kCFNumberFloat32Type,kCFNumberFloatType,kCFNumberFloat64Type,kCFNumberDoubleType,kCFNumberCGFloatType};
 const double values[]={0.,-0.,.25,-.5,1.,12.};
 for(unsigned t=0;t<COUNT(types);t++)for(unsigned v=0;v<COUNT(values);v++){
  BOOL binary32=types[t]==kCFNumberFloat32Type||types[t]==kCFNumberFloatType;float f=(float)values[v];double d=values[v];
  CFNumberRef n=CFNumberCreate(NULL,types[t],binary32?(const void *)&f:(const void *)&d);CHECK(n);
  CHECK(!strcmp([(NSNumber *)n objCType],binary32?@encode(float):@encode(double)));CHECK([(NSNumber *)n doubleValue]==d);
  double converted=99;CHECK(CFNumberGetValue(n,kCFNumberDoubleType,&converted));CHECK(converted==d);
  if(d==0)CHECK(signbit(converted)==signbit(d));
  if(binary32){float got=99;CHECK(CFNumberGetValue(n,kCFNumberFloat32Type,&got));CHECK(!memcmp(&got,&f,sizeof(f)));}else{CHECK(!memcmp(&converted,&d,sizeof(d)));}
  if(d==0||d==1||d==12){CFNumberRef integerOwner=integer(kCFNumberSInt64Type,(long long)d);CHECK(integerOwner&&n!=integerOwner);CFRelease(integerOwner);}
  else {int convertedInteger=99;CHECK(!CFNumberGetValue(n,kCFNumberIntType,&convertedInteger));CHECK(convertedInteger==(int)d);}
  CFRelease(n);
 }
}
int main(void){@autoreleasepool{
 firstUseRace();cachedValues();outsideRange();floatingValues();
 /* Wait-loop diagnostics can vary with scheduling; keep final test output stable. */
 printf("cfnumber-cache: signed -1..12 cross-type identity/ownership/threads, uncached boundaries and distinct float storage passed\n");
 }return 0;}
