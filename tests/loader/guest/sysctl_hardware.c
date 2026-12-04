/* SPDX-License-Identifier: MIT -- hardware facts and Tahoe-observed public ABI. */
#include "cocoa_check.h"
#include <sys/sysctl.h>
#include <mine/task_abi.h>
#include <stdint.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <ctype.h>
static void canary(const unsigned char *bytes,size_t start,size_t end) {
    for(size_t i=start;i<end;i++)CHECK(bytes[i]==0xa5);
}
static unsigned char *query(const char *name,size_t expected,size_t *size) {
    size_t length=0;int result=sysctlbyname(name,NULL,&length,NULL,0);
    if(result) { CHECK((!strcmp(name,"hw.model") || !strcmp(name,"hw.cpufrequency") || !strcmp(name,"hw.cachelinesize") || !strcmp(name,"hw.l1icachesize") || !strcmp(name,"hw.l1dcachesize") || !strcmp(name,"hw.l2cachesize") || !strcmp(name,"hw.l3cachesize") || !strcmp(name,"hw.cpufamily")) && (errno==ENOENT || errno==EACCES));*size=0;return NULL; }
    CHECK(length && length<4096 && (!expected || length==expected));*size=length;
    unsigned char *bytes=malloc(length+16);CHECK(bytes);
    size_t capacities[]={0,1,length-1};
    for(unsigned i=0;i<sizeof(capacities)/sizeof(*capacities);i++) {
        memset(bytes,0xa5,length+16);size_t available=capacities[i];errno=0;
        CHECK(sysctlbyname(name,bytes,&available,NULL,0)==-1 && errno==ENOMEM && available==0);
        canary(bytes,0,length+16);
    }
    for(unsigned large=0;large<2;large++) {
        memset(bytes,0xa5,length+16);size_t available=length+(large ? 16 : 0);
        CHECK(sysctlbyname(name,bytes,&available,NULL,0)==0 && available==length);
        canary(bytes,length,length+16);
    }
    unsigned char *saved=malloc(length);CHECK(saved);memcpy(saved,bytes,length);
    memset(bytes,0xa5,length+16);errno=0;
    CHECK(sysctlbyname(name,bytes,NULL,NULL,0)==-1 && errno==ENOMEM);canary(bytes,0,length+16);
    CHECK(sysctlbyname(name,NULL,NULL,NULL,0)==0);
    size_t available=(size_t)-1;CHECK(sysctlbyname(name,NULL,&available,NULL,0)==0 && available==length);
    uint32_t write=1;available=length;errno=0;
    CHECK(sysctlbyname(name,bytes,&available,&write,sizeof(write))==-1 && errno==EPERM && available==length);
    canary(bytes,0,length+16);
    CHECK(sysctlbyname(name,bytes,&available,&write,0)==0 && available==length && !memcmp(bytes,saved,length));
    memset(bytes,0xa5,length+16);available=length;
    CHECK(sysctlbyname(name,bytes,&available,NULL,sizeof(write))==0 && available==length && !memcmp(bytes,saved,length));
    canary(bytes,length,length+16);
    if(length==8) {
        unsigned char shortValue[8];memset(shortValue,0xa5,sizeof(shortValue));available=4;errno=0;
        int small=sysctlbyname(name,shortValue,&available,NULL,0);
        if(!strcmp(name,"hw.memsize")) {
            uint64_t memory;memcpy(&memory,saved,8);
            if(memory>INT32_MAX){CHECK(small==-1 && errno==ERANGE && available==4);canary(shortValue,0,sizeof(shortValue));}
            else {int32_t actual;memcpy(&actual,shortValue,4);CHECK(small==0 && available==4 && actual==(int32_t)memory);canary(shortValue,4,sizeof(shortValue));}
        } else {CHECK(small==-1 && errno==ENOMEM && available==0);canary(shortValue,0,sizeof(shortValue));}
    }
    memcpy(bytes,saved,length);free(saved);return bytes;
}
static void mib(const char *name,int oid,size_t expected) {
    size_t length=0;int byname=sysctlbyname(name,NULL,&length,NULL,0);
    int names[]={CTL_HW,oid};size_t size=0;
    if(byname){CHECK(sysctl(names,2,NULL,&size,NULL,0)==-1 && errno==ENOENT);return;}
    CHECK(sysctl(names,2,NULL,&size,NULL,0)==0 && size==expected);
    unsigned char value[256],reference[256];CHECK(length<=sizeof(reference) && size<=sizeof(value));
    size_t actual=sizeof(value);memset(value,0xa5,sizeof(value));
    CHECK(sysctl(names,2,value,&actual,NULL,0)==0 && actual==size);canary(value,size,sizeof(value));
    size_t refLength=sizeof(reference);CHECK(sysctlbyname(name,reference,&refLength,NULL,0)==0);
    if(oid==HW_CPU_FREQ){uint64_t full;uint32_t legacy;memcpy(&full,reference,8);memcpy(&legacy,value,4);CHECK(legacy==(uint32_t)full);}
    else CHECK(refLength==actual && !memcmp(value,reference,actual));
    memset(value,0xa5,sizeof(value));actual=size-1;errno=0;
    CHECK(sysctl(names,2,value,&actual,NULL,0)==-1 && errno==ENOMEM && actual==0);canary(value,0,sizeof(value));
    CHECK(sysctl(names,2,NULL,NULL,NULL,0)==0);
    CHECK(sysctl(names,2,value,NULL,NULL,0)==-1 && errno==ENOMEM);canary(value,0,sizeof(value));
    if(oid==HW_MEMSIZE) {
        uint64_t memory;memcpy(&memory,reference,8);actual=4;errno=0;
        int result=sysctl(names,2,value,&actual,NULL,0);
        if(memory>INT32_MAX){CHECK(result==-1 && errno==ERANGE && actual==4);canary(value,0,sizeof(value));}
        else {int32_t small;memcpy(&small,value,4);CHECK(!result && actual==4 && small==(int32_t)memory);canary(value,4,sizeof(value));}
    }
}
static uint64_t frequencyFromHost(void) {
    const char *paths[]={"/sys/devices/system/cpu/cpu0/cpufreq/base_frequency",
        "/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq","/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq"};
    for(unsigned i=0;i<sizeof(paths)/sizeof(*paths);i++) {
        FILE *file=fopen(paths[i],"r");if(!file)continue;
        char line[64];unsigned long long khz=0;int scanned=fgets(line,sizeof(line),file) ? sscanf(line,"%llu",&khz) : 0;fclose(file);
        if(scanned==1 && khz && khz<=UINT64_MAX/1000)return khz*1000;
    }
    return 0;
}
static uint32_t host_cache_size(unsigned level,const char *type) {
    for(int index=0;index<32;index++) {
        char path[128];FILE *file;
        snprintf(path,sizeof(path),"/sys/devices/system/cpu/cpu0/cache/index%d/level",index);
        file=fopen(path,"r");if(!file)continue;
        unsigned value=0;int read=fscanf(file,"%u",&value);fclose(file);
        if(read!=1||value!=level)continue;
        if(type) {
            snprintf(path,sizeof(path),"/sys/devices/system/cpu/cpu0/cache/index%d/type",index);
            file=fopen(path,"r");if(!file)continue;
            char line[32];if(!fgets(line,sizeof(line),file)) {fclose(file);continue;}
            fclose(file);
            if(strncmp(line,type,strlen(type)))continue;
        }
        snprintf(path,sizeof(path),"/sys/devices/system/cpu/cpu0/cache/index%d/size",index);
        file=fopen(path,"r");if(!file)continue;
        char text[32];if(!fgets(text,sizeof(text),file)) {fclose(file);continue;}
        fclose(file);
        char *unit=text+strspn(text,"0123456789");
        unsigned long long bytes=strtoull(text,0,0);
        unsigned multiplier=unit&&*unit=='K'?1024u:unit&&*unit=='M'?1024u*1024u:1;
        if(bytes)return (uint32_t)(bytes*multiplier);
    }
    return 0;
}
static uint32_t host_cacheline(void) {
    FILE *file=fopen("/sys/devices/system/cpu/cpu0/cache/index0/coherency_line_size","r");
    if(!file)return 0;
    unsigned int value=0;int read=fscanf(file,"%u",&value);fclose(file);
    return read==1 ? value : 0;
}
int main(void) {
    const char *names[]={"hw.cputype","hw.cpusubtype","hw.cpu64bit_capable","hw.optional.x86_64","hw.optional.64bitops","hw.ncpu","hw.model","hw.cpufrequency","hw.memsize","hw.pagesize","hw.cachelinesize","hw.l1icachesize","hw.l1dcachesize","hw.l2cachesize","hw.l3cachesize","hw.cpufamily"};
    for(unsigned i=0;i<sizeof(names)/sizeof(*names);i++) {
        size_t size=0;
        int expected_width=i==6 ? 0 : (i==7 || i==8) ? 8 : 4;
        unsigned char *value=query(names[i],expected_width,&size);
        if(!value){CHECK(i==6 || i==7);continue;}
        int32_t scalar=0;
        if(i==0){memcpy(&scalar,value,4);CHECK(scalar==7);}
        if(i==1){memcpy(&scalar,value,4);CHECK(scalar==3);}
        if(i>=2 && i<=4){memcpy(&scalar,value,4);CHECK(scalar==1);}
        if(i==5){memcpy(&scalar,value,4);CHECK(scalar>0 && scalar==sysconf(_SC_NPROCESSORS_CONF));}
        if(i==6) {
            CHECK(value[size-1]==0 && strlen((char *)value)+1==size);
            FILE *file=fopen("/sys/class/dmi/id/product_name","r");
            if(file){char model[256];CHECK(fgets(model,sizeof(model),file));fclose(file);model[strcspn(model,"\r\n")]=0;CHECK(!strcmp(model,(char *)value));}
        }
        if(i==7){uint64_t frequency;memcpy(&frequency,value,8);CHECK(frequency>0 && frequency==frequencyFromHost());}
        if(i==8){uint64_t memory;memcpy(&memory,value,8);CHECK(memory>0 && memory==mine_task_physical_memory());}
        if(i==9){int32_t page;memcpy(&page,value,4);CHECK(page>0 && page==(int32_t)sysconf(_SC_PAGESIZE));}
        if(i==10){int32_t line;memcpy(&line,value,4);uint32_t host=host_cacheline();if(host)CHECK(line==(int32_t)host);else CHECK(line>0);}
        if(i==11){int32_t cache;memcpy(&cache,value,4);uint32_t host=host_cache_size(1,"Instruction");if(host)CHECK(cache==(int32_t)host);else CHECK(cache>0);}
        if(i==12){int32_t cache;memcpy(&cache,value,4);uint32_t host=host_cache_size(1,"Data");if(host)CHECK(cache==(int32_t)host);else CHECK(cache>0);}
        if(i==13){int32_t cache;memcpy(&cache,value,4);uint32_t host=host_cache_size(2,NULL);if(host)CHECK(cache==(int32_t)host);else CHECK(cache>0);}
        if(i==14){int32_t cache;memcpy(&cache,value,4);uint32_t host=host_cache_size(3,NULL);if(host)CHECK(cache==(int32_t)host);else CHECK(cache>0);}
        if(i==15){int32_t family;memcpy(&family,value,4);CHECK(family>=0 && family<256);}
        free(value);
    }
    size_t modelLength=0;if(!sysctlbyname("hw.model",NULL,&modelLength,NULL,0))mib("hw.model",HW_MODEL,modelLength);
    mib("hw.ncpu",HW_NCPU,4);mib("hw.cpufrequency",HW_CPU_FREQ,4);mib("hw.memsize",HW_MEMSIZE,8);
    mib("hw.pagesize",HW_PAGESIZE,4);mib("hw.cachelinesize",HW_CACHELINE,4);
    mib("hw.l1icachesize",HW_L1ICACHESIZE,4);mib("hw.l1dcachesize",HW_L1DCACHESIZE,4);
    mib("hw.l2cachesize",HW_L2CACHESIZE,4);mib("hw.l3cachesize",HW_L3CACHESIZE,4);
    mib("hw.cpufamily",HW_CPUFAMILY,4);
    unsigned char bytes[16];memset(bytes,0xa5,sizeof(bytes));size_t length=sizeof(bytes);errno=0;
    CHECK(sysctlbyname("hw.mine_nonexistent_hardware_key",bytes,&length,NULL,0)==-1 && errno==ENOENT && length==sizeof(bytes));canary(bytes,0,sizeof(bytes));
    CHECK(sysctlbyname(NULL,bytes,&length,NULL,0)==-1 && errno==EFAULT);
    int namesUnknown[]={CTL_HW,0x7fffffff};CHECK(sysctl(namesUnknown,2,bytes,&length,NULL,0)==-1 && errno==ENOENT);
    CHECK(sysctl(NULL,2,bytes,&length,NULL,0)==-1 && errno==EFAULT);
    // Preserve Mine's earlier streaming KERN_PROC short-copy contract.
    int process[]={CTL_KERN,KERN_PROC,KERN_PROC_PID,getpid()};length=12;errno=0;
    CHECK(sysctl(process,4,bytes,&length,NULL,0)==-1 && errno==ENOMEM && length==12);
    puts("sysctl-hardware:sixteen keys widths host facts MIB coherence atomic short reads NULL queries readonly errors legacy process");return 0;
}
