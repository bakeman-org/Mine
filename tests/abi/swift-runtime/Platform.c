/* SPDX-License-Identifier: MIT -- process-profile and constant-image facts. */
#include <mine/guest_identity.h>
#include <CoreFoundation/CFString.h>
#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
struct os_system_version_s { unsigned major,minor,patch; };
extern int os_system_version_get_current_version(struct os_system_version_s *);
extern int __isPlatformVersionAtLeast(unsigned,unsigned,unsigned,unsigned);
extern bool _dyld_is_objc_constant(unsigned,const void *);
int main(void) {
    const struct mine_guest_identity *p=mine_guest_identity_profile();
    struct os_system_version_s version;
    if(os_system_version_get_current_version(&version) || version.major!=p->mac_major || version.minor!=p->mac_minor || version.patch!=p->mac_patch) return 1;
    if(!__isPlatformVersionAtLeast(1,p->mac_major,p->mac_minor,p->mac_patch)) return 2;
    if(__isPlatformVersionAtLeast(1,p->mac_major,p->mac_minor,p->mac_patch+1)) return 3;
    if(__isPlatformVersionAtLeast(2,1,0,0)) return 4;
    CFStringRef literal=CFSTR("Mine source constant Ω");
    int ordinary=0;
    if(!_dyld_is_objc_constant(0,literal)) return 5;
    if(_dyld_is_objc_constant(0,&ordinary) || _dyld_is_objc_constant(0,"ordinary bytes") || _dyld_is_objc_constant(1,literal)) return 6;
    printf("Swift platform profile %u.%u.%u; constant image classification passed\n",version.major,version.minor,version.patch);
    return 0;
}
