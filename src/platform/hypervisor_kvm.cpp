// SPDX-License-Identifier: MIT -- Linux /dev/kvm backend for macOS Hypervisor.framework.
#include "../../sdk/include/Hypervisor/Hypervisor.h"
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <linux/kvm.h>
#include <mutex>
#include <string>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>
#include <unordered_map>
#include <vector>

namespace mine {
namespace {
struct Slot {
    uint32_t id = 0;
    uint64_t gpa = 0;
    uint64_t uva = 0;
    uint64_t size = 0;
    uint64_t flags = 0;
    bool active = false;
};

struct Vcpu {
    int fd = -1;
    struct kvm_run *run = nullptr;
    size_t runSize = 0;
    uint32_t lastExitReason = 0;
};

struct KvmState {
    std::mutex mutex;
    int kvmFd = -1;
    int vmFd = -1;
    size_t vcpuMmapSize = 0;
    uint32_t nextSlot = 0;
    uint64_t nextVcpu = 1;
    std::vector<Slot> slots;
    std::unordered_map<uint64_t, Vcpu> vcpus;

    void destroyLocked() {
        for (auto &[id, v] : vcpus) {
            if (v.run && v.run != MAP_FAILED) ::munmap(v.run, v.runSize);
            if (v.fd >= 0) ::close(v.fd);
        }
        vcpus.clear();
        slots.clear();
        nextSlot = 0;
        if (vmFd >= 0) { ::close(vmFd); vmFd = -1; }
        if (kvmFd >= 0) { ::close(kvmFd); kvmFd = -1; }
    }
    ~KvmState() { destroyLocked(); }
};

KvmState &state() {
    static KvmState s;
    return s;
}

hv_return_t errnoToHv(int e) {
    if (e == EACCES || e == EPERM) return HV_DENIED;
    if (e == ENOENT || e == ENODEV) return HV_NO_DEVICE;
    if (e == ENOMEM || e == EMFILE) return HV_NO_RESOURCES;
    if (e == EINVAL) return HV_BAD_ARGUMENT;
    if (e == EBUSY) return HV_BUSY;
    return HV_ERROR;
}

hv_return_t applySlotLocked(KvmState &s, const Slot &slot, bool remove) {
    struct kvm_userspace_memory_region region{};
    region.slot = slot.id;
    region.flags = (!remove && !(slot.flags & HV_MEMORY_WRITE)) ? KVM_MEM_READONLY : 0;
    region.guest_phys_addr = slot.gpa;
    region.memory_size = remove ? 0 : slot.size;
    region.userspace_addr = slot.uva;
    if (::ioctl(s.vmFd, KVM_SET_USER_MEMORY_REGION, &region) < 0)
        return errnoToHv(errno);
    return HV_SUCCESS;
}

extern "C" {

hv_return_t mine_host_hv_vm_create(hv_vm_options_t flags) {
    (void)flags;
    auto &s = state();
    std::lock_guard lock(s.mutex);
    if (s.vmFd >= 0) return HV_BUSY;
    int kvm = ::open("/dev/kvm", O_RDWR | O_CLOEXEC);
    if (kvm < 0) return errnoToHv(errno);
    int api = ::ioctl(kvm, KVM_GET_API_VERSION, 0);
    if (api != 12) { ::close(kvm); return HV_UNSUPPORTED; }
    int vm = ::ioctl(kvm, KVM_CREATE_VM, 0);
    if (vm < 0) { int e = errno; ::close(kvm); return errnoToHv(e); }
    int mmapSize = ::ioctl(kvm, KVM_GET_VCPU_MMAP_SIZE, 0);
    if (mmapSize <= 0) { int e = errno; ::close(vm); ::close(kvm); return errnoToHv(e); }
    s.kvmFd = kvm;
    s.vmFd = vm;
    s.vcpuMmapSize = size_t(mmapSize);
    return HV_SUCCESS;
}

hv_return_t mine_host_hv_vm_destroy(void) {
    auto &s = state();
    std::lock_guard lock(s.mutex);
    if (s.vmFd < 0) return HV_BAD_ARGUMENT;
    s.destroyLocked();
    return HV_SUCCESS;
}

hv_return_t mine_host_hv_vm_map(void *uva, hv_gpaddr_t gpa, size_t size, hv_memory_flags_t flags) {
    if (!uva || !size || (size & 0xfff) || (gpa & 0xfff) || (reinterpret_cast<uintptr_t>(uva) & 0xfff))
        return HV_BAD_ARGUMENT;
    auto &s = state();
    std::lock_guard lock(s.mutex);
    if (s.vmFd < 0) return HV_BAD_ARGUMENT;
    for (const auto &slot : s.slots) {
        if (slot.active && gpa < slot.gpa + slot.size && slot.gpa < gpa + size)
            return HV_BAD_ARGUMENT;
    }
    Slot slot{s.nextSlot++, gpa, reinterpret_cast<uint64_t>(uva), size, flags, true};
    hv_return_t rc = applySlotLocked(s, slot, false);
    if (rc != HV_SUCCESS) return rc;
    s.slots.push_back(slot);
    return HV_SUCCESS;
}

hv_return_t mine_host_hv_vm_unmap(hv_gpaddr_t gpa, size_t size) {
    if (!size || (size & 0xfff) || (gpa & 0xfff)) return HV_BAD_ARGUMENT;
    auto &s = state();
    std::lock_guard lock(s.mutex);
    if (s.vmFd < 0) return HV_BAD_ARGUMENT;
    for (auto &slot : s.slots) {
        if (slot.active && slot.gpa == gpa && slot.size == size) {
            hv_return_t rc = applySlotLocked(s, slot, true);
            if (rc != HV_SUCCESS) return rc;
            slot.active = false;
            return HV_SUCCESS;
        }
    }
    return HV_BAD_ARGUMENT;
}

hv_return_t mine_host_hv_vm_protect(hv_gpaddr_t gpa, size_t size, hv_memory_flags_t flags) {
    if (!size || (size & 0xfff) || (gpa & 0xfff)) return HV_BAD_ARGUMENT;
    auto &s = state();
    std::lock_guard lock(s.mutex);
    if (s.vmFd < 0) return HV_BAD_ARGUMENT;
    for (auto &slot : s.slots) {
        if (slot.active && slot.gpa == gpa && slot.size == size) {
            Slot updated = slot;
            updated.flags = flags;
            hv_return_t rc = applySlotLocked(s, updated, false);
            if (rc != HV_SUCCESS) return rc;
            slot.flags = flags;
            return HV_SUCCESS;
        }
    }
    return HV_BAD_ARGUMENT;
}

hv_return_t mine_host_hv_vcpu_create(hv_vcpu_t *vcpu, uint64_t flags) {
    (void)flags;
    if (!vcpu) return HV_BAD_ARGUMENT;
    *vcpu = 0;
    auto &s = state();
    std::lock_guard lock(s.mutex);
    if (s.vmFd < 0) return HV_BAD_ARGUMENT;
    uint64_t id = s.nextVcpu++;
    int fd = ::ioctl(s.vmFd, KVM_CREATE_VCPU, static_cast<unsigned long>(id - 1));
    if (fd < 0) return errnoToHv(errno);
    void *mapped = ::mmap(nullptr, s.vcpuMmapSize, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (mapped == MAP_FAILED) {
        int e = errno;
        ::close(fd);
        return errnoToHv(e);
    }
    s.vcpus.emplace(id, Vcpu{fd, static_cast<struct kvm_run *>(mapped), s.vcpuMmapSize, 0});
    *vcpu = id;
    return HV_SUCCESS;
}

hv_return_t mine_host_hv_vcpu_destroy(hv_vcpu_t vcpu) {
    auto &s = state();
    std::lock_guard lock(s.mutex);
    auto it = s.vcpus.find(vcpu);
    if (it == s.vcpus.end()) return HV_BAD_ARGUMENT;
    if (it->second.run && it->second.run != MAP_FAILED)
        ::munmap(it->second.run, it->second.runSize);
    if (it->second.fd >= 0) ::close(it->second.fd);
    s.vcpus.erase(it);
    return HV_SUCCESS;
}

hv_return_t mine_host_hv_vcpu_run(hv_vcpu_t vcpu) {
    int fd = -1;
    struct kvm_run *run = nullptr;
    {
        auto &s = state();
        std::lock_guard lock(s.mutex);
        auto it = s.vcpus.find(vcpu);
        if (it == s.vcpus.end()) return HV_BAD_ARGUMENT;
        fd = it->second.fd;
        run = it->second.run;
    }
    if (::ioctl(fd, KVM_RUN, 0) < 0) {
        if (errno == EINTR) return HV_SUCCESS;
        return errnoToHv(errno);
    }
    {
        auto &s = state();
        std::lock_guard lock(s.mutex);
        if (auto it = s.vcpus.find(vcpu); it != s.vcpus.end())
            it->second.lastExitReason = run ? run->exit_reason : 0;
    }
    return HV_SUCCESS;
}

hv_return_t mine_host_hv_vcpu_get_exit_reason(hv_vcpu_t vcpu, uint32_t *reason) {
    if (!reason) return HV_BAD_ARGUMENT;
    auto &s = state();
    std::lock_guard lock(s.mutex);
    auto it = s.vcpus.find(vcpu);
    if (it == s.vcpus.end()) return HV_BAD_ARGUMENT;
    *reason = it->second.lastExitReason;
    return HV_SUCCESS;
}

hv_return_t mine_host_hv_vcpu_read_register(hv_vcpu_t vcpu, uint32_t reg, uint64_t *value) {
    if (!value) return HV_BAD_ARGUMENT;
    auto &s = state();
    std::lock_guard lock(s.mutex);
    auto it = s.vcpus.find(vcpu);
    if (it == s.vcpus.end()) return HV_BAD_ARGUMENT;
    if (reg <= HV_X86_R15) {
        struct kvm_regs r{};
        if (::ioctl(it->second.fd, KVM_GET_REGS, &r) < 0) return errnoToHv(errno);
        switch (reg) {
        case HV_X86_RIP: *value = r.rip; break;
        case HV_X86_RFLAGS: *value = r.rflags; break;
        case HV_X86_RAX: *value = r.rax; break;
        case HV_X86_RCX: *value = r.rcx; break;
        case HV_X86_RDX: *value = r.rdx; break;
        case HV_X86_RBX: *value = r.rbx; break;
        case HV_X86_RSI: *value = r.rsi; break;
        case HV_X86_RDI: *value = r.rdi; break;
        case HV_X86_RSP: *value = r.rsp; break;
        case HV_X86_RBP: *value = r.rbp; break;
        case HV_X86_R8: *value = r.r8; break;
        case HV_X86_R9: *value = r.r9; break;
        case HV_X86_R10: *value = r.r10; break;
        case HV_X86_R11: *value = r.r11; break;
        case HV_X86_R12: *value = r.r12; break;
        case HV_X86_R13: *value = r.r13; break;
        case HV_X86_R14: *value = r.r14; break;
        case HV_X86_R15: *value = r.r15; break;
        default: return HV_BAD_ARGUMENT;
        }
        return HV_SUCCESS;
    }
    struct kvm_sregs sr{};
    if (::ioctl(it->second.fd, KVM_GET_SREGS, &sr) < 0) return errnoToHv(errno);
    switch (reg) {
    case HV_X86_CS: *value = sr.cs.selector; break;
    case HV_X86_SS: *value = sr.ss.selector; break;
    case HV_X86_DS: *value = sr.ds.selector; break;
    case HV_X86_ES: *value = sr.es.selector; break;
    case HV_X86_FS: *value = sr.fs.selector; break;
    case HV_X86_GS: *value = sr.gs.selector; break;
    case HV_X86_CR0: *value = sr.cr0; break;
    case HV_X86_CR2: *value = sr.cr2; break;
    case HV_X86_CR3: *value = sr.cr3; break;
    case HV_X86_CR4: *value = sr.cr4; break;
    default: return HV_BAD_ARGUMENT;
    }
    return HV_SUCCESS;
}

hv_return_t mine_host_hv_vcpu_write_register(hv_vcpu_t vcpu, uint32_t reg, uint64_t value) {
    auto &s = state();
    std::lock_guard lock(s.mutex);
    auto it = s.vcpus.find(vcpu);
    if (it == s.vcpus.end()) return HV_BAD_ARGUMENT;
    if (reg <= HV_X86_R15) {
        struct kvm_regs r{};
        if (::ioctl(it->second.fd, KVM_GET_REGS, &r) < 0) return errnoToHv(errno);
        switch (reg) {
        case HV_X86_RIP: r.rip = value; break;
        case HV_X86_RFLAGS: r.rflags = value | 2; break;
        case HV_X86_RAX: r.rax = value; break;
        case HV_X86_RCX: r.rcx = value; break;
        case HV_X86_RDX: r.rdx = value; break;
        case HV_X86_RBX: r.rbx = value; break;
        case HV_X86_RSI: r.rsi = value; break;
        case HV_X86_RDI: r.rdi = value; break;
        case HV_X86_RSP: r.rsp = value; break;
        case HV_X86_RBP: r.rbp = value; break;
        case HV_X86_R8: r.r8 = value; break;
        case HV_X86_R9: r.r9 = value; break;
        case HV_X86_R10: r.r10 = value; break;
        case HV_X86_R11: r.r11 = value; break;
        case HV_X86_R12: r.r12 = value; break;
        case HV_X86_R13: r.r13 = value; break;
        case HV_X86_R14: r.r14 = value; break;
        case HV_X86_R15: r.r15 = value; break;
        default: return HV_BAD_ARGUMENT;
        }
        return ::ioctl(it->second.fd, KVM_SET_REGS, &r) < 0 ? errnoToHv(errno) : HV_SUCCESS;
    }
    struct kvm_sregs sr{};
    if (::ioctl(it->second.fd, KVM_GET_SREGS, &sr) < 0) return errnoToHv(errno);
    auto setRealSeg = [](struct kvm_segment &seg, uint64_t sel) {
        seg.selector = uint16_t(sel);
        seg.base = uint64_t(uint16_t(sel)) << 4;
    };
    switch (reg) {
    case HV_X86_CS: setRealSeg(sr.cs, value); break;
    case HV_X86_SS: setRealSeg(sr.ss, value); break;
    case HV_X86_DS: setRealSeg(sr.ds, value); break;
    case HV_X86_ES: setRealSeg(sr.es, value); break;
    case HV_X86_FS: setRealSeg(sr.fs, value); break;
    case HV_X86_GS: setRealSeg(sr.gs, value); break;
    case HV_X86_CR0: sr.cr0 = value; break;
    case HV_X86_CR2: sr.cr2 = value; break;
    case HV_X86_CR3: sr.cr3 = value; break;
    case HV_X86_CR4: sr.cr4 = value; break;
    default: return HV_BAD_ARGUMENT;
    }
    return ::ioctl(it->second.fd, KVM_SET_SREGS, &sr) < 0 ? errnoToHv(errno) : HV_SUCCESS;
}

hv_return_t mine_host_hv_capability(uint64_t capability, uint64_t *value) {
    (void)capability;
    if (!value) return HV_BAD_ARGUMENT;
    int kvm = ::open("/dev/kvm", O_RDWR | O_CLOEXEC);
    if (kvm < 0) return errnoToHv(errno);
    int vcpus = ::ioctl(kvm, KVM_CHECK_EXTENSION, KVM_CAP_NR_VCPUS);
    ::close(kvm);
    *value = vcpus > 0 ? uint64_t(vcpus) : 1;
    return HV_SUCCESS;
}

} // extern "C"
} // namespace

uintptr_t hypervisor_symbol(const std::string &name) {
#define HV_ENTRY(sym) if (name == "_mine_host_" #sym) return reinterpret_cast<uintptr_t>(&mine_host_##sym);
    HV_ENTRY(hv_vm_create)
    HV_ENTRY(hv_vm_destroy)
    HV_ENTRY(hv_vm_map)
    HV_ENTRY(hv_vm_unmap)
    HV_ENTRY(hv_vm_protect)
    HV_ENTRY(hv_vcpu_create)
    HV_ENTRY(hv_vcpu_destroy)
    HV_ENTRY(hv_vcpu_run)
    HV_ENTRY(hv_vcpu_read_register)
    HV_ENTRY(hv_vcpu_write_register)
    HV_ENTRY(hv_vcpu_get_exit_reason)
    HV_ENTRY(hv_capability)
#undef HV_ENTRY
    return 0;
}
} // namespace mine
