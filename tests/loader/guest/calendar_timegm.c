/* SPDX-License-Identifier: MIT -- authored UTC conversion and normalization oracle. */
#include <time.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <errno.h>
#include <locale.h>
#include <xlocale.h>
#include <pthread.h>
extern time_t timegm(struct tm *);
_Static_assert(sizeof(time_t)==8,"Darwin x86_64 time_t");
_Static_assert(sizeof(struct tm)==56,"Darwin x86_64 tm ABI");
_Static_assert(offsetof(struct tm,tm_gmtoff)==40,"Darwin UTC offset field ABI");
static unsigned checks;
#define CHECK(x) do{__atomic_add_fetch(&checks,1,__ATOMIC_RELAXED);if(!(x)){fprintf(stderr,"timegm line%d: %s errno%d\n",__LINE__,#x,errno);exit(1);}}while(0)
static struct tm civil(int year,int month,int day,int hour,int minute,int second,int dst){
 struct tm t={0};t.tm_year=year-1900;t.tm_mon=month-1;t.tm_mday=day;t.tm_hour=hour;t.tm_min=minute;t.tm_sec=second;
 t.tm_isdst=dst;t.tm_wday=99;t.tm_yday=99;t.tm_gmtoff=36000;t.tm_zone="caller-zone";return t;
}
static void converted(struct tm input,time_t expected,int year,int month,int day,int hour,int minute,int second,int weekday,int yearday){
 errno=73;time_t result=timegm(&input);int after=errno;
 CHECK(result==expected);CHECK(after==73);
 CHECK(input.tm_year==year-1900&&input.tm_mon==month-1&&input.tm_mday==day);
 CHECK(input.tm_hour==hour&&input.tm_min==minute&&input.tm_sec==second);
 CHECK(input.tm_wday==weekday&&input.tm_yday==yearday);
 CHECK(input.tm_gmtoff==0&&input.tm_isdst==0);
}
static void *thread(void *argument){locale_t utf8=argument;locale_t previous=uselocale(utf8);CHECK(previous);
 converted(civil(1969,12,31,23,59,59,1),(time_t)-1,1969,12,31,23,59,59,3,364);
 CHECK(uselocale(previous)==utf8);return NULL;
}
int main(void){
 const char *oldTZ=getenv("TZ");char *savedTZ=oldTZ?strdup(oldTZ):NULL;char *savedLocale=strdup(setlocale(LC_ALL,NULL));CHECK(savedLocale);
 const char *zones[]={"UTC","America/New_York","Asia/Shanghai"};
 for(unsigned z=0;z<sizeof(zones)/sizeof(*zones);z++){
  CHECK(!setenv("TZ",zones[z],1));tzset();
  for(int dst=-1;dst<=1;dst++)converted(civil(1970,1,1,0,0,0,dst),0,1970,1,1,0,0,0,4,0);
  CHECK(!strcmp(getenv("TZ"),zones[z]));
 }
 // -1 is a valid UTC timestamp; it must normalize the input and retain errno.
 converted(civil(1969,12,31,23,59,59,1),(time_t)-1,1969,12,31,23,59,59,3,364);
 converted(civil(2000,2,29,0,0,0,-1),(time_t)951782400,2000,2,29,0,0,0,2,59);
 // Century 1900 is not a leap year; February29 normalizes to March1.
 converted(civil(1900,2,29,0,0,0,1),(time_t)-2203891200LL,1900,3,1,0,0,0,4,59);
 // Overflowing civil fields normalize together, rather than being rejected.
 converted(civil(2000,2,30,25,-1,61,1),(time_t)951958801,2000,3,2,1,0,1,4,61);
 converted(civil(1970,0,32,0,0,0,-1),0,1970,1,1,0,0,0,4,0);
 converted(civil(1970,13,0,0,0,0,1),(time_t)31449600,1970,12,31,0,0,0,4,364);
 locale_t utf8=newlocale(LC_ALL_MASK,"C.UTF-8",NULL),bytes=newlocale(LC_ALL_MASK,"C",NULL);CHECK(utf8&&bytes);
 locale_t initial=uselocale(NULL);CHECK(initial);
 CHECK(setlocale(LC_ALL,"C.UTF-8"));CHECK(uselocale(bytes)==initial);
 converted(civil(2000,2,29,0,0,0,1),(time_t)951782400,2000,2,29,0,0,0,2,59);
 CHECK(uselocale(utf8)==bytes);CHECK(setlocale(LC_ALL,"C"));
 converted(civil(1970,1,1,0,0,0,-1),0,1970,1,1,0,0,0,4,0);
 pthread_t worker;CHECK(!pthread_create(&worker,NULL,thread,utf8));void *result=(void *)1;CHECK(!pthread_join(worker,&result)&&!result);
 CHECK(uselocale(initial)==utf8);CHECK(!freelocale(utf8)&&!freelocale(bytes));CHECK(setlocale(LC_ALL,savedLocale));free(savedLocale);
 CHECK(savedTZ?!setenv("TZ",savedTZ,1):!unsetenv("TZ"));free(savedTZ);tzset();
 printf("timegm: %u checks; UTC epoch/valid minus-one, leap normalization, TZ and locale independence, tm56/offset40 passed\n",__atomic_load_n(&checks,__ATOMIC_RELAXED));return 0;
}
