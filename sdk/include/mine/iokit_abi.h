/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include <stddef.h>
enum { MINE_IOKIT_PARTITION=1,MINE_IOKIT_SIZE=2,MINE_IOKIT_DEVICE=4,MINE_IOKIT_ITERATOR=8,MINE_IOKIT_DISPLAY=16,
       MINE_IOKIT_PCI=32,MINE_IOKIT_DISPLAY_CONTROLLER=64,MINE_IOKIT_PLATFORM=128,MINE_IOKIT_REGISTRY_ROOT=256 };
struct mine_iokit_info {
    char name[128],class_name[128],bsd_name[128];
    uint64_t size;
    uint32_t major,minor,flags;
};
static inline uint64_t mine_iokit_catalog_id(const struct mine_iokit_info *info) {
    if (info->flags & MINE_IOKIT_DEVICE) return ((uint64_t)info->major << 32) | info->minor;
    uint64_t id = UINT64_C(14695981039346656037);
    const char *name = info->name[0] ? info->name : info->class_name;
    for (; *name; ++name) id = (id ^ (unsigned char)*name) * UINT64_C(1099511628211);
    return id ? id : 1;
}
struct mine_iokit_display_info {
    uint32_t id, pixel_width, pixel_height, width_mm, height_mm;
    uint32_t vendor, product, serial, subpixel_layout, has_edid;
    int32_t refresh_millihz;
    char name[128];
};
struct mine_iokit_pci_info {
    uint64_t registry_id, dedicated_bytes;
    uint32_t vendor, device, class_code, revision;
    char model[256];
};
enum { MINE_IOKIT_PLATFORM_INFO_VERSION=1,
       MINE_IOKIT_PLATFORM_MANUFACTURER=1u<<0, MINE_IOKIT_PLATFORM_MODEL=1u<<1,
       MINE_IOKIT_PLATFORM_VERSION=1u<<2, MINE_IOKIT_PLATFORM_BOARD=1u<<3,
       MINE_IOKIT_PLATFORM_SERIAL=1u<<4, MINE_IOKIT_PLATFORM_UUID=1u<<5 };
/* Input schema is checked before writing. Unknown, unreadable, or oversized
 * attributes remain absent (flag clear and bytes zero), never synthesized.
 * Return values are IOKit/KERN codes, not -1/errno. Failure leaves out intact. */
struct mine_iokit_platform_info {
    uint32_t struct_size,version,flags,reserved;
    char manufacturer[128],model[128],version_name[128],board_id[128],serial[128],uuid[40];
};
#if defined(__cplusplus)
static_assert(sizeof(mine_iokit_platform_info)==696);
static_assert(alignof(mine_iokit_platform_info)==4);
static_assert(offsetof(mine_iokit_platform_info,manufacturer)==16);
static_assert(offsetof(mine_iokit_platform_info,uuid)==656);
#else
_Static_assert(sizeof(struct mine_iokit_platform_info)==696,"platform info ABI size");
_Static_assert(_Alignof(struct mine_iokit_platform_info)==4,"platform info ABI alignment");
_Static_assert(offsetof(struct mine_iokit_platform_info,manufacturer)==16,"platform manufacturer offset");
_Static_assert(offsetof(struct mine_iokit_platform_info,uuid)==656,"platform UUID offset");
#endif
#ifdef __cplusplus
extern "C" {
#endif
int mine_iokit_query(const char *provider,const char *bsd_name,uint32_t *iterator);
int mine_iokit_match(const char *provider, const char *bsd_name, const char *name, const uint64_t *entry_id,
                     uint32_t *iterator);
int mine_iokit_get_pci(uint32_t service, struct mine_iokit_pci_info *);
int mine_iokit_get_platform(uint32_t service, struct mine_iokit_platform_info *);
int mine_iokit_main(uint32_t *port);
int mine_iokit_valid_main(uint32_t port);
int mine_iokit_parent(uint32_t object, const char *plane, uint32_t *parent);
uint32_t mine_iokit_next(uint32_t iterator);
int mine_iokit_info(uint32_t object,struct mine_iokit_info *);
int mine_iokit_conforms(uint32_t object,const char *class_name);
int mine_iokit_display_service(uint32_t display, uint32_t *service);
int mine_iokit_get_display(uint32_t service, struct mine_iokit_display_info *);
#ifdef __cplusplus
}
#endif
