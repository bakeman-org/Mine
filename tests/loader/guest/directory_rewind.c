/* SPDX-License-Identifier: MIT -- real DIR rewind through SDK INODE64 and legacy ABI. */
#include <pthread.h>
#include <dirent.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <dlfcn.h>
#include <errno.h>
static unsigned checks;static char folder[1024];
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"directory-rewind:%u line%d %s errno%d\n",checks,__LINE__,#x,errno);return 1;}}while(0)
static int scan(DIR*d){unsigned mask=0,count=0;struct dirent*e;while((e=readdir(d))){count++;if(!strcmp(e->d_name,"alpha"))mask|=1;if(!strcmp(e->d_name,"beta"))mask|=2;if(!strcmp(e->d_name,"gamma"))mask|=4;}return mask==7&&count==5;}
static void *worker(void*arg){void(*again)(DIR*)=arg;DIR*d=opendir(folder);if(!d)return(void*)1;for(int i=0;i<64;i++){again(d);if(!scan(d)){closedir(d);return(void*)1;}}return(void*)(long)closedir(d);}
int main(void){char owned[]="/tmp/mine-directory-rewind-XXXXXX";CHECK(mkdtemp(owned));CHECK(snprintf(folder,sizeof folder,"%s",owned)>0);char path[1100];for(int i=0;i<3;i++){snprintf(path,sizeof path,"%s/%s",folder,(const char*[]){"alpha","beta","gamma"}[i]);int fd=open(path,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0&&!close(fd));}
 void*h=dlopen("/usr/lib/libSystem.B.dylib",RTLD_NOLOAD);CHECK(h);void(*inode)(DIR*)=dlsym(h,"rewinddir$INODE64");void(*legacy)(DIR*)=dlsym(h,"rewinddir");CHECK(inode==(void*)&rewinddir&&legacy);
 DIR*d=opendir(folder);CHECK(d);struct dirent*e=readdir(d);CHECK(e);char first[1024];strcpy(first,e->d_name);long where=telldir(d);CHECK(where>=0);e=readdir(d);CHECK(e);char second[1024];strcpy(second,e->d_name);seekdir(d,where);e=readdir(d);CHECK(e&&!strcmp(e->d_name,second));
 errno=EDOM;rewinddir(d);CHECK(errno==EDOM);e=readdir(d);CHECK(e&&!strcmp(e->d_name,first));rewinddir(d);CHECK(scan(d));CHECK(!readdir(d));legacy(d);e=readdir(d);CHECK(e&&!strcmp(e->d_name,first));legacy(d);CHECK(scan(d));CHECK(!closedir(d));
 int fd=open(folder,O_RDONLY|O_DIRECTORY);CHECK(fd>=0);d=fdopendir(fd);CHECK(d&&scan(d));rewinddir(d);CHECK(scan(d));CHECK(!closedir(d));
 pthread_t a,b;CHECK(!pthread_create(&a,NULL,worker,inode));CHECK(!pthread_create(&b,NULL,worker,legacy));void*ra=(void*)1,*rb=(void*)1;CHECK(!pthread_join(a,&ra)&&!ra);CHECK(!pthread_join(b,&rb)&&!rb);
 for(int i=0;i<3;i++){snprintf(path,sizeof path,"%s/%s",folder,(const char*[]){"alpha","beta","gamma"}[i]);CHECK(!unlink(path));}CHECK(!rmdir(folder));CHECK(!dlclose(h));puts("directory-rewind:SDK INODE64 legacy EOF seek fdopendir independent threads ownership");return 0;}
