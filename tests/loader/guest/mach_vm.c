/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

static void *allocate_worker(void *unused) {
    (void)unused;
    errno = 71;
    for (int i = 0; i < 32; ++i) {
        mach_vm_address_t address; // ANYWHERE must not read this input.
        if (mach_vm_allocate(mach_task_self(), &address, 8193, VM_FLAGS_ANYWHERE))
            return (void *)1;
        volatile char *data = (volatile char *)(uintptr_t)address;
        if (data[0] || data[8192])
            return (void *)2;
        data[0] = 42;
        data[8192] = 31;
        if (mach_vm_deallocate(mach_task_self(), address, 8193) || errno != 71)
            return (void *)3;
    }
    return NULL;
}
int main(int argc, char **argv) {
    (void)argv;
    errno = 67;
    vm_address_t address;
    if (vm_page_size != 4096 || vm_page_mask != 4095 || vm_page_shift != 12 ||
        vm_allocate(mach_task_self(), &address, 0, VM_FLAGS_ANYWHERE) || address)
        return 10;
    address = 0x1234;
    // Flag value 2 is VM_FLAGS_PURGABLE, which the allocator now supports.
    if (vm_allocate(mach_task_self(), &address, 1, 4) != KERN_INVALID_ARGUMENT ||
        address != 0x1234 || vm_allocate(MACH_PORT_NULL, &address, 1, 1) != KERN_INVALID_ARGUMENT ||
        vm_allocate(mach_task_self(), &address, ~(vm_size_t)0, 1) != KERN_INVALID_ARGUMENT ||
        vm_deallocate(mach_task_self(), ~(vm_address_t)0 - 8, 16) != KERN_INVALID_ARGUMENT ||
        vm_deallocate(mach_task_self(), ~(vm_address_t)0, 0))
        return 11;
    if (vm_allocate(mach_task_self(), &address, 12287,
                    VM_FLAGS_ANYWHERE | VM_MAKE_TAG(VM_MEMORY_FOUNDATION)) ||
        (address & 4095))
        return 12;
    unsigned char *data = (unsigned char *)address;
    for (int i = 0; i < 12288; ++i)
        if (data[i])
            return 13;
    memset(data, 0x5a, 12288);
    vm_address_t fixed = address + 7;
    if (vm_allocate(mach_task_self(), &fixed, 1, VM_FLAGS_FIXED) != KERN_NO_SPACE ||
        fixed != address + 7 || data[0] != 0x5a)
        return 14;
    fixed = address + 4096 + 123;
    if (vm_allocate(mach_task_self(), &fixed, 1, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE) ||
        fixed != address + 4096 || data[4096] || data[8191] || data[4095] != 0x5a ||
        data[8192] != 0x5a)
        return 15;
    data[4096] = 42;
    if (vm_deallocate(mach_task_self(), address + 4097, 1))
        return 16;
    fixed = address + 4096;
    if (vm_allocate(mach_task_self(), &fixed, 4096, VM_FLAGS_FIXED) || fixed != address + 4096 ||
        data[4096] || data[4095] != 0x5a || data[8192] != 0x5a)
        return 17;
    if (vm_deallocate(mach_task_self(), address, 12288))
        return 18;
    if (argc > 1)
        return *(volatile unsigned char *)address; // Must fault after native unmapping.
    if (vm_deallocate(mach_task_self(), address, 1) != KERN_NOT_SUPPORTED ||
        vm_deallocate(mach_task_self(), (vm_address_t)&fixed, 1) != KERN_NOT_SUPPORTED)
        return 19;
    fixed = (vm_address_t)&address;
    kern_return_t foreign = vm_allocate(mach_task_self(), &fixed, 1, VM_FLAGS_OVERWRITE);
    // A guest VA arena rejects a foreign address before searching owned maps.
    if ((foreign != KERN_NOT_SUPPORTED && foreign != KERN_NO_SPACE) ||
        fixed != (vm_address_t)&address ||
        errno != 67)
        return 20;
    pthread_t workers[4];
    for (int i = 0; i < 4; ++i)
        if (pthread_create(workers + i, NULL, allocate_worker, NULL))
            return 21;
    for (int i = 0; i < 4; ++i) {
        void *result;
        if (pthread_join(workers[i], &result) || result)
            return 22;
    }
    puts("mach-vm:zero-fill fixed-collision overwrite partial-release concurrency boundaries");
    return 0;
}
