/* SPDX-License-Identifier: MIT -- real installed headers / shared-library C consumer. */
#include <mine/metal/mine_air.h>
#include <mine/metal/mine_metallib.h>
#include <mine/metal/mine_vk.h>
#include <mine/metal/mine_msl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
_Static_assert(sizeof(mine_air_binding)==24,"AIR legacy binding ABI");
_Static_assert(sizeof(mine_air_resource)==40,"AIR additive resource ABI");
_Static_assert(sizeof(mine_msl_options)==16,"MSL options ABI");
_Static_assert(sizeof(mine_msl_resource)==32,"MSL resource ABI");
_Static_assert(sizeof(mine_msl_metrics)==32,"MSL metrics ABI");
static void *read_input(const char *path,size_t *size) {
    FILE *f=fopen(path,"rb");if(!f)return NULL;
    if(fseek(f,0,SEEK_END))return NULL;long n=ftell(f);if(n<=0||fseek(f,0,SEEK_SET))return NULL;
    void *data=malloc((size_t)n);if(!data||fread(data,1,(size_t)n,f)!=(size_t)n)return NULL;
    fclose(f);*size=(size_t)n;return data;
}
int main(int argc,char **argv) {
    if(argc!=3)return 2;char diag[4096];size_t n;void *source=read_input(argv[1],&n);if(!source)return 3;
    mine_air_library *air=NULL;mine_air_module *compute=NULL;
    if(mine_air_parse_library(source,n,MINE_AIR_AUTO,&air,diag,sizeof diag)){fprintf(stderr,"%s\n",diag);return 1;}free(source);
    const char *entry=mine_air_library_kernel_name(air,0);
    if(!entry||mine_air_compile_kernel(air,entry,NULL,&compute,diag,sizeof diag)){fprintf(stderr,"%s\n",diag);return 1;}
    mine_air_library_destroy(air);size_t compute_bytes;const uint32_t *cw=mine_air_module_words(compute,&compute_bytes);
    if(!cw||cw[0]!=0x07230203||compute_bytes%4)return 1;mine_air_module_destroy(compute);
    source=read_input(argv[2],&n);if(!source)return 3;mine_msl_library *msl=NULL;
    if(mine_msl_parse_library(source,n,&msl,diag,sizeof diag)){fprintf(stderr,"%s\n",diag);return 1;}free(source);
    size_t count=mine_msl_library_entry_count(msl);if(count!=2)return 1;mine_msl_module *module[2]={NULL,NULL};
    for(size_t i=0;i<count;i++) {
        mine_msl_options options={sizeof(options),(uint32_t)mine_msl_library_entry_stage(msl,i),0,0};
        if(mine_msl_compile_stage(msl,mine_msl_library_entry_name(msl,i),&options,&module[i],diag,sizeof diag)){fprintf(stderr,"%s\n",diag);return 1;}
    }
    mine_msl_library_destroy(msl);size_t sizes[2];
    for(size_t i=0;i<count;i++) {const uint32_t *w=mine_msl_module_words(module[i],&sizes[i]);if(!w||sizes[i]<5||w[0]!=0x07230203)return 1;mine_msl_module_destroy(module[i]);}
    printf("{\"exit\":0,\"real_C_consumer\":true,\"compute_bytes\":%zu,\"graphics_stage_words\":[%zu,%zu],\"modules_outlive_libraries\":true}\n",compute_bytes,sizes[0],sizes[1]);return 0;
}
