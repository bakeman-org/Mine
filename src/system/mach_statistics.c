/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
#include <stdio.h>
#include <string.h>
extern mach_port_t mine_host_mach_host_self(void);
extern kern_return_t mine_host_host_info(host_t,host_flavor_t,host_info_t,mach_msg_type_number_t *,cpu_type_t,cpu_subtype_t);
extern kern_return_t mine_host_host_page_size(host_t,vm_size_t *);
extern kern_return_t mine_host_host_statistics(host_t,host_flavor_t,host_info_t,mach_msg_type_number_t *);
extern kern_return_t mine_host_host_statistics64(host_t,host_flavor_t,host_info64_t,mach_msg_type_number_t *);
extern kern_return_t mine_host_task_info(task_t,task_flavor_t,task_info_t,mach_msg_type_number_t *);
extern kern_return_t mine_host_vm_region_recurse(task_t,mach_vm_address_t *,mach_vm_size_t *,natural_t *,vm_region_recurse_info_t,mach_msg_type_number_t *);
extern kern_return_t mine_host_vm_region(task_t,mach_vm_address_t *,mach_vm_size_t *,vm_region_flavor_t,
                                        vm_region_info_t,mach_msg_type_number_t *,mach_port_t *);
mach_port_t mach_host_self(void) { return mine_host_mach_host_self(); }
kern_return_t host_info(host_t port,host_flavor_t flavor,host_info_t info,mach_msg_type_number_t *count) {
#if defined(__arm64__) || defined(__aarch64__)
    return mine_host_host_info(port,flavor,info,count,CPU_TYPE_ARM64,CPU_SUBTYPE_ARM64_ALL);
#else
    return mine_host_host_info(port,flavor,info,count,CPU_TYPE_X86,CPU_SUBTYPE_X86_ALL);
#endif
}
kern_return_t host_page_size(host_t port, vm_size_t *size) { return mine_host_host_page_size(port,size); }
kern_return_t host_statistics(host_t port,host_flavor_t f,host_info_t info,mach_msg_type_number_t *count) {
    return mine_host_host_statistics(port,f,info,count);
}
kern_return_t host_statistics64(host_t port, host_flavor_t flavor, host_info64_t info,
                                mach_msg_type_number_t *count) {
    return mine_host_host_statistics64(port, flavor, info, count);
}
kern_return_t task_info(task_t task,task_flavor_t f,task_info_t info,mach_msg_type_number_t *count) {
    return mine_host_task_info(task,f,info,count);
}
kern_return_t mach_vm_region_recurse(task_t task,mach_vm_address_t *at,mach_vm_size_t *size,natural_t *depth,
                                     vm_region_recurse_info_t info,mach_msg_type_number_t *count) {
    return mine_host_vm_region_recurse(task,at,size,depth,info,count);
}
kern_return_t mach_vm_region(task_t task,mach_vm_address_t *at,mach_vm_size_t *size,vm_region_flavor_t flavor,
                            vm_region_info_t info,mach_msg_type_number_t *count,mach_port_t *object_name) {
    return mine_host_vm_region(task,at,size,flavor,info,count,object_name);
}
kern_return_t vm_region_64(task_t task,vm_address_t *at,vm_size_t *size,vm_region_flavor_t flavor,
                          vm_region_info_t info,mach_msg_type_number_t *count,mach_port_t *object_name) {
    if (!at || !size) return KERN_INVALID_ARGUMENT;
    mach_vm_address_t position = *at;
    mach_vm_size_t length = 0;
    kern_return_t result = mach_vm_region(task,&position,&length,flavor,info,count,object_name);
    if (!result) { *at = (vm_address_t)position; *size = (vm_size_t)length; }
    return result;
}
kern_return_t vm_region_recurse_64(task_t task,vm_address_t *at,vm_size_t *size,natural_t *depth,
                                  vm_region_recurse_info_t info,mach_msg_type_number_t *count) {
    if (!at || !size) return KERN_INVALID_ARGUMENT;
    mach_vm_address_t position=*at; mach_vm_size_t length=0;
    kern_return_t result=mine_host_vm_region_recurse(task,&position,&length,depth,info,count);
    if (!result) { *at=(vm_address_t)position; *size=(vm_size_t)length; }
    return result;
}
/* host_processor_info over the Linux /proc/stat view: per-CPU jiffies map
 * onto Darwin's user/system/idle/nice tick slots in kernel order. */
kern_return_t host_processor_info(host_t port,host_flavor_t flavor,natural_t *count,
                                  processor_info_array_t *info,mach_msg_type_number_t *info_count) {
    (void)port;
    if (!count||!info||!info_count)return KERN_INVALID_ARGUMENT;
    if (flavor!=PROCESSOR_CPU_LOAD_INFO)return KERN_INVALID_ARGUMENT;
    FILE *stat=fopen("/proc/stat","r");
    if (!stat)return KERN_FAILURE;
    natural_t cpus=0;
    char line[512];
    unsigned long long values[10];
    while (fgets(line,sizeof(line),stat)) {
        if (strncmp(line,"cpu",3))continue;
        if (line[3]<'0'||line[3]>'9')continue;
        cpus++;
    }
    if (!cpus){fclose(stat);return KERN_FAILURE;}
    vm_address_t address=0;
    kern_return_t result=vm_allocate(mach_task_self(),&address,
        (vm_size_t)cpus*sizeof(processor_cpu_load_info_data_t),1 /*VM_FLAGS_ANYWHERE*/);
    if (result){fclose(stat);return result;}
    rewind(stat);
    processor_cpu_load_info_t table=(processor_cpu_load_info_t)address;
    natural_t index=0;
    while (index<cpus&&fgets(line,sizeof(line),stat)) {
        if (strncmp(line,"cpu",3)||line[3]<'0'||line[3]>'9')continue;
        int filled=sscanf(line,"cpu%*u %llu %llu %llu %llu %llu %llu %llu %llu %llu %llu",
            &values[0],&values[1],&values[2],&values[3],&values[4],&values[5],
            &values[6],&values[7],&values[8],&values[9]);
        if (filled<4)continue;
        table[index].cpu_ticks[CPU_STATE_USER]=(natural_t)values[0];
        table[index].cpu_ticks[CPU_STATE_NICE]=(natural_t)values[1];
        table[index].cpu_ticks[CPU_STATE_SYSTEM]=(natural_t)values[2];
        table[index].cpu_ticks[CPU_STATE_IDLE]=(natural_t)values[3];
        index++;
    }
    fclose(stat);
    if (index!=cpus){vm_deallocate(mach_task_self(),address,(vm_size_t)cpus*sizeof(processor_cpu_load_info_data_t));return KERN_FAILURE;}
    *count=cpus;
    *info=(processor_info_array_t)address;
    *info_count=(mach_msg_type_number_t)(cpus*PROCESSOR_CPU_LOAD_INFO_COUNT);
    return KERN_SUCCESS;
}
