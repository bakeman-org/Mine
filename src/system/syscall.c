/* SPDX-License-Identifier: MIT -- Darwin BSD numbers dispatch existing guest APIs. */
#include <unistd.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/time.h>
#include <sys/syscall.h>
#include <sys/resource.h>
#include <stdarg.h>
#include <stdint.h>
#include <errno.h>
/* Darwin's public C declaration is int. The machine entry preserves
 * the full syscall result register, including off_t/pointer results. */
intptr_t mine_darwin_syscall(int number, ...) __asm("_syscall");
intptr_t mine_darwin_syscall(int number, ...) {
 /* This C entry is XNU's BSD indirect interface, not a raw instruction.
  * A class-tagged argument is not masked into a valid BSD call. Reject it
  * before touching any optional arguments; the raw kernel bridge is separate. */
 if((uint32_t)number>=0x01000000u){errno=ENOSYS;return -1;}
 va_list args;va_start(args,number);intptr_t result=-1;
 switch(number){
 case SYS_read: {int fd=va_arg(args,int);void *buffer=va_arg(args,void*);size_t count=va_arg(args,size_t);result=read(fd,buffer,count);break;}
 case SYS_write: {int fd=va_arg(args,int);const void *buffer=va_arg(args,const void*);size_t count=va_arg(args,size_t);result=write(fd,buffer,count);break;}
 case SYS_open: {const char *path=va_arg(args,const char*);int flags=va_arg(args,int);int mode=(flags&O_CREAT)?va_arg(args,int):0;result=open(path,flags,mode);break;}
 case SYS_close: {int fd=va_arg(args,int);result=close(fd);break;}
 case SYS_getpid:result=getpid();break;
 case SYS_getuid:result=getuid();break;
 case SYS_getppid:result=getppid();break;
 case SYS_access: {const char *path=va_arg(args,const char*);int mode=va_arg(args,int);result=access(path,mode);break;}
 case SYS_kill: {pid_t process=va_arg(args,pid_t);int signum=va_arg(args,int);result=kill(process,signum);break;}
 case SYS_ioctl: {int fd=va_arg(args,int);unsigned long request=va_arg(args,unsigned long);void *argument=va_arg(args,void*);result=ioctl(fd,request,argument);break;}
 case SYS_readlink: {const char *path=va_arg(args,const char*);char *buffer=va_arg(args,char*);size_t size=va_arg(args,size_t);result=readlink(path,buffer,size);break;}
 case SYS_munmap: {void *address=va_arg(args,void*);size_t length=va_arg(args,size_t);result=munmap(address,length);break;}
 case SYS_gettimeofday: {struct timeval *time=va_arg(args,struct timeval*);void *zone=va_arg(args,void*);result=gettimeofday(time,zone);break;}
 case SYS_fchmod: {int fd=va_arg(args,int);int mode=va_arg(args,int);result=fchmod(fd,(mode_t)mode);break;}
 case SYS_pathconf: {const char *path=va_arg(args,const char*);int name=va_arg(args,int);result=pathconf(path,name);break;}
 case SYS_mmap: {void *address=va_arg(args,void*);size_t length=va_arg(args,size_t);int protection=va_arg(args,int);int flags=va_arg(args,int);int fd=va_arg(args,int);off_t offset=va_arg(args,off_t);result=(intptr_t)mmap(address,length,protection,flags,fd,offset);break;}
 case SYS_lseek: {int fd=va_arg(args,int);off_t offset=va_arg(args,off_t);int origin=va_arg(args,int);result=lseek(fd,offset,origin);break;}
 case SYS_sysctl: {int *mib=va_arg(args,int*);unsigned int count=va_arg(args,unsigned int);void *old=va_arg(args,void*);size_t *oldsize=va_arg(args,size_t*);void *update=va_arg(args,void*);size_t size=va_arg(args,size_t);result=sysctl(mib,count,old,oldsize,update,size);break;}
 case SYS_issetugid:result=issetugid();break;
 case SYS_getrlimit: {int resource=va_arg(args,int);struct rlimit *limit=va_arg(args,struct rlimit*);result=getrlimit(resource,limit);break;}
 case SYS_setrlimit: {int resource=va_arg(args,int);const struct rlimit *limit=va_arg(args,const struct rlimit*);result=setrlimit(resource,limit);break;}
 case SYS_stat64: {const char *path=va_arg(args,const char*);struct stat *out=va_arg(args,struct stat*);result=stat(path,out);break;}
 case SYS_fstat64: {int fd=va_arg(args,int);struct stat *out=va_arg(args,struct stat*);result=fstat(fd,out);break;}
 case SYS_lstat64: {const char *path=va_arg(args,const char*);struct stat *out=va_arg(args,struct stat*);result=lstat(path,out);break;}
 case SYS_thread_selfid: {unsigned long long identifier=0;int error=pthread_threadid_np(NULL,&identifier);if(error)errno=error;else result=(intptr_t)identifier;break;}
 /* No Linux-number interpretation and no guessed Darwin login,
  * per-thread credentials or shared-region result is fabricated. */
 default:errno=ENOSYS;break;
 }
 va_end(args);return result;
}
