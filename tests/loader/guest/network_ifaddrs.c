/* SPDX-License-Identifier: MIT -- guest list ABI, ownership and real interface values. */
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <mine/ifaddrs_abi.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
static unsigned checks,failures;
#define CHECK(v) do{checks++;if(!(v)){failures++;fprintf(stderr,"FAIL line=%d %s errno=%d\n",__LINE__,#v,errno);}}while(0)
static void hex(const void *p,size_t n){const unsigned char*b=p;for(size_t i=0;i<n;i++)printf("%02x",b[i]);}
static void addr(struct sockaddr*p){if(!p){printf("null");return;}printf("\"");hex(p,p->sa_len);printf("\"");}
static uint64_t fingerprint(struct ifaddrs*p){uint64_t h=1469598103934665603ULL;for(;p;p=p->ifa_next){const unsigned char*n=(const unsigned char*)p->ifa_name;while(*n){h^=*n++;h*=1099511628211ULL;}h^=p->ifa_flags;struct sockaddr*a[3]={p->ifa_addr,p->ifa_netmask,p->ifa_dstaddr};for(int k=0;k<3;k++)if(a[k])for(unsigned j=0;j<a[k]->sa_len;j++){h^=((unsigned char*)a[k])[j];h*=1099511628211ULL;}}return h;}
int main(void){
 CHECK(sizeof(struct ifaddrs)==56);CHECK(offsetof(struct ifaddrs,ifa_addr)==24);CHECK(offsetof(struct ifaddrs,ifa_netmask)==32);CHECK(offsetof(struct ifaddrs,ifa_dstaddr)==40);CHECK(offsetof(struct ifaddrs,ifa_data)==48);CHECK(sizeof(struct sockaddr_dl)==20&&offsetof(struct sockaddr_dl,sdl_data)==8);
 CHECK(IFF_MULTICAST==0x8000&&IFF_OACTIVE==0x400&&IFF_SIMPLEX==0x800);CHECK(mine_host_ifaddrs_live_snapshots()==0);
 errno=0;CHECK(getifaddrs(NULL)==-1&&errno==EINVAL);CHECK(mine_host_ifaddrs_live_snapshots()==0);
 struct ifaddrs*a=NULL,*b=NULL;CHECK(getifaddrs(&a)==0&&a);CHECK(mine_host_ifaddrs_live_snapshots()==0);uint64_t before=fingerprint(a);CHECK(getifaddrs(&b)==0&&b&&a!=b);CHECK(mine_host_ifaddrs_live_snapshots()==0);CHECK(fingerprint(a)==before);freeifaddrs(b);CHECK(fingerprint(a)==before);freeifaddrs(NULL);
 unsigned count=0,inet4=0,inet6=0,link=0,loopback=0;
 printf("{\"records\":[");for(struct ifaddrs*p=a;p;p=p->ifa_next){CHECK(p->ifa_name&&*p->ifa_name);CHECK(p->ifa_data==NULL);CHECK((p->ifa_flags&~0x83ffu)==0);count++;if(p->ifa_flags&IFF_LOOPBACK)loopback++;
 if(p->ifa_addr){CHECK(p->ifa_addr->sa_len>=2&&p->ifa_addr->sa_len<=128);switch(p->ifa_addr->sa_family){case 2:inet4++;CHECK(p->ifa_addr->sa_len==16);break;case 30:inet6++;CHECK(p->ifa_addr->sa_len==28);break;case 18:{link++;struct sockaddr_dl*s=(struct sockaddr_dl*)p->ifa_addr;CHECK(s->sdl_index>0&&s->sdl_nlen==strlen(p->ifa_name)&&s->sdl_slen==0);CHECK(!memcmp(s->sdl_data,p->ifa_name,s->sdl_nlen));CHECK(8+s->sdl_nlen+s->sdl_alen<=s->sdl_len);break;}default:CHECK(0);}}
 if(count>1)printf(",");printf("{\"name_hex\":\"");hex(p->ifa_name,strlen(p->ifa_name));printf("\",\"flags\":%u,\"addr\":",p->ifa_flags);addr(p->ifa_addr);printf(",\"netmask\":");addr(p->ifa_netmask);printf(",\"dst\":");addr(p->ifa_dstaddr);printf("}");}
 CHECK(count>0&&loopback>0);CHECK(inet4>0&&link>0);freeifaddrs(a);CHECK(mine_host_ifaddrs_live_snapshots()==0);
 uint64_t handle=99;struct mine_ifaddrs_info info={0};CHECK(mine_host_ifaddrs_create(&handle,&info)==EINVAL&&handle==0);info.struct_size=sizeof(info);CHECK(mine_host_ifaddrs_create(&handle,&info)==0&&handle&&info.count>0);CHECK(mine_host_ifaddrs_live_snapshots()==1);CHECK(mine_host_ifaddrs_copy(handle,NULL,0,NULL,0)==ERANGE);CHECK(mine_host_ifaddrs_release(handle)==0);CHECK(mine_host_ifaddrs_release(handle)==EINVAL);CHECK(mine_host_ifaddrs_live_snapshots()==0);
 printf("],\"checks\":%u,\"failures\":%u,\"counts\":{\"records\":%u,\"ipv4\":%u,\"ipv6\":%u,\"link\":%u,\"loopback_records\":%u},\"live_snapshots\":%llu}\n",checks,failures,count,inet4,inet6,link,loopback,(unsigned long long)mine_host_ifaddrs_live_snapshots());return failures?1:0;
}
