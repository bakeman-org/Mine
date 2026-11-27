/* SPDX-License-Identifier: MIT -- Hypervisor guest wrapper forwarding to Linux KVM host bridge. */
#include <Hypervisor/Hypervisor.h>

extern hv_return_t mine_host_hv_vm_create(hv_vm_options_t flags);
extern hv_return_t mine_host_hv_vm_destroy(void);
extern hv_return_t mine_host_hv_vm_map(void *uva, hv_gpaddr_t gpa, size_t size, hv_memory_flags_t flags);
extern hv_return_t mine_host_hv_vm_unmap(hv_gpaddr_t gpa, size_t size);
extern hv_return_t mine_host_hv_vm_protect(hv_gpaddr_t gpa, size_t size, hv_memory_flags_t flags);
extern hv_return_t mine_host_hv_vcpu_create(hv_vcpu_t *vcpu, uint64_t flags);
extern hv_return_t mine_host_hv_vcpu_destroy(hv_vcpu_t vcpu);
extern hv_return_t mine_host_hv_vcpu_run(hv_vcpu_t vcpu);
extern hv_return_t mine_host_hv_vcpu_read_register(hv_vcpu_t vcpu, uint32_t reg, uint64_t *value);
extern hv_return_t mine_host_hv_vcpu_write_register(hv_vcpu_t vcpu, uint32_t reg, uint64_t value);
extern hv_return_t mine_host_hv_vcpu_get_exit_reason(hv_vcpu_t vcpu, uint32_t *reason);
extern hv_return_t mine_host_hv_capability(uint64_t capability, uint64_t *value);

hv_return_t hv_vm_create(hv_vm_options_t flags) { return mine_host_hv_vm_create(flags); }
hv_return_t hv_vm_destroy(void) { return mine_host_hv_vm_destroy(); }
hv_return_t hv_vm_map(void *uva, hv_gpaddr_t gpa, size_t size, hv_memory_flags_t flags) {
    return mine_host_hv_vm_map(uva, gpa, size, flags);
}
hv_return_t hv_vm_unmap(hv_gpaddr_t gpa, size_t size) { return mine_host_hv_vm_unmap(gpa, size); }
hv_return_t hv_vm_protect(hv_gpaddr_t gpa, size_t size, hv_memory_flags_t flags) {
    return mine_host_hv_vm_protect(gpa, size, flags);
}
hv_return_t hv_vcpu_create(hv_vcpu_t *vcpu, uint64_t flags) { return mine_host_hv_vcpu_create(vcpu, flags); }
hv_return_t hv_vcpu_destroy(hv_vcpu_t vcpu) { return mine_host_hv_vcpu_destroy(vcpu); }
hv_return_t hv_vcpu_run(hv_vcpu_t vcpu) { return mine_host_hv_vcpu_run(vcpu); }
hv_return_t hv_vcpu_read_register(hv_vcpu_t vcpu, hv_x86_reg_t reg, uint64_t *value) {
    return mine_host_hv_vcpu_read_register(vcpu, (uint32_t)reg, value);
}
hv_return_t hv_vcpu_write_register(hv_vcpu_t vcpu, hv_x86_reg_t reg, uint64_t value) {
    return mine_host_hv_vcpu_write_register(vcpu, (uint32_t)reg, value);
}
hv_return_t hv_vcpu_get_exit_reason(hv_vcpu_t vcpu, uint32_t *reason) {
    return mine_host_hv_vcpu_get_exit_reason(vcpu, reason);
}
hv_return_t hv_capability(uint64_t capability, uint64_t *value) {
    return mine_host_hv_capability(capability, value);
}
