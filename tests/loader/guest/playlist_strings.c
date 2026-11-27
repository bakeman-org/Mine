/* SPDX-License-Identifier: MIT -- independently authored bounded search/field splitting checks. */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <sys/mman.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"playlist-strings:%d %s\n",__LINE__,#x);return 1;}}while(0)
static const char *expected(const char *hay,const char *needle,size_t limit){
 if(!needle[0])return hay;
 for(size_t at=0;at<limit && hay[at];at++){
  size_t n=0;
  while(needle[n] && at+n<limit && hay[at+n] && hay[at+n]==needle[n])n++;
  if(!needle[n])return hay+at;
 }
 return NULL;
}
int main(void){
 const char sample[]="abababc";
 CHECK(strnstr(sample,"",0)==sample);CHECK(!strnstr(sample,"a",0));
 CHECK(strnstr(sample,"ababc",7)==sample+2);CHECK(!strnstr(sample,"ababc",6));
 CHECK(!strnstr("abc\0abc","cab",7));const char tail[]="abc";CHECK(strnstr(tail,"c",3)==tail+2);
 char hay[5],needle[4];
 for(unsigned i=0;i<81;i++)for(unsigned j=0;j<27;j++){
  unsigned h=i,n=j;for(unsigned x=0;x<4;x++){hay[x]="ab\0"[h%3];h/=3;}hay[4]=0;
  for(unsigned x=0;x<3;x++){needle[x]="ab\0"[n%3];n/=3;}needle[3]=0;
  for(size_t limit=0;limit<6;limit++)CHECK(strnstr(hay,needle,limit)==expected(hay,needle,limit));
 }
 char *pages=mmap(NULL,8192,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON,-1,0);CHECK(pages!=MAP_FAILED);
 CHECK(mprotect(pages+4096,4096,PROT_NONE)==0);memcpy(pages+4093,"abc",3);
 CHECK(strnstr(pages+4093,"bc",3)==pages+4094);CHECK(!strnstr(pages+4093,"bcd",3));
 CHECK(strnstr(pages+4096,"",0)==pages+4096);CHECK(!strnstr(pages+4096,"a",0));
 CHECK(munmap(pages,8192)==0);
 char text[] = ",alpha::beta,";char *next=text,*field;
 const char *fields[]={"","alpha","","beta",""};size_t offsets[]={0,1,7,8,13};
 for(unsigned i=0;i<5;i++){field=strsep(&next,",:");CHECK(field==text+offsets[i] && !strcmp(field,fields[i]));}
 CHECK(next==NULL && strsep(&next,",:")==NULL);
 char whole[]="a,b",*p=whole;CHECK(strsep(&p,"")==whole && !strcmp(whole,"a,b") && !p);
 char empty[]="";p=empty;CHECK(strsep(&p,",")==empty && !p && strsep(&p,",")==NULL);
 char high[]={(char)0x80,'a',(char)0xff,'b',0},delimiters[]={(char)0x80,(char)0xff,0};p=high;
 CHECK(strsep(&p,delimiters)==high && !*high);CHECK(strsep(&p,delimiters)==high+1 && !strcmp(high+1,"a"));
 CHECK(strsep(&p,delimiters)==high+3 && !strcmp(high+3,"b") && !p);
 printf("playlist-strings:%u checks bounded overlap NUL guard-page empty fields identity high-byte delimiters\n",checks);return 0;
}
