/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <dlfcn.h>
#include <mach-o/dyld_priv.h>
#include <mach-o/getsect.h>
#include <mine/guest_identity.h>
#include <mine/unwind_abi.h>
#include <string.h>

#if defined(__arm64__)
#define mine_host_execute_header mine_host_arm64_execute_header
#define mine_host_image_containing mine_host_arm64_image_containing
#define mine_host_image_immutable mine_host_arm64_image_immutable
#define mine_host_program_sdk_at_least mine_host_arm64_program_sdk_at_least
#define mine_host_objc_notify_register mine_host_arm64_objc_notify_register
#define mine_host_image_count mine_host_arm64_image_count
#define mine_host_image_header mine_host_arm64_image_header
#define mine_host_image_slide mine_host_arm64_image_slide
#define mine_host_image_name mine_host_arm64_image_name
#define mine_host_dladdr mine_host_arm64_dladdr
#define mine_host_unwind_sections mine_host_arm64_unwind_sections
#define mine_host_register_add_image mine_host_arm64_register_add_image
#define mine_host_register_remove_image mine_host_arm64_register_remove_image
#endif

extern void *mine_host_execute_header(void);
extern const void *mine_host_image_containing(const void *, int);
extern bool mine_host_image_immutable(const void *, size_t);
extern bool mine_host_program_sdk_at_least(uint32_t, uint32_t);
extern void mine_host_objc_notify_register(_dyld_objc_notify_mapped, _dyld_objc_notify_init,
                                           _dyld_objc_notify_unmapped);
extern unsigned int mine_host_image_count(void);
extern const void *mine_host_image_header(unsigned int);
extern long mine_host_image_slide(unsigned int);
extern const char *mine_host_image_name(unsigned int);
extern int mine_host_dladdr(const void *, Dl_info *);
extern int mine_host_unwind_sections(void *, struct dyld_unwind_sections *);
extern void mine_host_register_add_image(void (*)(const void *, long));
extern void mine_host_register_remove_image(void (*)(const struct mach_header *, long));

unsigned int _dyld_image_count(void) {
    return mine_host_image_count();
}
const void *_dyld_get_image_header(unsigned int index) {
    return mine_host_image_header(index);
}
long _dyld_get_image_vmaddr_slide(unsigned int index) {
    return mine_host_image_slide(index);
}
const char *_dyld_get_image_name(unsigned int index) {
    return mine_host_image_name(index);
}
int dladdr(const void *address, Dl_info *info) {
    return mine_host_dladdr(address, info);
}
bool _dyld_find_unwind_sections(void *address, struct dyld_unwind_sections *info) {
    return mine_host_unwind_sections(address, info) != 0;
}
void _dyld_register_func_for_add_image(void (*callback)(const void *, long)) {
    mine_host_register_add_image(callback);
}
void _dyld_register_func_for_remove_image(void (*callback)(const struct mach_header *, long)) {
    mine_host_register_remove_image(callback);
}
struct mach_header *_NSGetMachExecuteHeader(void) {
    return mine_host_execute_header();
}
const char *dyld_image_path_containing_address(const void *address) {
    return mine_host_image_containing(address, 0);
}
const struct mach_header *dyld_image_header_containing_address(const void *address) {
    return mine_host_image_containing(address, 1);
}
bool _dyld_is_memory_immutable(const void *address, size_t length) {
    return mine_host_image_immutable(address, length);
}
/* macOS facts for the named version sets in the pinned MIT OpenSwiftUI
 * Semantic/Semantics.swift. This port admits only the actual main platform;
 * unsupported release-set queries keep the existing host error path. */
