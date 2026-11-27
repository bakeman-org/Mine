/* SPDX-License-Identifier: MIT -- independently linked dependent initializer oracle. */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mine/guest_identity.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>
#include <string.h>
static unsigned checks,failures,minor;
#define C(v) do{checks++;if(!(v))failures++;}while(0)
__attribute__((constructor)) static void check_before_main(void){@autoreleasepool {
 const struct mine_guest_identity*p=mine_guest_identity_profile();minor=p->mac_minor;
 struct utsname u;C(uname(&u)==0);C(!strcmp(u.sysname,"Darwin"));C(!strcmp(u.release,p->release));C(!strcmp(u.version,p->version));
 NSOperatingSystemVersion v=NSProcessInfo.processInfo.operatingSystemVersion;C(v.majorVersion==p->mac_major&&v.minorVersion==minor&&v.patchVersion==p->mac_patch);
 C([NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:((NSOperatingSystemVersion){p->mac_major,minor,0})]);C(![NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:((NSOperatingSystemVersion){p->mac_major,minor+1,0})]);
 C(kCFCoreFoundationVersionNumber==p->cf_version);char b[256]={0};size_t size=sizeof(b);C(sysctlbyname("kern.osrelease",b,&size,NULL,0)==0&&!strcmp(b,p->release));
 int mib[2]={CTL_KERN,KERN_VERSION};size=sizeof(b);C(sysctl(mib,2,b,&size,NULL,0)==0&&!strcmp(b,p->version));
 }}
unsigned target_ctor_checks(void){return checks;}
unsigned target_ctor_failures(void){return failures;}
unsigned target_ctor_minor(void){return minor;}
