/* SPDX-License-Identifier: MIT -- caller nfds stays valid at the owned soft limit. */
#include <poll.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/time.h>
static double now(void){struct timeval t;gettimeofday(&t,0);return t.tv_sec+t.tv_usec/1.e6;}
int main(int argc,char**argv){int held[64],used=0,exhaust=argc>1&&!strcmp(argv[1],"exhaust");
 if(exhaust){while(used<64){int fd=open("/dev/null",O_RDONLY);if(fd<0)break;held[used++]=fd;}if(used==64||errno!=EMFILE)return 2;}
 struct {unsigned char front[16];struct pollfd items[32];unsigned char back[16];} data;
 memset(&data,0xa5,sizeof(data));for(int i=0;i<32;i++)data.items[i]=(struct pollfd){-1,POLLIN,0x77};
 errno=E2BIG;double start=now();int result=poll(data.items,32,20),error=errno;double ms=(now()-start)*1000;int safe=1;
 for(int i=0;i<16;i++)if(data.front[i]!=0xa5||data.back[i]!=0xa5)safe=0;
 for(int i=0;i<32;i++)if(data.items[i].fd!=-1||data.items[i].events!=POLLIN||data.items[i].revents)safe=0;
 for(int i=0;i<used;i++)close(held[i]);int ok=!result&&error==E2BIG&&safe&&ms>=10;
 printf("{\"case\":\"poll_nfds_softlimit\",\"exhausted\":%d,\"held_fds\":%d,\"nfds\":32,\"result\":%d,\"errno\":%d,\"milliseconds\":%.3f,\"canaries_and_revents\":%d,\"pass\":%d}\n",exhaust,used,result,error,ms,safe,ok);return ok?0:1;}
