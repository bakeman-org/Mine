/* SPDX-License-Identifier: MIT */
#include <Block.h>
#include <Block_private.h>
#include <dlfcn.h>
#include <mach-o/dyld_priv.h>
#include <mach-o/getsect.h>
#include <mach/mach.h>
#include <mach/vm_param.h>
#include <stdint.h>
#include <stdio.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "block-trampolines:%d\n", __LINE__);                                   \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
typedef long (^NormalBlock)(void *, long, long, long, long, long, long, double, double, double,
                            double, double, double, double, double, double, double);
typedef long (*NormalIMP)(void *, void *, long, long, long, long, long, long, double, double,
                          double, double, double, double, double, double, double, double);
struct Large {
    long words[4];
};
typedef struct Large (^LargeBlock)(void *, long, long, long, long, long, double);
typedef struct Large (*LargeIMP)(void *, void *, long, long, long, long, long, double);
static NormalBlock normal_block(long capture) {
    return Block_copy(^(void *receiver, long a, long b, long c, long d, long e, long f, double x0,
                        double x1, double x2, double x3, double x4, double x5, double x6, double x7,
                        double x8, double x9) {
      return capture + *(long *)receiver + a + b + c + d + e + f +
             (long)(x0 + x1 + x2 + x3 + x4 + x5 + x6 + x7 + x8 + x9);
    });
}
static long call_normal(uintptr_t entry, long *receiver) {
    return ((NormalIMP)entry)(receiver, (void *)0x1234, 1, 2, 3, 4, 5, 6, .5, 1.5, 2.5, 3.5, 4.5,
                              5.5, 6.5, 7.5, 8.5, 9.5);
}
static vm_address_t copy_group(uintptr_t source, size_t size) {
    vm_address_t data = 0;
    if (vm_allocate(mach_task_self(), &data, PAGE_MAX_SIZE + size, VM_FLAGS_ANYWHERE))
        return 0;
    vm_address_t text = data + PAGE_MAX_SIZE;
    vm_prot_t current, maximum;
    if (vm_remap(mach_task_self(), &text, size, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE,
                 mach_task_self(), source, 1, &current, &maximum, VM_INHERIT_SHARE) ||
        current != (VM_PROT_READ | VM_PROT_EXECUTE) ||
        maximum != (VM_PROT_READ | VM_PROT_EXECUTE)) {
        vm_deallocate(mach_task_self(), data, PAGE_MAX_SIZE + size);
        return 0;
    }
    return data;
}
int main(void) {
    void *handle = dlopen("/usr/lib/libobjc-trampolines.dylib", RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
    CHECK(handle);
    uintptr_t impl = (uintptr_t)dlsym(handle, "_objc_blockTrampolineImpl");
    uintptr_t start = (uintptr_t)dlsym(handle, "_objc_blockTrampolineStart");
    uintptr_t last = (uintptr_t)dlsym(handle, "_objc_blockTrampolineLast");
    uintptr_t stret_impl = (uintptr_t)dlsym(handle, "_objc_blockTrampolineImpl_stret");
    uintptr_t stret_start = (uintptr_t)dlsym(handle, "_objc_blockTrampolineStart_stret");
    uintptr_t stret_last = (uintptr_t)dlsym(handle, "_objc_blockTrampolineLast_stret");
    CHECK(impl && start && last && stret_impl && stret_start && stret_last);
    CHECK(!dlsym(RTLD_DEFAULT, "_objc_blockTrampolineImpl") && dlerror());
    CHECK(!dlsym(handle, "malloc") && dlerror());
    const struct mach_header_64 *header =
        (const void *)dyld_image_header_containing_address((void *)impl);
    unsigned long text_size = 0;
    uintptr_t text = (uintptr_t)getsegmentdata(header, "__TEXT", &text_size);
    CHECK(text && impl == text + PAGE_MAX_SIZE && !(impl & PAGE_MASK));
    CHECK(stret_impl == impl + PAGE_MAX_SIZE && start - impl == stret_start - stret_impl);
    CHECK(start - impl == 32 && last + 8 == impl + PAGE_MAX_SIZE);
    CHECK(stret_last + 8 == stret_impl + PAGE_MAX_SIZE && stret_last + 8 < text + text_size);
    CHECK(_dyld_is_memory_immutable((void *)impl, PAGE_MAX_SIZE));
    vm_address_t first = copy_group(text, text_size), second = copy_group(text, text_size);
    CHECK(first && second && first != second);
    CHECK(!dyld_image_header_containing_address((void *)(first + PAGE_MAX_SIZE)));
    CHECK(!_dyld_is_memory_immutable((void *)(first + PAGE_MAX_SIZE), 1));
    CHECK(vm_protect(mach_task_self(), first + PAGE_MAX_SIZE, text_size, 0,
                     VM_PROT_READ | VM_PROT_WRITE) == KERN_PROTECTION_FAILURE);
    NormalBlock one = normal_block(7), two = normal_block(13);
    CHECK(one && two && !_Block_use_stret((void *)one));
    uintptr_t slot = start - impl, final_slot = last - impl;
    *(NormalBlock *)(first + slot) = one;
    *(NormalBlock *)(first + final_slot) = one;
    *(NormalBlock *)(second + slot) = two;
    long receiver = 10;
    CHECK(call_normal(first + PAGE_MAX_SIZE + start - text, &receiver) == 88);
    CHECK(call_normal(first + PAGE_MAX_SIZE + last - text, &receiver) == 88);
    CHECK(call_normal(second + PAGE_MAX_SIZE + start - text, &receiver) == 94);
    long captured = 7;
    LargeBlock large =
        Block_copy(^(void *object, long a, long b, long c, long d, long e, double f) {
          return (struct Large){{*(long *)object + captured, a + b + c + d + e + captured,
                                 (long)f + captured, e * 100 + d}};
        });
    CHECK(large && _Block_use_stret((void *)large));
    *(LargeBlock *)(first + slot + 8) = large;
    LargeIMP big = (LargeIMP)(first + PAGE_MAX_SIZE + stret_start - text + 8);
    struct Large result = big(&receiver, (void *)0x5678, 1, 2, 3, 4, 5, 6.5);
    CHECK(result.words[0] == 17 && result.words[1] == 22 && result.words[2] == 13 &&
          result.words[3] == 504);
    CHECK(!dlclose(handle));
    CHECK(call_normal(second + PAGE_MAX_SIZE + start - text, &receiver) == 94);
    Block_release(one);
    Block_release(two);
    Block_release(large);
    CHECK(!vm_deallocate(mach_task_self(), first, PAGE_MAX_SIZE + text_size));
    CHECK(!vm_deallocate(mach_task_self(), second, PAGE_MAX_SIZE + text_size));
    puts(
        "block-trampolines:upstream-assembly remapped-text independent-data registers stack stret");
    return 0;
}
