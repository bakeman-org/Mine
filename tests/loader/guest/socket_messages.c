/* SPDX-License-Identifier: MIT -- actual owned TCP/UDP data, no external service. */
#include <sys/socket.h>
#include <netinet/in.h>
#include <unistd.h>
#include <fcntl.h>
#include <poll.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <stddef.h>
#include <stdlib.h>
static unsigned checks;
#define CHECK(x) do{++checks;if(!(x)){fprintf(stderr,"socket-messages fail %d errno %d: %s\n",__LINE__,errno,#x);return 1;}}while(0)
_Static_assert(sizeof(struct msghdr)==48 && offsetof(struct msghdr,msg_name)==0 && offsetof(struct msghdr,msg_namelen)==8 && offsetof(struct msghdr,msg_iov)==16 && offsetof(struct msghdr,msg_iovlen)==24 && offsetof(struct msghdr,msg_control)==32 && offsetof(struct msghdr,msg_controllen)==40 && offsetof(struct msghdr,msg_flags)==44,"Darwin msghdr");
_Static_assert(sizeof(struct iovec)==16 && offsetof(struct iovec,iov_len)==8,"Darwin iovec");
static int bound(int type,struct sockaddr_in *a){int s=socket(AF_INET,type,0);if(s<0)return -1;*a=(struct sockaddr_in){.sin_len=16,.sin_family=AF_INET,.sin_addr={0x0100007f}};if(bind(s,(void*)a,16)){close(s);return -1;}socklen_t n=16;if(getsockname(s,(void*)a,&n)){close(s);return -1;}return s;}
static int nonblock(int s){return fcntl(s,F_SETFL,fcntl(s,F_GETFL,0)|O_NONBLOCK);}
int main(void){
 struct sockaddr_in a;int listener=bound(SOCK_STREAM,&a);CHECK(listener>=0);int sz=4096;CHECK(!setsockopt(listener,SOL_SOCKET,SO_RCVBUF,&sz,4));CHECK(!listen(listener,1));int out=socket(AF_INET,SOCK_STREAM,0);CHECK(out>=0);CHECK(!connect(out,(void*)&a,16));int in=accept(listener,0,0);CHECK(in>=0);close(listener);
 char x[]="AB",y[]="CDE",z[]="FG";struct iovec v[]={{x,2},{0,0},{y,3},{z,2}};struct msghdr m={.msg_iov=v,.msg_iovlen=4,.msg_flags=0x7fffffff};CHECK(sendmsg(out,&m,MSG_NOSIGNAL)==7);
 unsigned char b[12];memset(b,0xa5,sizeof(b));struct iovec r[]={{b+1,1},{b+4,3}};struct msghdr q={.msg_namelen=99,.msg_iov=r,.msg_iovlen=2,.msg_flags=-1};CHECK(recvmsg(in,&q,MSG_PEEK|MSG_WAITALL)==4);CHECK(q.msg_flags==0&&q.msg_namelen==0&&q.msg_controllen==0);CHECK(b[1]=='A'&&!memcmp(b+4,"BCD",3));CHECK(b[0]==0xa5&&b[2]==0xa5&&b[3]==0xa5&&b[7]==0xa5);
 CHECK(recvmsg(in,&q,MSG_WAITALL)==4);CHECK(b[1]=='A'&&!memcmp(b+4,"BCD",3));CHECK(recv(in,b,3,MSG_WAITALL)==3&&!memcmp(b,"EFG",3));errno=0;CHECK(recvmsg(in,&q,MSG_DONTWAIT)==-1&&errno==EAGAIN);
 errno=0;CHECK(sendmsg(out,0,0)==-1&&errno==EFAULT);errno=0;CHECK(recvmsg(in,0,0)==-1&&errno==EFAULT);errno=0;CHECK(sendmsg(-1,&m,0)==-1&&errno==EBADF);errno=0;CHECK(recvmsg(-1,&q,0)==-1&&errno==EBADF);
 m.msg_iovlen=-1;errno=0;CHECK(sendmsg(out,&m,0)==-1&&errno==EINVAL);q.msg_iovlen=-1;errno=0;CHECK(recvmsg(in,&q,0)==-1&&errno==EINVAL);m.msg_iovlen=4;q.msg_iovlen=2;
 errno=0;CHECK(sendmsg(out,&m,0x40000000)==-1&&errno==EOPNOTSUPP);errno=0;CHECK(recvmsg(in,&q,0x40000000)==-1&&errno==EOPNOTSUPP);
 unsigned char control=0;m.msg_control=&control;m.msg_controllen=1;errno=0;CHECK(sendmsg(out,&m,0)==-1&&errno==EOPNOTSUPP);m.msg_control=0;m.msg_controllen=0;errno=0;CHECK(recv(in,b,1,MSG_DONTWAIT)==-1&&errno==EAGAIN);
 CHECK(send(out,"X",1,MSG_NOSIGNAL)==1);q.msg_control=&control;q.msg_controllen=1;errno=0;CHECK(recvmsg(in,&q,0)==-1&&errno==EOPNOTSUPP);q.msg_control=0;q.msg_controllen=0;CHECK(recv(in,b,1,MSG_WAITALL)==1&&b[0]=='X');
 m.msg_iovlen=1025;errno=0;CHECK(sendmsg(out,&m,0)==-1&&errno==EMSGSIZE);m.msg_iovlen=4;q.msg_iovlen=1025;errno=0;CHECK(recvmsg(in,&q,0)==-1&&errno==EMSGSIZE);q.msg_iovlen=2;
 CHECK(!nonblock(out)&&!nonblock(in));CHECK(!setsockopt(out,SOL_SOCKET,SO_SNDBUF,&sz,4));size_t total=262144;unsigned char *data=malloc(total),*received=malloc(total);CHECK(data&&received);for(size_t i=0;i<total;i++)data[i]=(i*29+i/251)%251;struct iovec large[]={{data,12345},{data+12345,total-12345}};m=(struct msghdr){.msg_iov=large,.msg_iovlen=2};ssize_t sent=sendmsg(out,&m,MSG_DONTWAIT|MSG_NOSIGNAL);CHECK(sent>0&&(size_t)sent<total);size_t made=sent,taken=0;unsigned loops=0;
 while(taken<total&&loops++<100000){
  if(made<total){struct iovec rest={data+made,total-made};m.msg_iov=&rest;m.msg_iovlen=1;ssize_t n=sendmsg(out,&m,MSG_DONTWAIT|MSG_NOSIGNAL);if(n>0)made+=n;else CHECK(n<0&&errno==EAGAIN);}
  struct iovec sink[]={{received+taken,(total-taken)>17?17:total-taken},{received+taken+((total-taken)>17?17:total-taken),(total-taken)>17?total-taken-17:0}};q=(struct msghdr){.msg_iov=sink,.msg_iovlen=2};ssize_t n=recvmsg(in,&q,MSG_DONTWAIT);if(n>0)taken+=n;else CHECK(n<0&&errno==EAGAIN);
  if(taken<total){struct pollfd f[]={{in,POLLIN,0},{out,POLLOUT,0}};CHECK(poll(f,2,1000)>=0);}
 }
 CHECK(made==total&&taken==total&&!memcmp(data,received,total));free(data);free(received);close(out);q=(struct msghdr){.msg_iov=r,.msg_iovlen=2};CHECK(recvmsg(in,&q,0)==0&&q.msg_flags==0);close(in);
 int udp=bound(SOCK_DGRAM,&a);CHECK(udp>=0);out=socket(AF_INET,SOCK_DGRAM,0);CHECK(out>=0);m=(struct msghdr){.msg_name=&a,.msg_namelen=16,.msg_iov=v,.msg_iovlen=4};CHECK(sendmsg(out,&m,0)==7);unsigned char address[20];memset(address,0xa5,20);struct iovec small={b,3};q=(struct msghdr){.msg_name=address+1,.msg_namelen=2,.msg_iov=&small,.msg_iovlen=1};CHECK(recvmsg(udp,&q,MSG_PEEK)==3&&!memcmp(b,"ABC",3));CHECK(q.msg_flags==MSG_TRUNC&&q.msg_namelen==16&&address[1]==16&&address[2]==AF_INET&&address[0]==0xa5&&address[3]==0xa5);
 struct iovec all={b,12};q=(struct msghdr){.msg_iov=&all,.msg_iovlen=1};CHECK(recvmsg(udp,&q,0)==7&&!memcmp(b,"ABCDEFG",7)&&!q.msg_flags);close(out);close(udp);
 puts("socket-messages:tcp udp vectors peek remaining short-write flags errors unsupported-control eof");return 0;
}
