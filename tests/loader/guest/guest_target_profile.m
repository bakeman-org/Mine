/* SPDX-License-Identifier: MIT -- explicit process target, eager ctor ABI and immutable getter tests. */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mine/guest_identity.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>
#include <pthread.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
extern unsigned target_ctor_checks(void),target_ctor_failures(void),target_ctor_minor(void);
extern int mine_host_guest_identity_copy(struct mine_guest_identity*,uint32_t);
static unsigned checks,failures;
#define C(v) do{checks++;if(!(v)){failures++;fprintf(stderr,"FAIL line%d %s\n",__LINE__,#v);}}while(0)
static void*thread(void*p){const struct mine_guest_identity*q=mine_guest_identity_profile();return q==p?NULL:(void*)1;}
int main(int argc,char**argv){@autoreleasepool{
 C(argc==3);unsigned major=argc==3?(unsigned)atoi(argv[1]):0,minor=argc==3?(unsigned)atoi(argv[2]):0;
 C((major==10&&(minor==13||minor==14))||(major==15&&minor==6));
 unsigned darwin_major=major==10?minor+4:major+9,darwin_minor=major==10?0:minor;
 double cf_version=major==10?(minor==13?1443.13:1555.10):3100.00;
 const struct mine_guest_identity*p=mine_guest_identity_profile();C(p->struct_size==264&&sizeof(*p)==264);C(p==mine_guest_identity_profile());C(p->mac_major==major&&p->mac_minor==minor&&p->mac_patch==0);C(p->darwin_major==darwin_major&&p->darwin_minor==darwin_minor&&p->darwin_patch==0);C(p->cf_version==cf_version);
 C(target_ctor_checks()==10&&target_ctor_failures()==0&&target_ctor_minor()==minor);
 char release[32],label[160],build[48];snprintf(release,sizeof(release),"%u.%u.0",darwin_major,darwin_minor);snprintf(label,sizeof(label),"Mine compatibility ABI %u.%u.0; Darwin %s; x86_64",major,minor,release);snprintf(build,sizeof(build),"Mine-%u.%u.0",major,minor);
 struct utsname u;C(uname(&u)==0&&!strcmp(u.sysname,"Darwin")&&!strcmp(u.release,release)&&!strcmp(u.machine,"x86_64")&&!strcmp(u.version,label));
 NSOperatingSystemVersion v=NSProcessInfo.processInfo.operatingSystemVersion;C(v.majorVersion==major&&v.minorVersion==minor&&v.patchVersion==0);C(kCFCoreFoundationVersionNumber==p->cf_version);
 const char*names[]={"kern.osrelease","kern.version","kern.osversion"};const char*values[]={release,label,build};for(unsigned i=0;i<3;i++){char b[256]={0};size_t size=sizeof(b);C(sysctlbyname(names[i],b,&size,NULL,0)==0&&!strcmp(b,values[i]));}
 struct mine_guest_identity copy;memset(&copy,0xa5,sizeof(copy));C(mine_host_guest_identity_copy(&copy,sizeof(copy))==0&&!memcmp(&copy,p,sizeof(copy)));C(mine_host_guest_identity_copy(NULL,sizeof(copy))==22);memset(&copy,0xa5,sizeof(copy));C(mine_host_guest_identity_copy(&copy,sizeof(copy)-1)==22&&((unsigned char*)&copy)[0]==0xa5);
 C(setenv("MINE_GUEST_TARGET","12.1",1)==0);C(setenv("MINE_GUEST_MACOS","12.1",1)==0);C(p==mine_guest_identity_profile()&&p->mac_minor==minor&&kCFCoreFoundationVersionNumber==p->cf_version);
 pthread_t workers[8];for(unsigned i=0;i<8;i++)C(pthread_create(&workers[i],NULL,thread,(void*)p)==0);for(unsigned i=0;i<8;i++){void*result=(void*)1;C(pthread_join(workers[i],&result)==0&&result==NULL);}
 printf("{\"checks\":%u,\"failures\":%u,\"constructor_checks\":%u,\"constructor_failures\":%u,\"mac_minor\":%u,\"Darwin\":\"%s\",\"CF_version\":%.2f,\"environment_mutation_ignored\":true,\"threads\":8}\n",checks,failures,target_ctor_checks(),target_ctor_failures(),p->mac_minor,u.release,kCFCoreFoundationVersionNumber);
 }return failures?1:0;}
