/* SPDX-License-Identifier: MIT -- independent IEEE extended-precision/rounding oracle. */
#include <math.h>
#include <float.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <limits.h>
_Static_assert(sizeof(long double)==16,"x86_64 Darwin storage");
_Static_assert(LDBL_MANT_DIG==64&&LDBL_MAX_EXP==16384,"IEEE80");
static unsigned checks;
static long double (*volatile scale_fn)(long double,int)=ldexpl;
static long double raw(uint64_t mant,uint16_t exp){unsigned char b[16]={0};memcpy(b,&mant,8);memcpy(b+8,&exp,2);long double x;memcpy(&x,b,16);return x;}
static int check(long double x,int n,uint64_t want,uint16_t exp){volatile long double out=scale_fn(x,n);unsigned char b[16];memcpy(b,(const void*)&out,16);uint64_t sig;uint16_t e;memcpy(&sig,b,8);memcpy(&e,b+8,2);checks++;if(sig!=want||e!=exp){fprintf(stderr,"ldexpl80:check%u exponent%d got%04x:%016llx want%04x:%016llx\n",checks,n,e,(unsigned long long)sig,exp,(unsigned long long)want);return 1;}return 0;}
static unsigned short control(void){unsigned short c;__asm__ volatile("fnstcw %0":"=m"(c));return c;}
static void setcontrol(unsigned short c){__asm__ volatile("fldcw %0"::"m"(c));}
static unsigned status(void){unsigned short c;__asm__ volatile("fnstsw %0":"=am"(c));return c;}
#define C(x,n,m,e) do{if(check(x,n,m,e))return 1;}while(0)
int main(void){unsigned short initial=control();setcontrol((initial&~0xf00)|0x300); // nearest, full64bit precision
 uint64_t seed=0x243f6a8885a308d3ULL;
 for(int i=0;i<12000;i++){seed^=seed<<13;seed^=seed>>7;seed^=seed<<17;uint64_t m=seed|0x8000000000000000ULL;int exponent=100+(int)((seed>>19)%32000);int shift=(int)((seed>>39)%101)-50;uint16_t sign=(i&1)?0x8000:0;C(raw(m,sign|exponent),shift,m,sign|(exponent+shift));}
 C(raw(0x8000000000000001ULL,16383),1,0x8000000000000001ULL,16384); // preserves bit below double
 C(1.L,12000,0x8000000000000000ULL,28383);C(1.L,-12000,0x8000000000000000ULL,4383);
 C(1.L,-16445,1,0);C(1.L,-16444,2,0);C(1.L,-16382,0x8000000000000000ULL,1);
 C(raw(1,0),16445,0x8000000000000000ULL,16383);C(raw(1,0),16382,0x8000000000000000ULL,16320);
 C(raw(5,0),-1,2,0);C(raw(3,0),-1,2,0);C(raw(1,0),-1,0,0);
 C(raw(0,0),INT_MAX,0,0);C(raw(0,0x8000),INT_MIN,0,0x8000);
 C(raw(0x8000000000000000ULL,0x7fff),INT_MIN,0x8000000000000000ULL,0x7fff);
 C(raw(0x8000000000000000ULL,0xffff),INT_MAX,0x8000000000000000ULL,0xffff);
 C(raw(0xc000000000001234ULL,0x7fff),3,0xc000000000001234ULL,0x7fff);
 for(int rc=0;rc<4;rc++){setcontrol((initial&~0xf00)|0x300|(rc<<10));
  C(raw(1,0),-1,rc==2?1:0,0);C(raw(1,0x8000),-1,rc==1?1:0,0x8000);
  int posInf=rc==0||rc==2,negInf=rc==0||rc==1;
  C(1.L,INT_MAX,posInf?0x8000000000000000ULL:UINT64_MAX,posInf?0x7fff:0x7ffe);
  C(-1.L,INT_MAX,negInf?0x8000000000000000ULL:UINT64_MAX,negInf?0xffff:0xfffe);
 }
 setcontrol((initial&~0xf00)|0x300);__asm__ volatile("fnclex");volatile long double over=scale_fn(1.L,INT_MAX);(void)over;if((status()&0x28)!=0x28)return 2;checks++;
 __asm__ volatile("fnclex");volatile long double under=scale_fn(1.L,INT_MIN);(void)under;if((status()&0x30)!=0x30)return 3;checks++;
 __asm__ volatile("fnclex");C(raw(0x8000000000000001ULL,0x7fff),0,0xc000000000000001ULL,0x7fff);if(!(status()&1))return 4;checks++;
 __asm__ volatile("fnclex");setcontrol(initial);printf("ldexpl80:%u checks 64bit-significand extended-range subnormal signedzero NaN Inf four-rounding flags stack-ABI\n",checks);return 0;}
