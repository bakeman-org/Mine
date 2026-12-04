/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
#include <mach/vm_param.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <sys/mman.h>
#include "../system/mach_error.inc"

mach_port_t mach_task_self_ = 0x101;
#undef mach_task_self
mach_port_t mach_task_self(void) { return mach_task_self_; }
extern mach_port_t mine_host_arm64_mach_host_self(void);
extern kern_return_t mine_host_arm64_host_info(host_t,host_flavor_t,host_info_t,mach_msg_type_number_t *);
extern kern_return_t mine_host_arm64_host_page_size(host_t, vm_size_t *);
extern kern_return_t mine_host_arm64_host_statistics(host_t, host_flavor_t, host_info_t,
                                                    mach_msg_type_number_t *, unsigned);
mach_port_t mach_host_self(void) { return mine_host_arm64_mach_host_self(); }
kern_return_t host_info(host_t host, host_flavor_t flavor, host_info_t info, mach_msg_type_number_t *count) {
    return mine_host_arm64_host_info(host,flavor,info,count);
}
kern_return_t host_page_size(host_t host, vm_size_t *size) {
    return mine_host_arm64_host_page_size(host, size);
}
kern_return_t host_statistics(host_t host, host_flavor_t flavor, host_info_t info,
                              mach_msg_type_number_t *count) {
    return mine_host_arm64_host_statistics(host, flavor, info, count, 0);
}
kern_return_t host_statistics64(host_t host, host_flavor_t flavor, host_info64_t info,
                                mach_msg_type_number_t *count) {
    return mine_host_arm64_host_statistics(host, flavor, info, count, 1);
}
extern kern_return_t mine_host_arm64_processor_info(host_t, host_flavor_t, natural_t *,
                                                     processor_info_array_t *, mach_msg_type_number_t *);
kern_return_t host_processor_info(host_t host, host_flavor_t flavor, natural_t *count,
                                  processor_info_array_t *info, mach_msg_type_number_t *info_count) {
    return mine_host_arm64_processor_info(host, flavor, count, info, info_count);
}
vm_size_t vm_page_size = PAGE_SIZE, vm_page_mask = PAGE_MASK;
int vm_page_shift = PAGE_SHIFT;
vm_size_t vm_kernel_page_size = PAGE_SIZE, vm_kernel_page_mask = PAGE_MASK;
int vm_kernel_page_shift = PAGE_SHIFT;

extern kern_return_t mine_host_arm64_vm_allocate(task_t, vm_address_t *, vm_size_t, int);
extern kern_return_t mine_host_arm64_vm_deallocate(task_t, vm_address_t, vm_size_t);
extern kern_return_t mine_host_arm64_vm_protect(task_t, vm_address_t, vm_size_t, boolean_t, vm_prot_t);
extern kern_return_t mine_host_arm64_vm_remap(task_t, vm_address_t *, vm_size_t, vm_address_t, int,
    task_t, vm_address_t, boolean_t, vm_prot_t *, vm_prot_t *, vm_inherit_t);
extern mach_port_t mine_host_arm64_mach_thread_self(void);
extern kern_return_t mine_host_arm64_mach_port_deallocate(task_t, mach_port_t);
extern kern_return_t mine_host_arm64_mach_port_allocate(task_t, mach_port_right_t, mach_port_t *);
extern kern_return_t mine_host_arm64_mach_port_construct(task_t, const mach_port_options_t *,
                                                        mach_port_context_t, mach_port_t *);
extern kern_return_t mine_host_arm64_mach_port_insert_right(task_t, mach_port_t, mach_port_t, unsigned);
extern kern_return_t mine_host_arm64_mach_port_destroy(task_t, mach_port_t);
extern kern_return_t mine_host_arm64_mach_port_mod_refs(task_t, mach_port_t, mach_port_right_t, mach_port_delta_t);
extern kern_return_t mine_host_arm64_mach_port_type(task_t, mach_port_t, mach_port_type_t *);
extern kern_return_t mine_host_arm64_mach_port_get_refs(task_t, mach_port_t, mach_port_right_t, mach_port_urefs_t *);
extern mach_msg_return_t mine_host_arm64_mach_msg(mach_msg_header_t *, mach_msg_option_t,
    mach_msg_size_t, mach_msg_size_t, mach_port_t, mach_msg_timeout_t, mach_port_t);
extern kern_return_t mine_host_arm64_task_threads(task_t, thread_act_array_t *, mach_msg_type_number_t *);
extern kern_return_t mine_host_arm64_thread_get_state(thread_t, thread_state_flavor_t,
    thread_state_t, mach_msg_type_number_t *);