static bool mine_macos_release_set(dyld_build_version_t *version) {
    if (version->platform != UINT32_MAX) return true;
    static const struct {uint32_t set, macos;} releases[] = {
        {0x07e30901,0x000a0f00}, {0x07e31201,0x000a0f01},
        {0x07e40301,0x000a0f04}, {0x07e40901,0x000a1000},
        {0x07e41015,0x000a1000}, {0x07e50301,0x000b0300},
        {0x07e50901,0x000c0000}, {0x07e51201,0x000c0100},
        {0x07e60301,0x000c0300}, {0x07e60901,0x000d0000},
        {0x07e62300,0x000d0300}, {0x07e70901,0x000e0000},
        {0x07e70d01,0x000e0200}, {0x07e80000,0x000f0000},
        {0x07e80100,0x000f0100}, {0x07e80200,0x000f0200},
        {0x07e80400,0x000f0400}, {0x07e90000,0x001a0000}
    };
    for (size_t i=0;i<sizeof(releases)/sizeof(releases[0]);i++)
        if (version->version==releases[i].set) {
            version->platform=1;version->version=releases[i].macos;return true;
        }
    return false;
}
bool _availability_version_check(uint32_t count,const dyld_build_version_t *versions) {
    if (!versions || !count)
        return false;
    const struct mine_guest_identity *profile=mine_guest_identity_profile();
    const uint32_t current=(profile->mac_major<<16)|(profile->mac_minor<<8)|profile->mac_patch;
    for (uint32_t i=0;i<count;i++) {
        dyld_build_version_t version=versions[i];
        if (mine_macos_release_set(&version) && version.platform==PLATFORM_MACOS && version.version<=current)
            return true;
    }
    return false;
}
int __availability_version_check(uint32_t count,const dyld_build_version_t *versions) {
    return _availability_version_check(count,versions);
}
bool dyld_program_sdk_at_least(dyld_build_version_t version) {
    mine_macos_release_set(&version);
    return mine_host_program_sdk_at_least(version.platform, version.version);
}
bool dyld_program_minos_at_least(dyld_build_version_t version) {
    if (!mine_macos_release_set(&version)) {
        /* Preserve the existing explicit unsupported policy, not a true guess. */
        return mine_host_program_sdk_at_least(version.platform,version.version);
    }
    const struct mach_header_64 *header=(const void*)_NSGetMachExecuteHeader();
    if (!header||header->magic!=MH_MAGIC_64) return false;
    const unsigned char *commands=(const void*)(header+1);size_t offset=0;
    for(uint32_t i=0;i<header->ncmds;i++) {
        if(offset>header->sizeofcmds||header->sizeofcmds-offset<sizeof(struct load_command))return false;
        const struct load_command *command=(const void*)(commands+offset);
        if(command->cmdsize<sizeof(*command)||command->cmdsize>header->sizeofcmds-offset)return false;
        if(command->cmd==LC_BUILD_VERSION) {
            if(command->cmdsize<sizeof(struct build_version_command))return false;
            const struct build_version_command *build=(const void*)command;
            return build->platform==version.platform&&build->minos>=version.version;
        }
        if(command->cmd==LC_VERSION_MIN_MACOSX) {
            if(command->cmdsize<sizeof(struct version_min_command))return false;
            const struct version_min_command *build=(const void*)command;
            return version.platform==1&&build->version>=version.version;
        }
        offset+=command->cmdsize;
    }
    return false;
}
void _dyld_objc_notify_register(_dyld_objc_notify_mapped mapped, _dyld_objc_notify_init init,
                                _dyld_objc_notify_unmapped unmapped) {
    mine_host_objc_notify_register(mapped, init, unmapped);
}

/* Mine loads individual source-built images. No dyld shared cache or
 * precomputed ObjC closure tables exist. These queries describe those optional
 * optimizations, not the runtime's ordinary class/protocol/selector registries. */
const void *_dyld_get_shared_cache_range(size_t *length) {
    (void)length; /* No range: as in dyld2, the output is not written. */
    return 0;
}
bool dyld_shared_cache_some_image_overridden(void) {
    return false;
}
bool _dyld_shared_cache_contains_path(const char *path) {
    (void)path;
    return false;
}
const char *_dyld_get_objc_selector(const char *name) {
    (void)name;
    return 0;
}
void _dyld_for_each_objc_class(const char *name, void (^callback)(void *, bool, bool *)) {
    (void)name;
    (void)callback;
}
void _dyld_for_each_objc_protocol(const char *name, void (^callback)(void *, bool, bool *)) {
    (void)name;
    (void)callback;
}

/* Accept a valid, readable 64-bit header supplied by the caller, including
 * headers outside the loader's registry. Walk only the advertised commands.
 * Section addresses are VM addresses plus the slide derived from __TEXT. */
