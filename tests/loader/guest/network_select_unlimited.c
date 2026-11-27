/* SPDX-License-Identifier: MIT -- extended Darwin fd-set above the fixed ABI size. */
#define _DARWIN_UNLIMITED_SELECT 1
#define FD_SETSIZE 2048
#include <sys/select.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
_Static_assert(sizeof(fd_set)==256,"Configured extended fd-set size");
#define CHECK(c) do{if(!(c)){fprintf(stderr,"select-extended:%d:%s\n",__LINE__,#c);return 1;}}while(0)
int main(void) {
    int pipefd[2];CHECK(!pipe(pipefd));
    int high=fcntl(pipefd[0],F_DUPFD,1537);CHECK(high>=1537 && high<FD_SETSIZE);
    CHECK(write(pipefd[1],"x",1)==1);
    fd_set readset,copy;FD_ZERO(&readset);FD_SET(high,&readset);FD_COPY(&readset,&copy);
    CHECK(FD_ISSET(high,&copy));FD_CLR(high,&copy);CHECK(!FD_ISSET(high,&copy));
    struct timeval timeout={0,0};CHECK(select(high+1,&readset,NULL,NULL,&timeout)==1);
    CHECK(FD_ISSET(high,&readset));char byte;CHECK(read(high,&byte,1)==1 && byte=='x');
    FD_ZERO(&readset);FD_SET(high,&readset);CHECK(select(high+1,&readset,NULL,NULL,&timeout)==0);
    CHECK(!FD_ISSET(high,&readset));CHECK(!close(high) && !close(pipefd[0]) && !close(pipefd[1]));
    puts("select-extended:configured2048 high descriptor readiness copy clear timeout");return 0;
}
