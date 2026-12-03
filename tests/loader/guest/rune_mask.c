/* SPDX-License-Identifier: MIT -- independently authored class-bit and locale checks. */
#include <ctype.h>
#include <locale.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <xlocale.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"rune-mask:%d %s\n",__LINE__,#x);return 1;}}while(0)
static unsigned expected_ascii(unsigned c){
 unsigned bits=0;int digit=c>='0'&&c<='9',upper=c>='A'&&c<='Z',lower=c>='a'&&c<='z';
 if(c<32||c==127)bits|=_CTYPE_C;
 if(upper||lower)bits|=_CTYPE_A;
 if(upper)bits|=_CTYPE_U;
 if(lower)bits|=_CTYPE_L;
 if(digit)bits|=_CTYPE_D;
 if(digit||(c>='A'&&c<='F')||(c>='a'&&c<='f'))bits|=_CTYPE_X;
 if(c>=32&&c<=126)bits|=_CTYPE_R;
 if(c>=33&&c<=126){bits|=_CTYPE_G;if(!upper&&!lower&&!digit)bits|=_CTYPE_P;}
 if(c==' '||c=='\t'||c=='\n'||c=='\v'||c=='\f'||c=='\r')bits|=_CTYPE_S;
 if(c==' '||c=='\t')bits|=_CTYPE_B;
 return bits;
}
static void *worker(void *opaque){
 locale_t locale=opaque;
 if(uselocale(locale)!=LC_GLOBAL_LOCALE)return (void*)1;
 for(unsigned i=0;i<100;i++){
  if(__maskrune(0xe9,_CTYPE_A|_CTYPE_L)!=(_CTYPE_A|_CTYPE_L) || __maskrune(0x4e2d,_CTYPE_A)!=_CTYPE_A ||
     __maskrune('9',_CTYPE_A|_CTYPE_D)!=_CTYPE_D || __maskrune(-1,_CTYPE_A))return (void*)2;
 }
 if(uselocale(LC_GLOBAL_LOCALE)!=locale || __maskrune(0xe9,_CTYPE_A))return (void*)3;
 return NULL;
}
int main(void){
 CHECK(setlocale(LC_ALL,"C")!=NULL);
 const unsigned long mask=_CTYPE_A|_CTYPE_C|_CTYPE_D|_CTYPE_G|_CTYPE_L|_CTYPE_P|_CTYPE_S|_CTYPE_U|_CTYPE_X|_CTYPE_B|_CTYPE_R;
 const unsigned long singles[]={_CTYPE_A,_CTYPE_C,_CTYPE_D,_CTYPE_G,_CTYPE_L,_CTYPE_P,_CTYPE_S,_CTYPE_U,_CTYPE_X,_CTYPE_B,_CTYPE_R};
 for(unsigned c=0;c<128;c++){
  CHECK((unsigned)__maskrune(c,mask)==expected_ascii(c));
  for(unsigned i=0;i<11;i++)CHECK((unsigned)__maskrune(c,singles[i])==(expected_ascii(c)&singles[i]));
  CHECK(__maskrune(c,0)==0);
 }
 CHECK(__maskrune('A',_CTYPE_A|_CTYPE_D)==_CTYPE_A && __maskrune('9',_CTYPE_A|_CTYPE_D)==_CTYPE_D);
 CHECK(__maskrune(-1,mask)==0 && __maskrune(-2147483647-1,mask)==0);
 CHECK(__maskrune(0xe9,mask)==0 && __maskrune(0x4e2d,mask)==0);
 locale_t utf8=newlocale(LC_ALL_MASK,"C.UTF-8",NULL);CHECK(utf8!=NULL);
 CHECK(uselocale(utf8)==LC_GLOBAL_LOCALE);
 CHECK(__maskrune_l(0xe9,_CTYPE_A|_CTYPE_L,utf8)==(_CTYPE_A|_CTYPE_L) &&
       __maskrune_l(0x4e2d,_CTYPE_A,NULL)==0 &&
       __maskrune_l(0xe9,_CTYPE_A,LC_GLOBAL_LOCALE)==0 &&
       __maskrune_l(-1,mask,utf8)==0);
 CHECK(__maskrune(0xe9,_CTYPE_A|_CTYPE_G|_CTYPE_L|_CTYPE_R)==(_CTYPE_A|_CTYPE_G|_CTYPE_L|_CTYPE_R));
 CHECK(__maskrune(0x4e2d,_CTYPE_A|_CTYPE_G|_CTYPE_R)==(_CTYPE_A|_CTYPE_G|_CTYPE_R));
 CHECK(__maskrune(0xd800,mask)==0 && __maskrune(0x110000,mask)==0);
 printf("rune-mask:existing-narrow-wide-difference E9 narrow=%d wide=%d rune=%d\n",isalpha(0xe9)!=0,iswalpha(0xe9)!=0,__maskrune(0xe9,_CTYPE_A)!=0);
 CHECK(uselocale(LC_GLOBAL_LOCALE)==utf8);
 pthread_t threads[4];for(unsigned i=0;i<4;i++)CHECK(pthread_create(&threads[i],NULL,worker,utf8)==0);
 for(unsigned i=0;i<4;i++){void *status;CHECK(pthread_join(threads[i],&status)==0 && status==NULL);}
 CHECK(__maskrune(0xe9,_CTYPE_A)==0);CHECK(freelocale(utf8)==0);
 printf("rune-mask:%u checks 11 class bits ASCII Unicode current/thread locale negative-runes\n",checks);return 0;
}
