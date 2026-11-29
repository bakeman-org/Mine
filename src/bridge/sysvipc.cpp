// SPDX-License-Identifier: MIT
// System V IPC for guests (semget/semctl/semop, shmget/shmat/shmdt/shmctl).
// Qt's QSystemSemaphore and QSharedMemory build on these. Host objects are
// used directly; keys come from guest ftok over real host inodes so the values
// are stable per path. Command codes and structures are translated between the
// Darwin and Linux ABIs.
#include "sysvipc.hpp"
#include <sys/ipc.h>
#include <sys/sem.h>
#include <sys/shm.h>
#include <cerrno>
#include <cstring>
#include <string>

namespace mine {
int darwin_errno(int);
extern thread_local int guest_errno;
namespace {
int fail(int native_error = errno) {
    guest_errno = darwin_errno(native_error);
    return -1;
}

// Guest (Darwin, pack(4)) wire layouts, mirrored for IPC_STAT/IPC_SET.
#pragma pack(push, 4)
struct guest_ipc_perm {
    unsigned uid, gid, cuid, cgid;
    unsigned short mode, seq;
    int key;
};
struct guest_semid_ds {
    guest_ipc_perm perm;
    int sem_base;
    unsigned short sem_nsems;
    long long sem_otime;
    int sem_pad1;
    long long sem_ctime;
    int sem_pad2;
    int sem_pad3[4];
};
struct guest_shmid_ds {
    guest_ipc_perm perm;
    unsigned long long segsz;
    int lpid, cpid;
    unsigned short nattch;
    long long atime, dtime, ctime;
    void *internal;
};
#pragma pack(pop)

void perm_from_host(guest_ipc_perm &guest, const struct ipc_perm &host) {
    guest.uid = host.uid;
    guest.gid = host.gid;
    guest.cuid = host.cuid;
    guest.cgid = host.cgid;
    guest.mode = host.mode;
    guest.seq = host.__seq;
    guest.key = host.__key;
}

int semctl_translate(int command) {
    // Darwin: GETNCNT 3, GETPID 4, GETVAL 5, GETALL 6, GETZCNT 7, SETVAL 8,
    // SETALL 9; IPC_RMID/SET/STAT share 0/1/2 with Linux. Linux numbers the
    // GET*/SET* operations from 11.
    switch (command) {
    case 3: return GETNCNT;
    case 4: return GETPID;
    case 5: return GETVAL;
    case 6: return GETALL;
    case 7: return GETZCNT;
    case 8: return SETVAL;
    case 9: return SETALL;
    default: return command; // IPC_RMID, IPC_SET, IPC_STAT
    }
}

int semctl_host(int semid, int semnum, int command, unsigned long long argument) {
    const int native = semctl_translate(command);
    if (native == IPC_STAT) {
        struct semid_ds info;
        memset(&info, 0, sizeof(info));
        if (::semctl(semid, semnum, IPC_STAT, &info)) return fail();
        auto *guest = reinterpret_cast<guest_semid_ds *>(uintptr_t(argument));
        if (!guest) return fail(EINVAL);
        memset(guest, 0, sizeof(*guest));
        perm_from_host(guest->perm, info.sem_perm);
        guest->sem_nsems = unsigned(info.sem_nsems);
        guest->sem_otime = (long long)info.sem_otime;
        guest->sem_ctime = (long long)info.sem_ctime;
        return 0;
    }
    if (native == IPC_SET) {
        auto *guest = reinterpret_cast<const guest_semid_ds *>(uintptr_t(argument));
        if (!guest) return fail(EINVAL);
        struct semid_ds info;
        memset(&info, 0, sizeof(info));
        info.sem_perm.uid = guest->perm.uid;
        info.sem_perm.gid = guest->perm.gid;
        info.sem_perm.mode = guest->perm.mode;
        return ::semctl(semid, semnum, IPC_SET, &info) ? fail() : 0;
    }
    // glibc's semctl is variadic; the 8-byte argument slot carries the union.
    return ::semctl(semid, semnum, native, argument) ? fail() : 0;
}

int shmctl_host(int shmid, int command, void *buffer) {
    struct shmid_ds info;
    memset(&info, 0, sizeof(info));
    if (command == IPC_SET) {
        auto *guest = reinterpret_cast<const guest_shmid_ds *>(buffer);
        if (!guest) return fail(EINVAL);
        info.shm_perm.uid = guest->perm.uid;
        info.shm_perm.gid = guest->perm.gid;
        info.shm_perm.mode = guest->perm.mode;
    }
    if (::shmctl(shmid, command, &info)) return fail();
    if (command == IPC_STAT) {
        auto *guest = reinterpret_cast<guest_shmid_ds *>(buffer);
        if (!guest) return fail(EINVAL);
        memset(guest, 0, sizeof(*guest));
        perm_from_host(guest->perm, info.shm_perm);
        guest->segsz = info.shm_segsz;
        guest->lpid = info.shm_lpid;
        guest->cpid = info.shm_cpid;
        guest->nattch = (unsigned short)info.shm_nattch;
        guest->atime = (long long)info.shm_atime;
        guest->dtime = (long long)info.shm_dtime;
        guest->ctime = (long long)info.shm_ctime;
    }
    return 0;
}

} // namespace

uintptr_t sysvipc_symbol(const std::string &name) {
    if (name == "_mine_host_semget")
        return reinterpret_cast<uintptr_t>(+[](int key, int count, int flags) {
            return ::semget(key, count, flags) ? fail() : 0;
        });
    if (name == "_mine_host_semop")
        return reinterpret_cast<uintptr_t>(+[](int semid, void *operations, unsigned count) {
            return ::semop(semid, reinterpret_cast<struct sembuf *>(operations),
                           count) ? fail() : 0;
        });
    if (name == "_mine_host_semctl")
        return reinterpret_cast<uintptr_t>(+[](int semid, int semnum, int command,
                                               unsigned long long argument) {
            return semctl_host(semid, semnum, command, argument);
        });
    if (name == "_mine_host_shmget")
        return reinterpret_cast<uintptr_t>(+[](int key, unsigned long long size, int flags) {
            return ::shmget(key, size_t(size), flags) ? fail() : 0;
        });
    if (name == "_mine_host_shmat")
        return reinterpret_cast<uintptr_t>(+[](int shmid, const void *address, int flags) {
            void *attached = ::shmat(shmid, address, flags);
            if (attached == (void *)-1) fail();
            return attached;
        });
    if (name == "_mine_host_shmdt")
        return reinterpret_cast<uintptr_t>(+[](const void *address) {
            return ::shmdt(address) ? fail() : 0;
        });
    if (name == "_mine_host_shmctl")
        return reinterpret_cast<uintptr_t>(+[](int shmid, int command, void *buffer) {
            return shmctl_host(shmid, command, buffer);
        });
    return 0;
}
} // namespace mine
