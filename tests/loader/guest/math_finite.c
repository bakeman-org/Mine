/* SPDX-License-Identifier: MIT -- independently authored IEEE754 bit oracle. */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <errno.h>
#include <stdlib.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"math-finite:%d %s\n",__LINE__,#x);exit(1);}}while(0)
static int (*volatile classify)(double)=__isfinited;
static void one(uint64_t bits){
 union{uint64_t bits;double value;}u={bits};int expected=(bits&UINT64_C(0x7ff0000000000000))!=UINT64_C(0x7ff0000000000000);errno=EOVERFLOW;int actual=classify(u.value);CHECK(actual==expected);CHECK(errno==EOVERFLOW);
}
int main(void){
 const uint64_t fractions[]={0,1,UINT64_C(0x8000000000000),UINT64_C(0xfffffffffffff)};
 for(unsigned sign=0;sign<2;sign++)for(unsigned exp=0;exp<2048;exp++)for(unsigned frac=0;frac<4;frac++)one(((uint64_t)sign<<63)|((uint64_t)exp<<52)|fractions[frac]);
 uint64_t state=UINT64_C(0x173adc967e);for(unsigned i=0;i<65536;i++){state^=state<<13;state^=state>>7;state^=state<<17;one(state);}
 printf("math-finite:%u checks external double ABI IEEE754 zero subnormal normal infinity NaN signs and errno\n",checks);return 0;
}
