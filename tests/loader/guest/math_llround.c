/* SPDX-License-Identifier: MIT -- independent integer/IEEE-bit rounding oracle. */
#include <math.h>
#include <stdint.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
static long long (*volatile rounded)(double)=llround;
static unsigned checks,savedMX;
static unsigned short savedCW;
static unsigned mx(void){unsigned c;__asm__ volatile("stmxcsr %0":"=m"(c));return c;}
static void setmx(unsigned c){__asm__ volatile("ldmxcsr %0"::"m"(c));}
static unsigned short cw(void){unsigned short c;__asm__ volatile("fnstcw %0":"=m"(c));return c;}
static void setcw(unsigned short c){__asm__ volatile("fldcw %0"::"m"(c));}
static unsigned flags(void){unsigned short c;__asm__ volatile("fnstsw %0":"=am"(c));return c|mx();}
static void clean(void){__asm__ volatile("fnclex");setmx(mx()&~0x3fu);}
static void restore(void){__asm__ volatile("fnclex");setcw(savedCW);setmx(savedMX);}
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"llround check%u line%d: %s\n",checks,__LINE__,#x);restore();return 1;}}while(0)
static double raw(uint64_t u){double x;memcpy(&x,&u,8);return x;}
int main(void){savedCW=cw();savedMX=mx();unsigned observedInexact=0;uint64_t seed=UINT64_C(0x95d3ba72f0c83e61);
 for(unsigned mode=0;mode<4;mode++){
  setcw((savedCW&~0xc00u)|0x3fu|(mode<<10));setmx((savedMX&~(0x6000u|0x8040u|0x3fu))|0x1f80u|(mode<<13));
  for(int q=-4096;q<=4096;q++){
   double x=q*.25;long long want=q<0?-((-q+2)/4):(q+2)/4;clean();long long got=rounded(x);CHECK(got==want);CHECK(!(flags()&1));if(flags()&0x20)observedInexact=1;
  }
  struct {double x;long long want;} edge[]={
   {0.,0},{-0.,0},{.5,1},{-.5,-1},{1.5,2},{-1.5,-2},{2.5,3},{-2.5,-3},
   {0x1p-1074,0},{-0x1p-1074,0},{0x1.fffffffffffffp51,4503599627370496LL},{-0x1.fffffffffffffp51,-4503599627370496LL},
   {0x1.0000000000001p51,2251799813685249LL},{-0x1.0000000000001p51,-2251799813685249LL},
   {0x1.fffffffffffffp62,9223372036854774784LL},{-0x1.fffffffffffffp62,-9223372036854774784LL},{-0x1p63,LLONG_MIN}
  };
  for(unsigned i=0;i<sizeof(edge)/sizeof(*edge);i++){clean();CHECK(rounded(edge[i].x)==edge[i].want);CHECK(!(flags()&1));}
  for(int i=0;i<512;i++){
   seed^=seed<<13;seed^=seed>>7;seed^=seed<<17;unsigned e=52+(seed%11);uint64_t fraction=seed&UINT64_C(0xfffffffffffff),magnitude=((UINT64_C(1)<<52)|fraction)<<(e-52);uint64_t sign=i&1?UINT64_C(0x8000000000000000):0;
   double x=raw(sign|((uint64_t)(e+1023)<<52)|fraction);long long want=sign?-(long long)magnitude:(long long)magnitude;clean();CHECK(rounded(x)==want);CHECK(!(flags()&1));
  }
  double invalid[]={INFINITY,-INFINITY,NAN,raw(UINT64_C(0x7ff0000000000001)),0x1p63,-0x1.0000000000001p63};
  for(unsigned i=0;i<sizeof(invalid)/sizeof(*invalid);i++){clean();errno=777;volatile long long result=rounded(invalid[i]);(void)result;CHECK(flags()&1);CHECK(errno==777);}
  CHECK(((mx()>>13)&3)==mode&&((cw()>>10)&3)==mode);
 }
 restore();printf("llround: %u checks; four-mode half-away integer-bit oracle, signed limits/subnormal/NaN/Inf FE_INVALID; upstream-fractional-FE_INEXACT=%u\n",checks,observedInexact);return 0;
}