extern kern_return_t mine_host_arm64_thread_info(thread_act_t, thread_flavor_t,
    thread_info_t, mach_msg_type_number_t *);
extern kern_return_t mine_host_arm64_thread_policy_set(thread_act_t, thread_policy_flavor_t,
    thread_policy_t, mach_msg_type_number_t);
extern kern_return_t mine_host_arm64_thread_policy_get(thread_act_t, thread_policy_flavor_t,
    thread_policy_t, mach_msg_type_number_t *, boolean_t *);

extern void *mine_host_arm64_posix_map(void *, size_t, int, int, int, off_t);
extern int mine_host_arm64_posix_unmap(void *, size_t);
extern int mine_host_arm64_posix_protect(void *, size_t, int);
extern int mine_host_arm64_posix_sync(void *, size_t, int);
extern int mine_host_arm64_posix_advise(void *, size_t, int);
extern int mine_host_arm64_posix_lock(const void *, size_t, int);
void *mmap(void *hint, size_t size, int prot, int flags, int fd, off_t offset) {
    return mine_host_arm64_posix_map(hint, size, prot, flags, fd, offset);
}
int munmap(void *address, size_t size) { return mine_host_arm64_posix_unmap(address, size); }
int mprotect(void *address, size_t size, int prot) { return mine_host_arm64_posix_protect(address, size, prot); }
int msync_nocancel(void *,size_t,int) __asm("_msync$NOCANCEL");
int msync_nocancel(void *address,size_t size,int flags) {
    return mine_host_arm64_posix_sync(address,size,flags);
}
int msync(void *address,size_t size,int flags) {
    pthread_testcancel();
    const int result=msync_nocancel(address,size,flags);
    pthread_testcancel();
    return result;
}
int madvise(void *address, size_t size, int advice) {
    return mine_host_arm64_posix_advise(address, size, advice);
}
int mlock(const void *address, size_t size) {
    return mine_host_arm64_posix_lock(address, size, 1);
}
int munlock(const void *address, size_t size) {
    return mine_host_arm64_posix_lock(address, size, 0);
}
extern kern_return_t mine_host_arm64_mach_port_peek(task_t, mach_port_t, mach_msg_trailer_type_t,
    mach_port_seqno_t *, mach_msg_size_t *, mach_msg_id_t *, mach_msg_trailer_info_t, mach_msg_type_number_t *);
kern_return_t mach_port_peek(task_t task, mach_port_t port, mach_msg_trailer_type_t type,
    mach_port_seqno_t *seq, mach_msg_size_t *size, mach_msg_id_t *id,
    mach_msg_trailer_info_t trailer, mach_msg_type_number_t *count) {
    return mine_host_arm64_mach_port_peek(task, port, type, seq, size, id, trailer, count);
}

extern kern_return_t mine_host_arm64_make_memory_entry(task_t, memory_object_size_t *, memory_object_offset_t,
    vm_prot_t, mach_port_t *, mach_port_t);
extern kern_return_t mine_host_arm64_map_memory_entry(task_t, vm_address_t *, vm_size_t, vm_address_t, int,
    mach_port_t, memory_object_offset_t, boolean_t, vm_prot_t, vm_prot_t, vm_inherit_t);
