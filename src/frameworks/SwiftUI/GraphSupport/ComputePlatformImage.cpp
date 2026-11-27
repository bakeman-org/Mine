// SPDX-License-Identifier: MIT -- own Mach-O image identity reader over Mine's real dladdr.
#include <platform/image.h>
#include <mach-o/loader.h>
#include <dlfcn.h>
#include <string.h>
#include <stdint.h>
extern "C" void platform_image_infos_for_addresses(unsigned count,const void *addresses[],platform_image_info_t infos[]) {
 for(unsigned i=0;i<count;i++) {
  memset(&infos[i],0,sizeof(infos[i]));Dl_info dl={};
  if(!addresses[i]||!dladdr(addresses[i],&dl)||!dl.dli_fbase)continue;
  const auto *header=(const mach_header*)dl.dli_fbase;
  if(header->magic!=MH_MAGIC&&header->magic!=MH_MAGIC_64)continue;
  const unsigned char *commands=(const unsigned char*)header+(header->magic==MH_MAGIC_64?sizeof(mach_header_64):sizeof(mach_header));
  size_t offset=0;
  for(uint32_t j=0;j<header->ncmds;j++) {
   if(offset+sizeof(load_command)>header->sizeofcmds)break;
   const auto *command=(const load_command*)(commands+offset);
   if(command->cmdsize<sizeof(load_command)||command->cmdsize>header->sizeofcmds-offset)break;
   if(command->cmd==0x1b&&command->cmdsize>=24){memcpy(infos[i].identifier,(const char*)command+8,16);break;}
   offset+=command->cmdsize;
  }
  infos[i].offset=(uintptr_t)addresses[i]-(uintptr_t)header;
 }
}
