/* SPDX-License-Identifier: MIT
 * Mine runtime facilities consumed by the source-built Swift standard library.
 * Uses the same selected process profile and loaded image registry as libSystem.
 */
#include <mine/guest_identity.h>
#include <mach-o/dyld_priv.h>
#include <mach-o/getsect.h>
#include <stdint.h>
#include <errno.h>
#include <stdbool.h>
#include <stdlib.h>
struct os_system_version_s { unsigned int major, minor, patch; };
int os_system_version_get_current_version(struct os_system_version_s *out) {
    if (!out) { errno=EINVAL; return -1; }
    const struct mine_guest_identity *p=mine_guest_identity_profile();
    *out=(struct os_system_version_s){p->mac_major,p->mac_minor,p->mac_patch};
    return 0;
}
int __isPlatformVersionAtLeast(unsigned platform,unsigned major,unsigned minor,unsigned patch) {
    if (platform!=1) return 0; /* This Mine node implements the Intel macOS platform. */
    const struct mine_guest_identity *p=mine_guest_identity_profile();
    if(p->mac_major!=major) return p->mac_major>major;
    if(p->mac_minor!=minor) return p->mac_minor>minor;
    return p->mac_patch>=patch;
}
/* Swift's ARM64 stdlib retags a __cfstring record into the
 * OBJC_TAG_Constant_CFString (136) tagged-pointer form when this reports true.
 * Mine's arm64 objc_msgSend unboxes that tag back to the record before the
 * class lookup (third_party/patches/objc4-constant-string-tag.patch), so the
 * framework sees the same NSConstantString object on both architectures. */
bool _dyld_is_objc_constant(unsigned kind,const void *address) {
    if(kind!=0 || !address) return false;
    const struct mach_header_64 *header=(const void *)dyld_image_header_containing_address(address);
    if(!header) return false;
    const char *segments[]={"__DATA","__DATA_CONST","__OBJC"};
    for(unsigned i=0;i<3;i++) {
        unsigned long bytes=0;
        const uint8_t *start=getsectiondata(header,segments[i],"__cfstring",&bytes);
        uintptr_t offset=(uintptr_t)address-(uintptr_t)start;
        if(start && offset<bytes && bytes-offset>=32 && offset%32==0) return true;
    }
    return false;
}
void *swift_coroFrameAlloc(size_t size, void *context) {
    (void)context;
    return calloc(1, size ? size : 1);
}
