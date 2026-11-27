/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

extern long remap_text_page(void);
__asm__(".text\n.p2align 12\n.globl _remap_text_page\n_remap_text_page:\n"
        "movl $0x2000014, %eax\nsyscall\nretq\n"
        ".space 4096-(.-_remap_text_page), 0x90\n");
static const unsigned char getpid_code[] = {0xb8, 0x14, 0x00, 0x00, 0x02, 0x0f, 0x05, 0xc3};
typedef long (*Code)(void);
struct Caller {
    Code code;
    long expected;
    int stop;
};
static void *caller(void *argument) {
    struct Caller *call = argument;
    for (int i = 0; i < 100 || !__atomic_load_n(&call->stop, __ATOMIC_ACQUIRE); ++i)
        if (call->code() != call->expected)
            return (void *)1;
    return NULL;
}
static void *add_shared(void *argument) {
    unsigned *value = argument;
    for (unsigned i = 0; i < 1000; ++i)
        __atomic_fetch_add(value, 1, __ATOMIC_RELAXED);
    return NULL;
}
static int boundary(void) {
    vm_address_t memory;
    if (vm_allocate(mach_task_self(), &memory, 8192, VM_FLAGS_ANYWHERE))
        return 90;
    // The SYSCALL finishes exactly at a non-executable page boundary. The
    // supervisor must classify the instruction address, not its following RIP.
    static const unsigned char code[] = {0xb8, 0x04, 0x00, 0x00, 0x02, 0x0f, 0x05};
    memcpy((void *)(memory + 4096 - sizeof(code)), code, sizeof(code));
    if (vm_protect(mach_task_self(), memory, 4096, FALSE, VM_PROT_READ | VM_PROT_EXECUTE) ||
        vm_protect(mach_task_self(), memory + 4096, 4096, FALSE, VM_PROT_NONE))
        return 91;
    static const char message[] = "vm-remap:boundary\n";
    ((long (*)(int, const void *, unsigned long))(memory + 4096 - sizeof(code)))(
        1, message, sizeof(message) - 1);
    return 92; // Execution must fault after the translated write.
}
int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "syscall-boundary"))
        return boundary();
    if (argc > 1 && !strcmp(argv[1], "descriptors")) {
        // The harness starts this process with only descriptors 0, 1 and 2.
        int fd = open("/dev/null", O_RDONLY);
        if (fd != 3)
            return 93;
        vm_address_t memory, shared;
        vm_prot_t current, maximum;
        if (vm_allocate(mach_task_self(), &memory, 4096, VM_FLAGS_ANYWHERE) ||
            vm_remap(mach_task_self(), &shared, 4096, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                     memory, FALSE, &current, &maximum, VM_INHERIT_SHARE) ||
            fcntl(fd, F_GETFD) < 0 || close(fd))
            return 94;
        *(unsigned *)shared = 42;
        if (*(unsigned *)memory != 42 || vm_deallocate(mach_task_self(), memory, 4096) ||
            vm_deallocate(mach_task_self(), shared, 4096) || open("/dev/null", O_RDONLY) != 3 ||
            close(3))
            return 95;
        puts("vm-remap:descriptors");
        return 0;
    }
    errno = 67;
    vm_address_t source, alias = 0, clone = 0, clone_alias = 0;
    vm_prot_t current = 0, maximum = 0;
    if (vm_allocate(mach_task_self(), &source, 12288, VM_FLAGS_ANYWHERE))
        return 10;
    vm_address_t middle = source + 4096;
    if (vm_allocate(mach_task_self(), &middle, 4096, VM_FLAGS_OVERWRITE))
        return 11;
    unsigned *data = (unsigned *)source;
    data[0] = 11;
    data[1024] = 22;
    data[2048] = 33;
    if (vm_protect(mach_task_self(), middle, 4096, FALSE, VM_PROT_READ) ||
        vm_remap(mach_task_self(), &alias, 12288, 0, VM_FLAGS_ANYWHERE, mach_task_self(), source,
                 FALSE, &current, &maximum, VM_INHERIT_SHARE) ||
        current != VM_PROT_READ || maximum != VM_PROT_ALL ||
        vm_remap(mach_task_self(), &clone, 12288, 0, VM_FLAGS_ANYWHERE, mach_task_self(), source,
                 TRUE, &current, &maximum, VM_INHERIT_COPY) ||
        current != VM_PROT_READ || maximum != VM_PROT_ALL)
        return 12;
    unsigned *shared = (unsigned *)alias, *copied = (unsigned *)clone;
    shared[0] = 111;
    data[2048] = 333;
    if (data[0] != 111 || shared[2048] != 333 || copied[0] != 11 || copied[2048] != 33 ||
        copied[1024] != 22 ||
        vm_protect(mach_task_self(), alias + 4096, 4096, FALSE, VM_PROT_DEFAULT))
        return 13;
    shared[1024] = 222; // Alias permissions are independent; storage remains shared.
    copied[2048] = 444;
    if (data[1024] != 222 || data[2048] != 333 || copied[1024] != 22 ||
        vm_remap(mach_task_self(), &clone_alias, 12288, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                 clone, FALSE, &current, &maximum, VM_INHERIT_NONE))
        return 14;
    ((unsigned *)clone_alias)[0] = 555;
    if (copied[0] != 555 || data[0] != 111)
        return 15;
    pthread_t increments[2];
    data[0] = 0;
    if (pthread_create(increments, NULL, add_shared, data) ||
        pthread_create(increments + 1, NULL, add_shared, shared))
        return 16;
    for (int i = 0; i < 2; ++i) {
        void *result;
        if (pthread_join(increments[i], &result) || result)
            return 17;
    }
    if (data[0] != 2000 || shared[0] != 2000 || vm_deallocate(mach_task_self(), source, 12288) ||
        shared[2048] != 333 || vm_deallocate(mach_task_self(), clone, 12288) ||
        ((unsigned *)clone_alias)[2048] != 444 ||
        vm_protect(mach_task_self(), clone_alias, 4096, TRUE, VM_PROT_READ) ||
        vm_protect(mach_task_self(), clone_alias, 4096, FALSE, VM_PROT_WRITE) !=
            KERN_PROTECTION_FAILURE)
        return 18;
    if (vm_deallocate(mach_task_self(), alias, 12288) ||
        vm_deallocate(mach_task_self(), clone_alias, 12288))
        return 19;

    if (vm_allocate(mach_task_self(), &source, 8192, VM_FLAGS_ANYWHERE) ||
        vm_allocate(mach_task_self(), &alias, 8192, VM_FLAGS_ANYWHERE))
        return 20;
    ((unsigned char *)source)[4095] = 0x7b;
    ((unsigned char *)source)[4096] = 0x7c;
    ((unsigned char *)alias)[4096] = 0x55;
    vm_address_t fixed = alias;
    if (vm_remap(mach_task_self(), &fixed, 2, 0, VM_FLAGS_OVERWRITE, mach_task_self(),
                 source + 4095, FALSE, &current, &maximum, VM_INHERIT_COPY) ||
        fixed != alias || ((unsigned char *)alias)[4095] != 0x7b ||
        ((unsigned char *)alias)[4096] != 0x55)
        return 21; // Legacy rounding deliberately covers only the first page.
    if (vm_remap(mach_task_self(), &fixed, 2, 0, VM_FLAGS_OVERWRITE | VM_FLAGS_RETURN_DATA_ADDR,
                 mach_task_self(), source + 4095, FALSE, &current, &maximum, VM_INHERIT_COPY) ||
        fixed != alias + 4095 || ((unsigned char *)fixed)[0] != 0x7b ||
        ((unsigned char *)fixed)[1] != 0x7c)
        return 22;
    mach_vm_address_t aligned;
    if (mach_vm_remap(mach_task_self(), &aligned, 2, 0xffff,
                      VM_FLAGS_ANYWHERE | VM_FLAGS_RETURN_DATA_ADDR, mach_task_self(),
                      source + 4095, TRUE, &current, &maximum, VM_INHERIT_COPY) ||
        (aligned & 0xffff) != 4095 || ((unsigned char *)(uintptr_t)aligned)[1] != 0x7c ||
        mach_vm_deallocate(mach_task_self(), aligned, 2))
        return 23;
    fixed = alias;
    if (vm_remap(mach_task_self(), &fixed, 4096, 0, VM_FLAGS_FIXED, mach_task_self(), source, FALSE,
                 &current, &maximum, VM_INHERIT_COPY) != KERN_NO_SPACE ||
        fixed != alias || ((unsigned char *)alias)[4096] != 0x7c ||
        vm_remap(mach_task_self(), &fixed, 0, 0, VM_FLAGS_ANYWHERE, mach_task_self(), source, FALSE,
                 &current, &maximum, VM_INHERIT_COPY) != KERN_INVALID_ARGUMENT ||
        vm_remap(mach_task_self(), &fixed, 4096, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                 (vm_address_t)&current, FALSE, &current, &maximum,
                 VM_INHERIT_COPY) != KERN_NOT_SUPPORTED)
        return 24;
    if (vm_deallocate(mach_task_self(), source, 8192) ||
        vm_deallocate(mach_task_self(), alias, 8192))
        return 25;

    if (vm_allocate(mach_task_self(), &source, 12288, VM_FLAGS_ANYWHERE))
        return 26;
    // Distinct array indices now name the same physical bytes. Force actual
    // loads/stores instead of allowing C's ordinary non-overlap assumptions.
    volatile unsigned *overlapping = (volatile unsigned *)source;
    overlapping[0] = 7;
    overlapping[1024] = 8;
    overlapping[2048] = 9;
    fixed = source + 4096;
    if (vm_remap(mach_task_self(), &fixed, 8192, 0, VM_FLAGS_OVERWRITE, mach_task_self(), source,
                 FALSE, &current, &maximum, VM_INHERIT_SHARE) ||
        overlapping[1024] != 7 || overlapping[2048] != 8)
        return 27;
    overlapping[0] = 71;
    if (overlapping[1024] != 71)
        return 28;
    fixed = source;
    if (vm_remap(mach_task_self(), &fixed, 4096, 0, VM_FLAGS_OVERWRITE, mach_task_self(), source,
                 TRUE, &current, &maximum, VM_INHERIT_COPY))
        return 29;
    overlapping[0] = 72;
    if (overlapping[1024] != 71 || overlapping[2048] != 8 ||
        vm_deallocate(mach_task_self(), source, 12288))
        return 41;

    long expected_pid = remap_text_page();
    if (expected_pid <= 0 || ((uintptr_t)remap_text_page & 4095) ||
        vm_allocate(mach_task_self(), &alias, 8192, VM_FLAGS_ANYWHERE))
        return 30;
    *(unsigned *)alias = 0x12345678;
    fixed = alias + 4096;
    if (vm_remap(mach_task_self(), &fixed, 4096, 0, VM_FLAGS_OVERWRITE, mach_task_self(),
                 (vm_address_t)remap_text_page, TRUE, &current, &maximum, VM_INHERIT_SHARE) ||
        fixed != alias + 4096 || current != (VM_PROT_READ | VM_PROT_EXECUTE) ||
        (maximum & current) != current || ((Code)fixed)() != expected_pid ||
        *(unsigned *)alias != 0x12345678)
        return 31;
    if (argc > 1 && !strcmp(argv[1], "write-readonly"))
        *(volatile unsigned char *)fixed = 0x90;
    if (argc > 1 && !strcmp(argv[1], "execute-disabled")) {
        if (vm_protect(mach_task_self(), fixed, 4096, FALSE, VM_PROT_READ))
            return 32;
        ((Code)fixed)();
    }
    if (vm_deallocate(mach_task_self(), alias, 8192) ||
        vm_allocate(mach_task_self(), &alias, 12288, VM_FLAGS_ANYWHERE))
        return 33;
    for (int i = 0; i < 3; ++i)
        memcpy((void *)(alias + 4096 * i), getpid_code, sizeof(getpid_code));
    if (vm_protect(mach_task_self(), alias, 12288, FALSE, VM_PROT_READ | VM_PROT_EXECUTE))
        return 34;
    struct Caller calls[2] = {{(Code)alias, expected_pid, 0},
                              {(Code)(alias + 8192), expected_pid, 0}};
    pthread_t callers[2];
    for (int i = 0; i < 2; ++i)
        if (pthread_create(callers + i, NULL, caller, calls + i))
            return 35;
    for (int i = 0; i < 32; ++i) {
        middle = alias + 4096;
        if (vm_protect(mach_task_self(), middle, 4096, FALSE, VM_PROT_READ))
            return 36;
        if (i % 8 == 0) {
            if (vm_deallocate(mach_task_self(), middle, 4096) ||
                vm_allocate(mach_task_self(), &middle, 4096, VM_FLAGS_FIXED))
                return 37;
            memcpy((void *)middle, getpid_code, sizeof(getpid_code));
        }
        if (vm_protect(mach_task_self(), middle, 4096, FALSE, VM_PROT_READ | VM_PROT_EXECUTE))
            return 38;
    }
    for (int i = 0; i < 2; ++i)
        __atomic_store_n(&calls[i].stop, 1, __ATOMIC_RELEASE);
    for (int i = 0; i < 2; ++i) {
        void *result;
        if (pthread_join(callers[i], &result) || result)
            return 39;
    }
    if (vm_deallocate(mach_task_self(), alias, 12288) || errno != 67)
        return 40;
    unsigned char *jit = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (jit == MAP_FAILED)
        return 41;
    memcpy(jit, getpid_code, sizeof(getpid_code));
    if (mprotect(jit, sizeof(getpid_code), PROT_READ | PROT_EXEC) ||
        ((Code)jit)() != expected_pid || errno != 67 ||
        mprotect(jit, 4096, PROT_READ | PROT_WRITE))
        return 42;
    jit[0] = getpid_code[0];
    if (mprotect(jit + 1, 1, PROT_READ) != -1 || errno != EINVAL ||
        vm_protect(mach_task_self(), (vm_address_t)jit, 4096, TRUE, VM_PROT_READ) ||
        mprotect(jit, 4096, PROT_WRITE) != -1 || errno != EACCES ||
        munmap(jit, 4096) || mprotect(jit, 4096, PROT_READ) != -1 || errno != ENOMEM)
        return 43;
    puts("vm-remap:shared-alias copy-isolation permissions offsets executable-text "
         "concurrent-syscalls");
    return 0;
}