static uint8_t *image_data(const struct mach_header_64 *header, const char *segment,
                           const char *section, unsigned long *size) {
    if (!header || header->magic != MH_MAGIC_64 || !segment || !size)
        return 0;
    const uint8_t *commands = (const uint8_t *)(header + 1);
    size_t offset = 0;
    uintptr_t slide = 0;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if (offset > header->sizeofcmds ||
            header->sizeofcmds - offset < sizeof(struct load_command))
            return 0;
        const struct load_command *command = (const void *)(commands + offset);
        if (command->cmdsize < sizeof(*command) || command->cmdsize > header->sizeofcmds - offset)
            return 0;
        if (command->cmd == LC_SEGMENT_64) {
            if (command->cmdsize < sizeof(struct segment_command_64))
                return 0;
            const struct segment_command_64 *seg = (const void *)command;
            if (seg->nsects > (command->cmdsize - sizeof(*seg)) / sizeof(struct section_64))
                return 0;
            if (!strncmp(seg->segname, SEG_TEXT, 16))
                slide = (uintptr_t)header - seg->vmaddr;
            if (!strncmp(seg->segname, segment, 16)) {
                if (!section) {
                    *size = seg->vmsize;
                    return (uint8_t *)(slide + seg->vmaddr);
                }
                const struct section_64 *sections = (const void *)(seg + 1);
                for (uint32_t j = 0; j < seg->nsects; ++j)
                    if (!strncmp(sections[j].segname, segment, 16) &&
                        !strncmp(sections[j].sectname, section, 16)) {
                        *size = sections[j].size;
                        return (uint8_t *)(slide + sections[j].addr);
                    }
            }
        }
        offset += command->cmdsize;
    }
    return 0; /* A miss leaves the size output unchanged, matching libmacho. */
}
uint8_t *getsectiondata(const struct mach_header_64 *header, const char *segment,
                        const char *section, unsigned long *size) {
    return section ? image_data(header, segment, section, size) : 0;
}
uint8_t *getsegmentdata(const struct mach_header_64 *header, const char *segment,
                        unsigned long *size) {
    return image_data(header, segment, 0, size);
}
const struct section_64 *getsectbynamefromheader_64(const struct mach_header_64 *header,
                                                  const char *segment, const char *section) {
    if (!header || header->magic != MH_MAGIC_64 || !segment || !section)
        return NULL;
    const uint8_t *commands = (const uint8_t *)(header + 1);
    size_t offset = 0;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if (offset > header->sizeofcmds || header->sizeofcmds - offset < sizeof(struct load_command))
            return NULL;
        const struct load_command *command = (const void *)(commands + offset);
        if (command->cmdsize < sizeof(*command) || command->cmdsize > header->sizeofcmds - offset)
            return NULL;
        if (command->cmd == LC_SEGMENT_64) {
            if (command->cmdsize < sizeof(struct segment_command_64))
                return NULL;
            const struct segment_command_64 *seg = (const void *)command;
            if (seg->nsects > (command->cmdsize - sizeof(*seg)) / sizeof(struct section_64))
                return NULL;
            const struct section_64 *sections = (const void *)(seg + 1);
            if (!strncmp(seg->segname, segment, 16))
                for (uint32_t j = 0; j < seg->nsects; ++j)
                    if (!strncmp(sections[j].segname, segment, 16) &&
                        !strncmp(sections[j].sectname, section, 16))
                        return &sections[j];
        }
        offset += command->cmdsize;
    }
    return NULL;
}
/* Legacy libmacho entry points used by older clients (Chromium/Electron). The
 * no-header variants operate on the main executable, mirroring the Apple ABI
 * where _mh_execute_header is implied. Mine's 64-bit loader never produces a
 * 32-bit image, so the 32-bit fromheader form treats its header as 64-bit. */
char *getsectdata(const char *segname, const char *sectname, unsigned long *size) {
    return (char *)getsectiondata(
        (const struct mach_header_64 *)mine_host_execute_header(), segname, sectname, size);
}
const struct section_64 *getsectbyname(const char *segname, const char *sectname) {
    return getsectbynamefromheader_64(
        (const struct mach_header_64 *)mine_host_execute_header(), segname, sectname);
}
char *getsectdatafromheader(const struct mach_header *header, const char *segname,
                            const char *sectname, unsigned long *size) {
    return (char *)getsectiondata((const struct mach_header_64 *)header, segname, sectname, size);
}
char *getsectdatafromheader_64(const struct mach_header_64 *header, const char *segname,
                               const char *sectname, unsigned long *size) {
    return (char *)getsectiondata(header, segname, sectname, size);
}
