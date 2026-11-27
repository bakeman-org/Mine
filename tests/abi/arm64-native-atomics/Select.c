/* Focused ARM select lease, memory-lifetime and fd_set/errno regression. */
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/select.h>
#include <unistd.h>

static unsigned checks;
#define CHECK(x) do { ++checks; if (!(x)) { fprintf(stderr,"select:%d %s errno=%d\n",__LINE__,#x,errno); return 1; } } while (0)
struct Worker { int output; void *unmap; };
static void *wake(void *argument) {
    struct Worker *worker = argument;
    usleep(50000);
    if (worker->unmap && munmap(worker->unmap, 16384)) return (void *)1;
    return (void *)(uintptr_t)(write(worker->output,"b",1) != 1);
}
int main(void) {
    int fds[2]; CHECK(!pipe(fds)); CHECK(write(fds[1],"a",1)==1);
    fd_set readers,writers,exceptions;
    FD_ZERO(&readers); FD_ZERO(&writers); FD_ZERO(&exceptions);
    FD_SET(fds[0],&readers); FD_SET(999,&readers);
    FD_SET(fds[1],&writers); FD_SET(fds[0],&exceptions);
    struct timeval time={1,0},saved=time;
    CHECK(select(fds[1]+1,&readers,&writers,&exceptions,&time)==2);
    CHECK(FD_ISSET(fds[0],&readers)&&FD_ISSET(fds[1],&writers)&&!FD_ISSET(fds[0],&exceptions));
    CHECK(FD_ISSET(999,&readers)); CHECK(!memcmp(&time,&saved,sizeof(time)));
    char byte; CHECK(read(fds[0],&byte,1)==1 && byte=='a');
    // A guest worker must run while the caller is parked in select.
    struct Worker worker={fds[1],0}; pthread_t thread; void *result;
    CHECK(!pthread_create(&thread,0,wake,&worker));
    FD_ZERO(&readers); FD_SET(fds[0],&readers); time=(struct timeval){1,0};
    CHECK(select(fds[0]+1,&readers,0,0,&time)==1 && FD_ISSET(fds[0],&readers));
    CHECK(!pthread_join(thread,&result) && !result);
    CHECK(read(fds[0],&byte,1)==1 && byte=='b');
    // The host wait owns a copy, not a guest pointer that another thread can unmap.
    fd_set *mapped=mmap(0,16384,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON,-1,0);
    CHECK(mapped!=MAP_FAILED); FD_ZERO(mapped); FD_SET(fds[0],mapped);
    worker.unmap=mapped; CHECK(!pthread_create(&thread,0,wake,&worker));
    time=(struct timeval){1,0}; errno=0;
    CHECK(select(fds[0]+1,mapped,0,0,&time)==-1 && errno==EFAULT);
    CHECK(!pthread_join(thread,&result) && !result);
    CHECK(read(fds[0],&byte,1)==1 && byte=='b');
    // Exact read/write fd_set aliases retain the shared adapter's combined set.
    CHECK(write(fds[1],"c",1)==1); FD_ZERO(&readers);
    FD_SET(fds[0],&readers); FD_SET(fds[1],&readers); time=(struct timeval){0,0};
    CHECK(select(fds[1]+1,&readers,&readers,0,&time)==2);
    CHECK(FD_ISSET(fds[0],&readers)&&FD_ISSET(fds[1],&readers));
    CHECK(read(fds[0],&byte,1)==1 && byte=='c');
    int dead=fds[0]; CHECK(!close(dead)); FD_ZERO(&readers); FD_SET(dead,&readers);
    fd_set savedSet=readers; errno=0;
    CHECK(select(dead+1,&readers,0,0,&time)==-1 && errno==EBADF);
    CHECK(!memcmp(&readers,&savedSet,sizeof(readers)));
    errno=0; CHECK(select(-1,0,0,0,&time)==-1 && errno==EINVAL);
    time=(struct timeval){0,1000000}; errno=0;
    CHECK(select(0,0,0,0,&time)==-1 && errno==EINVAL);
    time=(struct timeval){0,20000}; CHECK(select(0,0,0,0,&time)==0);
    CHECK(!close(fds[1]));
    printf("PASS select checks=%u readiness writer-progress revalidation alias errno timeout\n",checks);
    return 0;
}