kern_return_t mach_make_memory_entry_64(vm_map_t task, memory_object_size_t *size,
    memory_object_offset_t offset, vm_prot_t access, mach_port_t *handle, mach_port_t parent) {
    return mine_host_arm64_make_memory_entry(task, size, offset, access, handle, parent);
}
kern_return_t vm_map(vm_map_t task, vm_address_t *address, vm_size_t size, vm_address_t mask,
    int flags, mach_port_t handle, vm_offset_t offset, boolean_t copy, vm_prot_t current,
    vm_prot_t maximum, vm_inherit_t inheritance) {
    return mine_host_arm64_map_memory_entry(task, address, size, mask, flags, handle, offset, copy,
                                     current, maximum, inheritance);
}
kern_return_t mach_vm_map(vm_map_t task, mach_vm_address_t *address, mach_vm_size_t size,
    mach_vm_offset_t mask, int flags, mach_port_t handle, memory_object_offset_t offset,
    boolean_t copy, vm_prot_t current, vm_prot_t maximum, vm_inherit_t inheritance) {
    if (!address) return KERN_INVALID_ARGUMENT;
    vm_address_t at = flags & VM_FLAGS_ANYWHERE ? 0 : (vm_address_t)*address;
    kern_return_t result = vm_map(task, &at, size, mask, flags, handle, offset, copy, current, maximum, inheritance);
    if (result == KERN_SUCCESS) *address = at;
    return result;
}
kern_return_t vm_allocate(task_t task, vm_address_t *address, vm_size_t size, int flags) {
    return mine_host_arm64_vm_allocate(task, address, size, flags);
}
kern_return_t vm_deallocate(task_t task, vm_address_t address, vm_size_t size) {
    return mine_host_arm64_vm_deallocate(task, address, size);
}
kern_return_t vm_protect(task_t task, vm_address_t address, vm_size_t size, boolean_t max, vm_prot_t prot) {
    return mine_host_arm64_vm_protect(task, address, size, max, prot);
}
kern_return_t vm_remap(task_t task, vm_address_t *address, vm_size_t size, vm_address_t mask,
    int flags, task_t sourceTask, vm_address_t source, boolean_t copy, vm_prot_t *current,
    vm_prot_t *maximum, vm_inherit_t inheritance) {
    return mine_host_arm64_vm_remap(task, address, size, mask, flags, sourceTask, source,
                                   copy, current, maximum, inheritance);
}
kern_return_t mach_vm_allocate(task_t task, mach_vm_address_t *address, mach_vm_size_t size, int flags) {
    if (!address) return KERN_INVALID_ARGUMENT;
    vm_address_t value = flags & VM_FLAGS_ANYWHERE ? 0 : *address;
    kern_return_t result = vm_allocate(task, &value, size, flags);
    if (result == KERN_SUCCESS) *address = value;
    return result;
}
kern_return_t mach_vm_deallocate(task_t task, mach_vm_address_t address, mach_vm_size_t size) {
    return vm_deallocate(task, address, size);
}
kern_return_t mach_vm_protect(task_t task, mach_vm_address_t address, mach_vm_size_t size,
    boolean_t max, vm_prot_t prot) {
    return vm_protect(task, address, size, max, prot);
}
kern_return_t mach_vm_remap(task_t task, mach_vm_address_t *address, mach_vm_size_t size,
    mach_vm_address_t mask, int flags, task_t sourceTask, mach_vm_address_t source, boolean_t copy,
    vm_prot_t *current, vm_prot_t *maximum, vm_inherit_t inheritance) {
    if (!address) return KERN_INVALID_ARGUMENT;
    vm_address_t value = flags & VM_FLAGS_ANYWHERE ? 0 : *address;
    kern_return_t result = vm_remap(task, &value, size, mask, flags, sourceTask, source, copy,
                                   current, maximum, inheritance);
    if (result == KERN_SUCCESS) *address = value;
    return result;
}
mach_port_t mach_thread_self(void) { return mine_host_arm64_mach_thread_self(); }
kern_return_t mach_port_deallocate(task_t task, mach_port_t name) {
    return mine_host_arm64_mach_port_deallocate(task, name);
}
kern_return_t mach_port_allocate(task_t task, mach_port_right_t right, mach_port_t *name) {
    return mine_host_arm64_mach_port_allocate(task, right, name);
}
kern_return_t mach_port_construct(task_t task, mach_port_options_t *options,
                                  mach_port_context_t context, mach_port_t *name) {
    return mine_host_arm64_mach_port_construct(task, options, context, name);
}
kern_return_t mach_port_insert_right(task_t task, mach_port_t name, mach_port_t right, unsigned disposition) {
    return mine_host_arm64_mach_port_insert_right(task, name, right, disposition);
}
extern kern_return_t mine_host_arm64_mach_port_extract_right(task_t, mach_port_t, mach_msg_type_name_t,
                                                             mach_port_t *, mach_msg_type_name_t *);
kern_return_t mach_port_extract_right(task_t task, mach_port_t name, mach_msg_type_name_t disposition,
                                      mach_port_t *right, mach_msg_type_name_t *acquired) {
    return mine_host_arm64_mach_port_extract_right(task, name, disposition, right, acquired);
}
extern kern_return_t mine_host_arm64_mach_port_request_notification(task_t, mach_port_t, mach_msg_id_t,
                                                                    mach_port_mscount_t, mach_port_t,
                                                                    mach_msg_type_name_t, mach_port_t *);
