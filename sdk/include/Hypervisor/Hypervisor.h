/* SPDX-License-Identifier: MIT -- Hypervisor framework public C interface backed by Linux KVM. */
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef int32_t hv_return_t;
typedef uint64_t hv_vcpu_t;
typedef uint64_t hv_ipa_t;
typedef uint64_t hv_gpaddr_t;
typedef uint64_t hv_memory_flags_t;
typedef uint64_t hv_vm_options_t;

enum {
    HV_SUCCESS = 0,
    HV_ERROR = (int32_t)0xfae94001,
    HV_BUSY = (int32_t)0xfae94002,
    HV_BAD_ARGUMENT = (int32_t)0xfae94003,
    HV_NO_RESOURCES = (int32_t)0xfae94005,
    HV_NO_DEVICE = (int32_t)0xfae94006,
    HV_DENIED = (int32_t)0xfae94007,
    HV_UNSUPPORTED = (int32_t)0xfae9400f,
};

enum {
    HV_MEMORY_READ = 1ULL << 0,
    HV_MEMORY_WRITE = 1ULL << 1,
    HV_MEMORY_EXEC = 1ULL << 2,
};

typedef enum {
    HV_X86_RIP = 0, HV_X86_RFLAGS,
    HV_X86_RAX, HV_X86_RCX, HV_X86_RDX, HV_X86_RBX,
    HV_X86_RSI, HV_X86_RDI, HV_X86_RSP, HV_X86_RBP,
    HV_X86_R8, HV_X86_R9, HV_X86_R10, HV_X86_R11,
    HV_X86_R12, HV_X86_R13, HV_X86_R14, HV_X86_R15,
    HV_X86_CS, HV_X86_SS, HV_X86_DS, HV_X86_ES, HV_X86_FS, HV_X86_GS,
    HV_X86_CR0, HV_X86_CR2, HV_X86_CR3, HV_X86_CR4,
} hv_x86_reg_t;

enum {
    HV_EXIT_UNKNOWN = 0,
    HV_EXIT_IO = 2,
    HV_EXIT_HLT = 5,
    HV_EXIT_MMIO = 6,
    HV_EXIT_SHUTDOWN = 8,
};

hv_return_t hv_vm_create(hv_vm_options_t flags);
hv_return_t hv_vm_destroy(void);
hv_return_t hv_vm_map(void *uva, hv_gpaddr_t gpa, size_t size, hv_memory_flags_t flags);
hv_return_t hv_vm_unmap(hv_gpaddr_t gpa, size_t size);
hv_return_t hv_vm_protect(hv_gpaddr_t gpa, size_t size, hv_memory_flags_t flags);
hv_return_t hv_vcpu_create(hv_vcpu_t *vcpu, uint64_t flags);
hv_return_t hv_vcpu_destroy(hv_vcpu_t vcpu);
hv_return_t hv_vcpu_run(hv_vcpu_t vcpu);
hv_return_t hv_vcpu_read_register(hv_vcpu_t vcpu, hv_x86_reg_t reg, uint64_t *value);
hv_return_t hv_vcpu_write_register(hv_vcpu_t vcpu, hv_x86_reg_t reg, uint64_t value);
hv_return_t hv_vcpu_get_exit_reason(hv_vcpu_t vcpu, uint32_t *reason);
hv_return_t hv_capability(uint64_t capability, uint64_t *value);

#ifdef __cplusplus
}
#endif
