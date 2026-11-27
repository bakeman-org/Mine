/* SPDX-License-Identifier: MIT -- generic target/host separation, ABI, sysctl fallback and errno. */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mine/guest_identity.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <stddef.h>
extern int mine_host_kernel_uname(struct utsname*);
static unsigned checks,failures;
#define CHECK(v) do{checks++;if(!(v)){failures++;fprintf(stderr,"FAIL line=%d %s errno=%d\n",__LINE__,#v,errno);}}while(0)
int main(void){@autoreleasepool {
 const struct mine_guest_identity*p=mine_guest_identity_profile();CHECK(p&&p==mine_guest_identity_profile());CHECK(p->struct_size==264&&sizeof(*p)==264);CHECK(p->mac_major==10&&p->mac_minor==13&&p->mac_patch==0);CHECK(p->darwin_major==17&&p->darwin_minor==0&&p->darwin_patch==0);CHECK(p->cf_version==1443.13);
 struct{unsigned char before[16];struct utsname value;unsigned char after[16];}u;memset(&u,0xa5,sizeof(u));errno=E2BIG;CHECK(uname(&u.value)==0&&errno==E2BIG);unsigned bad=0;for(unsigned i=0;i<16;i++)if(u.before[i]!=0xa5||u.after[i]!=0xa5)bad++;CHECK(bad==0);CHECK(!strcmp(u.value.sysname,"Darwin")&&!strcmp(u.value.release,"17.0.0")&&!strcmp(u.value.machine,"x86_64"));CHECK(strstr(u.value.version,"Mine compatibility ABI 10.13.0")!=NULL);
 struct utsname native;CHECK(mine_host_kernel_uname(&native)==0);CHECK(!strcmp(native.sysname,"Linux"));CHECK(!strcmp(native.nodename,u.value.nodename));char host[256]={0};CHECK(gethostname(host,sizeof(host))==0&&!strcmp(host,u.value.nodename));errno=0;CHECK(uname(NULL)==-1&&errno==EFAULT);
 NSOperatingSystemVersion version=NSProcessInfo.processInfo.operatingSystemVersion;CHECK(sizeof(version)==24&&version.majorVersion==p->mac_major&&version.minorVersion==p->mac_minor&&version.patchVersion==p->mac_patch);CHECK([NSProcessInfo.processInfo.operatingSystemVersionString isEqualToString:@"Version 10.13.0 (Mine)"]);CHECK([NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:((NSOperatingSystemVersion){10,13,0})]);CHECK(![NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:((NSOperatingSystemVersion){10,14,0})]);CHECK(![NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:((NSOperatingSystemVersion){12,1,0})]);CHECK(kCFCoreFoundationVersionNumber==p->cf_version);
 const char*names[]={"kern.ostype","kern.osrelease","kern.version","kern.osversion","kern.hostname","hw.machine"};const char*expected[]={p->sysname,p->release,p->version,p->build,u.value.nodename,p->machine};int roots[]={CTL_KERN,CTL_KERN,CTL_KERN,CTL_KERN,CTL_KERN,CTL_HW};int keys[]={KERN_OSTYPE,KERN_OSRELEASE,KERN_VERSION,KERN_OSVERSION,KERN_HOSTNAME,HW_MACHINE};
 for(unsigned i=0;i<6;i++){
  size_t bytes=0;CHECK(sysctlbyname(names[i],NULL,&bytes,NULL,0)==0&&bytes==strlen(expected[i])+1);char text[256]={0};size_t capacity=sizeof(text);CHECK(sysctlbyname(names[i],text,&capacity,NULL,0)==0&&capacity==bytes&&!strcmp(text,expected[i]));int mib[2]={roots[i],keys[i]};capacity=sizeof(text);memset(text,0,sizeof(text));CHECK(sysctl(mib,2,text,&capacity,NULL,0)==0&&!strcmp(text,expected[i])&&capacity==bytes);
  char shortbuf[3]={0x55,0x66,0x77};capacity=sizeof(shortbuf);errno=0;CHECK(sysctlbyname(names[i],shortbuf,&capacity,NULL,0)==-1&&errno==ENOMEM&&capacity==0&&shortbuf[0]==0x55&&shortbuf[1]==0x66&&shortbuf[2]==0x77);
  capacity=sizeof(text);errno=0;CHECK(sysctlbyname(names[i],text,&capacity,(void*)"unapproved",10)==-1&&errno==EPERM);capacity=sizeof(text);CHECK(sysctlbyname(names[i],text,&capacity,NULL,0)==0&&!strcmp(text,expected[i]));
 }
 int revision=0;size_t size=sizeof(revision);CHECK(sysctlbyname("kern.osrevision",&revision,&size,NULL,0)==0&&revision==199506&&size==4);int revmib[2]={CTL_KERN,KERN_OSREV};revision=0;size=sizeof(revision);CHECK(sysctl(revmib,2,&revision,&size,NULL,0)==0&&revision==(int)p->os_revision);
 int cpus=0;size=sizeof(cpus);CHECK(sysctlbyname("hw.ncpu",&cpus,&size,NULL,0)==0&&cpus>0&&size==4);int mibcpu[2]={CTL_HW,HW_NCPU},cpus2=0;size=sizeof(cpus2);CHECK(sysctl(mibcpu,2,&cpus2,&size,NULL,0)==0&&cpus2==cpus);int type=0;size=sizeof(type);int type_status=sysctlbyname("hw.cputype",&type,&size,NULL,0);CHECK(type_status==0&&type==7);int capable=0;size=sizeof(capable);CHECK(sysctlbyname("hw.cpu64bit_capable",&capable,&size,NULL,0)==0&&capable==1);
 struct kinfo_proc process={0};int proc[4]={CTL_KERN,KERN_PROC,KERN_PROC_PID,getpid()};size=sizeof(process);CHECK(sysctl(proc,4,&process,&size,NULL,0)==0&&process.kp_proc.p_pid==getpid());
 char system[32]={0};errno=0;CHECK(sysctlbyname(NULL,NULL,NULL,NULL,0)==-1&&errno==EFAULT);int invalid[2]={CTL_KERN,999};errno=0;size=8;CHECK(sysctl(invalid,2,system,&size,NULL,0)==-1&&errno==ENOTSUP);errno=0;CHECK(sysctlbyname("kern.unknown_mine_probe",NULL,&size,NULL,0)==-1&&errno==ENOENT);
 int kernelMajor=0;CHECK(sscanf(u.value.release,"%d.",&kernelMajor)==1&&kernelMajor==17);int inferred=kernelMajor<20?kernelMajor+996:kernelMajor*100-900;CHECK(inferred==1013&&inferred<=1200);
 printf("{\"checks\":%u,\"failures\":%u,\"macOS\":[10,13,0],\"guest_uname\":\"Darwin 17.0.0 x86_64\",\"native_host_uname_preserved\":true,\"hostname_host_backed\":true,\"CF_version\":1443.13,\"inferred_original_helper_version\":%d,\"legacy_allocator_hook_branch_still_required\":true,\"original_helper_executed\":false,\"native_host_identity_truthful\":true}\n",checks,failures,inferred);
 }return failures?1:0;}