kern_return_t mach_port_request_notification(task_t task, mach_port_name_t name, mach_msg_id_t id,
                                              mach_port_mscount_t sync, mach_port_t notify,
                                              mach_msg_type_name_t disposition, mach_port_t *previous) {
    return mine_host_arm64_mach_port_request_notification(task, name, id, sync, notify, disposition, previous);
}
kern_return_t mach_port_destroy(task_t task, mach_port_t name) {
    return mine_host_arm64_mach_port_destroy(task, name);
}
kern_return_t mach_port_mod_refs(task_t task, mach_port_t name, mach_port_right_t right, mach_port_delta_t delta) {
    return mine_host_arm64_mach_port_mod_refs(task, name, right, delta);
}
kern_return_t mach_port_type(task_t task, mach_port_t name, mach_port_type_t *type) {
    return mine_host_arm64_mach_port_type(task, name, type);
}
kern_return_t mach_port_get_refs(task_t task, mach_port_t name, mach_port_right_t right, mach_port_urefs_t *refs) {
    return mine_host_arm64_mach_port_get_refs(task, name, right, refs);
}
mach_msg_return_t mach_msg(mach_msg_header_t *header, mach_msg_option_t options, mach_msg_size_t send,
    mach_msg_size_t size, mach_port_t receive, mach_msg_timeout_t timeout, mach_port_t notify) {
    return mine_host_arm64_mach_msg(header, options, send, size, receive, timeout, notify);
}
#include "../system/mach_message.inc"
kern_return_t task_threads(task_t task, thread_act_array_t *threads, mach_msg_type_number_t *count) {
    return mine_host_arm64_task_threads(task, threads, count);
}
kern_return_t thread_get_state(thread_t thread, thread_state_flavor_t flavor, thread_state_t state,
    mach_msg_type_number_t *count) {
    return mine_host_arm64_thread_get_state(thread, flavor, state, count);
}
kern_return_t thread_info(thread_act_t thread, thread_flavor_t flavor, thread_info_t info,
    mach_msg_type_number_t *count) {
    return mine_host_arm64_thread_info(thread, flavor, info, count);
}
kern_return_t thread_policy_set(thread_act_t thread, thread_policy_flavor_t flavor,
    thread_policy_t policy, mach_msg_type_number_t count) {
    return mine_host_arm64_thread_policy_set(thread, flavor, policy, count);
}
kern_return_t thread_policy_get(thread_act_t thread, thread_policy_flavor_t flavor,
    thread_policy_t policy, mach_msg_type_number_t *count, boolean_t *get_default) {
    return mine_host_arm64_thread_policy_get(thread, flavor, policy, count, get_default);
}


extern kern_return_t mine_host_arm64_task_info(task_t, task_flavor_t, task_info_t, mach_msg_type_number_t *);
extern kern_return_t mine_host_arm64_vm_region_recurse(task_t, mach_vm_address_t *, mach_vm_size_t *,
    natural_t *, vm_region_recurse_info_t, mach_msg_type_number_t *);
extern kern_return_t mine_host_arm64_vm_read(vm_map_t, mach_vm_address_t, mach_vm_size_t,
    vm_offset_t *, mach_msg_type_number_t *);

kern_return_t task_info(task_t task, task_flavor_t flavor, task_info_t info, mach_msg_type_number_t *count) {
    return mine_host_arm64_task_info(task, flavor, info, count);
}
kern_return_t mach_vm_region_recurse(task_t task, mach_vm_address_t *address, mach_vm_size_t *size,
    natural_t *depth, vm_region_recurse_info_t info, mach_msg_type_number_t *count) {
    return mine_host_arm64_vm_region_recurse(task, address, size, depth, info, count);
}
extern kern_return_t mine_host_arm64_vm_region(task_t, mach_vm_address_t *, mach_vm_size_t *,
    vm_region_flavor_t, vm_region_info_t, mach_msg_type_number_t *, mach_port_t *);
kern_return_t mach_vm_region(task_t task, mach_vm_address_t *address, mach_vm_size_t *size,
    vm_region_flavor_t flavor, vm_region_info_t info, mach_msg_type_number_t *count,
    mach_port_t *object_name) {
    return mine_host_arm64_vm_region(task, address, size, flavor, info, count, object_name);
}
kern_return_t vm_region_64(task_t task, vm_address_t *address, vm_size_t *size,
    vm_region_flavor_t flavor, vm_region_info_t info, mach_msg_type_number_t *count,
    mach_port_t *object_name) {
    if (!address || !size) return KERN_INVALID_ARGUMENT;
    mach_vm_address_t position = *address;
    mach_vm_size_t length = 0;
    kern_return_t result = mach_vm_region(task, &position, &length, flavor, info, count, object_name);
    if (!result) { *address = (vm_address_t)position; *size = (vm_size_t)length; }
    return result;
}
kern_return_t proc_regionfilename(int pid, uint64_t address, void *buffer, uint32_t *length) {
    (void)pid; (void)address; (void)buffer;
    // Mine does not attach backing-file names to anonymous guest regions.
    if (length) *length = 0;
    return 2; /* KERN_INVALID_ADDRESS */
}
kern_return_t mach_vm_read(vm_map_t task, mach_vm_address_t address, mach_vm_size_t size,
    vm_offset_t *data, mach_msg_type_number_t *count) {
    return mine_host_arm64_vm_read(task, address, size, data, count);
}
