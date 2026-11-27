/* SPDX-License-Identifier: MIT -- real FILE scans, exact remaining bytes, locales and legacy data ABI. */
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <stdint.h>
#include <string.h>
#include <locale.h>
#include <xlocale.h>
#include <wchar.h>
#include <errno.h>
#include <pthread.h>
#include <unistd.h>
#include <fcntl.h>
_Static_assert(sizeof(__mb_cur_max)==sizeof(int),"legacy MB_CUR_MAX data is int");
static unsigned checks;
#define CHECK(x) do{__atomic_add_fetch(&checks,1,__ATOMIC_RELAXED);if(!(x)){fprintf(stderr,"stdio-scan line%d: %s errno%d\n",__LINE__,#x,errno);exit(1);}}while(0)
static FILE *input(const void *bytes,size_t n){FILE *f=tmpfile();CHECK(f);CHECK(fwrite(bytes,1,n,f)==n);rewind(f);return f;}
static FILE *text(const char *s){return input(s,strlen(s));}
static int variadic(FILE *f,const char *format,...){va_list args;va_start(args,format);int n=vfscanf(f,format,args);va_end(args);return n;}
static int variadic_l(FILE *f,locale_t l,const char *format,...){va_list args;va_start(args,format);int n=vfscanf_l(f,l,format,args);va_end(args);return n;}
static void files(void){
 FILE *f=text("12x 34");int n=-1;CHECK(fscanf(f,"%d",&n)==1&&n==12);CHECK(ftell(f)==2&&fgetc(f)=='x'&&fwide(f,0)==-1);CHECK(fscanf(f,"%d",&n)==1&&n==34);CHECK(fscanf(f,"%d",&n)==EOF&&feof(f)&&!ferror(f));CHECK(!fclose(f));
 f=text("x12");n=73;CHECK(fscanf(f,"%d",&n)==0&&n==73&&!feof(f));CHECK(fgetc(f)=='x');CHECK(!fclose(f));
 f=text("");CHECK(fscanf(f,"%d",&n)==EOF&&feof(f)&&!ferror(f));CHECK(ungetc('7',f)=='7'&&!feof(f));CHECK(fscanf(f,"%d",&n)==1&&n==7);clearerr(f);CHECK(!feof(f)&&!ferror(f));CHECK(!fclose(f));
 f=text("abc XYZrest");char word[4]={0};int consumed=-1;CHECK(fscanf(f,"%*3[abc] %3s%n",word,&consumed)==1&&!strcmp(word,"XYZ")&&consumed==7);CHECK(fgetc(f)=='r');CHECK(!fclose(f));
 f=text(" \nA");char pair[3]={1,1,99};CHECK(fscanf(f,"%2c",pair)==1&&pair[0]==' '&&pair[1]=='\n'&&pair[2]==99&&fgetc(f)=='A');CHECK(!fclose(f));
 const char binary[]={'A',0,'B','C'};f=input(binary,sizeof(binary));char got[4]={9,9,9,9};CHECK(fscanf(f,"%3c",got)==1&&!memcmp(got,binary,3)&&got[3]==9&&fgetc(f)=='C');CHECK(!fclose(f));
 f=text("1 2 3 4 5 6 7 8 9!");int values[9]={0};CHECK(variadic(f,"%d%d%d%d%d%d%d%d%d",values,values+1,values+2,values+3,values+4,values+5,values+6,values+7,values+8)==9);for(int i=0;i<9;i++)CHECK(values[i]==i+1);CHECK(fgetc(f)=='!');CHECK(!fclose(f));
 f=text("-8 -16000 -123456789 -1234567890123 1.5 2.25 1.0000000000000000001Z");signed char c;short sh;long lo;long long ll;float a;double b;long double wide;
 CHECK(fscanf(f,"%hhd%hd%ld%lld%f%lf%Lf",&c,&sh,&lo,&ll,&a,&b,&wide)==7);CHECK(c==-8&&sh==-16000&&lo==-123456789&&ll==-1234567890123LL&&a==1.5f&&b==2.25&&wide>1.L&&fgetc(f)=='Z');CHECK(!fclose(f));
 int pipes[2];CHECK(!pipe(pipes));f=fdopen(pipes[0],"r");CHECK(f);CHECK(write(pipes[1],"12x",3)==3);
 // Writer stays open: a whole-line/whole-file pre-read would block here.
 CHECK(fscanf(f,"%d",&n)==1&&n==12&&fgetc(f)=='x');CHECK(!close(pipes[1]));CHECK(fscanf(f,"%d",&n)==EOF&&feof(f));CHECK(!fclose(f));
 CHECK(!pipe(pipes));f=fdopen(pipes[1],"w");CHECK(f);errno=0;CHECK(fscanf(f,"%d",&n)==EOF&&errno==EBADF);CHECK(!fclose(f));CHECK(!close(pipes[0]));
 CHECK(!pipe(pipes));CHECK(!fcntl(pipes[0],F_SETFL,O_NONBLOCK));f=fdopen(pipes[0],"r");CHECK(f);errno=0;
 CHECK(fscanf(f,"%d",&n)==EOF&&errno==EAGAIN&&ferror(f)&&!feof(f));clearerr(f);CHECK(!ferror(f));
 CHECK(write(pipes[1],"9x",2)==2);CHECK(fscanf(f,"%d",&n)==1&&n==9&&fgetc(f)=='x');CHECK(!fclose(f));CHECK(!close(pipes[1]));
}
static void *locale_worker(void *arg){locale_t utf8=arg;locale_t old=uselocale(utf8);CHECK(old==LC_GLOBAL_LOCALE);CHECK(__mb_cur_max==1&&MB_CUR_MAX==4);FILE *f=text("\xe4\xb8\xad!");wchar_t ch=0;CHECK(fscanf(f,"%lc",&ch)==1&&ch==0x4e2d&&fgetc(f)=='!');CHECK(!fclose(f));CHECK(uselocale(old)==utf8);CHECK(__mb_cur_max==1&&MB_CUR_MAX==1);return NULL;}
static void locales(void){
 CHECK(setlocale(LC_ALL,"C")&&__mb_cur_max==1&&MB_CUR_MAX==1);
 locale_t utf8=newlocale(LC_ALL_MASK,"C.UTF-8",NULL);CHECK(utf8);
 FILE *f=text("\xe4\xb8\xad 1.5!");wchar_t ch=0;double d=0;CHECK(fscanf_l(f,utf8,"%lc %lf",&ch,&d)==2&&ch==0x4e2d&&d==1.5&&fgetc(f)=='!');CHECK(__mb_cur_max==1&&MB_CUR_MAX==1);CHECK(!fclose(f));
 f=text("1 2 3 4 5 6 7");int a[7]={0};CHECK(variadic_l(f,LC_C_LOCALE,"%d%d%d%d%d%d%d",a,a+1,a+2,a+3,a+4,a+5,a+6)==7);for(int i=0;i<7;i++)CHECK(a[i]==i+1);CHECK(!fclose(f));
 f=text("17!");errno=0;CHECK(fscanf_l(f,(locale_t)(uintptr_t)0x7654,"%d",a)==EOF&&errno==EINVAL&&ftell(f)==0&&!feof(f));CHECK(!fclose(f));
 pthread_t threads[4];for(int i=0;i<4;i++)CHECK(!pthread_create(threads+i,NULL,locale_worker,utf8));for(int i=0;i<4;i++){void *result=(void *)1;CHECK(!pthread_join(threads[i],&result)&&!result);}
 locale_t explicitC=newlocale(LC_ALL_MASK,"C",NULL);CHECK(explicitC);CHECK(uselocale(explicitC)==LC_GLOBAL_LOCALE);CHECK(setlocale(LC_CTYPE,"C.UTF-8")&&__mb_cur_max==4&&MB_CUR_MAX==1);
 CHECK(setlocale(LC_NUMERIC,"C")&&__mb_cur_max==4);CHECK(!setlocale(LC_CTYPE,"Mine_no_such_locale")&&__mb_cur_max==4);CHECK(setlocale(LC_CTYPE,NULL)&&__mb_cur_max==4);
 CHECK(uselocale(LC_GLOBAL_LOCALE)==explicitC);CHECK(MB_CUR_MAX==4&&__mb_cur_max==4);CHECK(setlocale(LC_ALL,"C")&&MB_CUR_MAX==1&&__mb_cur_max==1);CHECK(!freelocale(explicitC));CHECK(!freelocale(utf8));
}
int main(void){CHECK(setlocale(LC_ALL,"C"));files();locales();printf("stdio-scan: %u checks; FILE remaining bytes/pipe EOF/va-list/locale and legacy MB_CUR_MAX data passed\n",__atomic_load_n(&checks,__ATOMIC_RELAXED));return 0;}
