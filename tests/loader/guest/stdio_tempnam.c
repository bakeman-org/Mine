/* SPDX-License-Identifier: MIT -- authored tempnam name/ownership/directory tests. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <dlfcn.h>
#include <pthread.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"tempnam:%u line%d %s errno%d\n",checks,__LINE__,#x,errno);return 1;}}while(0)
static char a[1024],b[1024];
static int absent(const char*p){struct stat st;return lstat(p,&st)==-1&&errno==ENOENT;}
static int starts(const char*p,const char*d,const char*prefix){size_t n=strlen(d);return !strncmp(p,d,n)&&p[n]=='/'&&!strncmp(p+n+1,prefix,strlen(prefix));}
static void*worker(void*unused){(void)unused;for(int i=0;i<128;i++){char *s=tempnam(a,"parallel");if(!s||!starts(s,a,"parallel")||!absent(s))return(void*)1;free(s);}return NULL;}
int main(int argc,char**argv){(void)argv;CHECK(argc==1);char owned[]="/tmp/mine-stdio-tempnam-XXXXXX";CHECK(mkdtemp(owned));CHECK(snprintf(a,sizeof a,"%s/a",owned)>0);CHECK(snprintf(b,sizeof b,"%s/b",owned)>0);CHECK(!mkdir(a,0700));CHECK(!mkdir(b,0700));CHECK(!setenv("TMPDIR",b,1));
 char *first=tempnam(a,"abcdefghi");CHECK(first&&starts(first,a,"abcdefghi")&&absent(first));CHECK(strlen(first)==strlen(a)+1+9+6);int fd=open(first,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0);CHECK(!close(fd));char*second=tempnam(a,"abcdefghi");CHECK(second&&strcmp(first,second)&&absent(second));CHECK(!unlink(first));free(first);free(second);
 char *s=tempnam(NULL,NULL);CHECK(s&&strstr(s,"/tmp.")&&absent(s));if(access(P_tmpdir,W_OK|X_OK)==0)CHECK(!strncmp(s,P_tmpdir,strlen(P_tmpdir)));free(s);
 s=tempnam(NULL,"vlc");CHECK(s&&strstr(s,"/vlc")&&absent(s));free(s);
 s=tempnam("/mine-missing-temp-dir","vlc");CHECK(s&&absent(s));if(access(P_tmpdir,W_OK|X_OK)==0)CHECK(!strncmp(s,P_tmpdir,strlen(P_tmpdir)));free(s);
 char slash[1024];CHECK(snprintf(slash,sizeof slash,"%s/",a)>0);s=tempnam(slash,"");CHECK(s&&starts(s,a,"")&&strlen(s)==strlen(a)+7&&absent(s));free(s);
 char longprefix[260];memset(longprefix,'z',249);longprefix[249]=0;s=tempnam(a,longprefix);CHECK(s&&absent(s)&&strlen(strrchr(s,'/')+1)==255);free(s);longprefix[249]='z';longprefix[250]=0;errno=0;CHECK(!tempnam(a,longprefix)&&errno==ENAMETOOLONG);
 char old[1024];CHECK(snprintf(old,sizeof old,"%s/notadir",owned)>0);fd=open(old,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0&&!close(fd));s=tempnam(old,"vlc");CHECK(s&&absent(s)&&strncmp(s,old,strlen(old)));free(s);CHECK(!unlink(old));
 s=tempnam(a,"missing-subdir/vlc");CHECK(!s&&errno==ENOENT);
 char *held[256];for(int i=0;i<256;i++){held[i]=tempnam(a,"hold");CHECK(held[i]&&absent(held[i]));for(int j=0;j<i;j++)CHECK(strcmp(held[i],held[j]));}for(int i=0;i<256;i++)free(held[i]);
 pthread_t threads[4];for(int i=0;i<4;i++)CHECK(!pthread_create(&threads[i],NULL,worker,NULL));for(int i=0;i<4;i++){void *v=(void*)1;CHECK(!pthread_join(threads[i],&v)&&!v);}
 CHECK(!rmdir(a));CHECK(!rmdir(b));CHECK(!rmdir(owned));puts("tempnam:owned malloc names absent fullprefix directories bounds threads");return 0;}
