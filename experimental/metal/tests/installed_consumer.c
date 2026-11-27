/* SPDX-License-Identifier: MIT -- plain C consumer of installed public headers. */
#include <mine/metal/mine_air.h>
#include <mine/metal/mine_metallib.h>
#include <mine/metal/mine_vk.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
_Static_assert(sizeof(mine_air_binding)==24,"AIR binding ABI");
_Static_assert(sizeof(mine_air_metrics)==48,"AIR metrics ABI");
_Static_assert(sizeof(mine_metallib_entry)==104,"container entry ABI");
_Static_assert(sizeof(mine_vk_device_info)==272,"device info ABI");
_Static_assert(sizeof(mine_vk_stats)==72,"stats ABI");
int main(int argc,char **argv) {
    if(argc!=2)return 2;
    FILE *f=fopen(argv[1],"rb");if(!f)return 3;
    if(fseek(f,0,SEEK_END))return 3;
    long size=ftell(f);if(size<=0||fseek(f,0,SEEK_SET))return 3;
    void *bytes=malloc((size_t)size);if(!bytes)return 3;
    if(fread(bytes,1,(size_t)size,f)!=(size_t)size)return 3;
    fclose(f);
    char error[1024];mine_metallib_library *container=NULL;mine_air_module *module=NULL;
    int code=mine_metallib_parse_library(bytes,(size_t)size,&container,error,sizeof error);
    free(bytes);if(code){fprintf(stderr,"%s\n",error);return 1;}
    mine_metallib_entry entry;
    if(mine_metallib_get_entry(container,0,&entry)||entry.function_type!=MINE_METALLIB_KERNEL)return 1;
    code=mine_metallib_compile_kernel(container,entry.name,NULL,&module,error,sizeof error);
    mine_metallib_library_destroy(container);
    if(code){fprintf(stderr,"%s\n",error);return 1;}
    size_t code_size=0;const uint32_t *words=mine_air_module_words(module,&code_size);
    if(!words||words[0]!=0x07230203||code_size%4)return 1;
    mine_vk_device *device=NULL;mine_vk_pipeline *pipeline=NULL,*duplicate=NULL;
    if(mine_vk_device_create(0x8086,MINE_VK_VALIDATION,&device,error,sizeof error)||
       mine_vk_pipeline_create(device,module,&pipeline,error,sizeof error)||
       mine_vk_pipeline_create(device,module,&duplicate,error,sizeof error)){
        fprintf(stderr,"%s\n",error);return 1;
    }
    mine_air_module_destroy(module);
    mine_vk_stats stats=mine_vk_device_get_stats(device);
    mine_vk_device_info info=mine_vk_device_get_info(device);
    if(stats.pipeline_creates!=1||stats.pipeline_hits!=1||stats.validation_errors||info.vendor!=0x8086)return 1;
    mine_vk_device_destroy(device);
    mine_vk_pipeline_destroy(pipeline);mine_vk_pipeline_destroy(duplicate);
    printf("{\"exit\":0,\"code_bytes\":%zu,\"vendor\":%u,\"pipeline_creates\":1,\"pipeline_hits\":1,\"validation_errors\":0}\n",code_size,info.vendor);
    return 0;
}
