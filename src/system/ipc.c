/* SPDX-License-Identifier: MIT -- System V IPC wrappers over host SysV objects.
 * Structures mirror the Darwin user ABI exactly; the host bridge translates
 * command codes and IPC_STAT/IPC_SET payloads to the Linux kernel shapes.
 */
#include <stdarg.h>
#include <stddef.h>

typedef int key_t;

#pragma pack(4)
struct mine_ipc_perm {
    unsigned uid, gid, cuid, cgid;
    unsigned short mode, seq;
    int key;
};
struct mine_semid_ds {
    struct mine_ipc_perm sem_perm;
    int sem_base;
    unsigned short sem_nsems;
    long long sem_otime;
    int sem_pad1;
    long long sem_ctime;
    int sem_pad2;
    int sem_pad3[4];
};
struct mine_shmid_ds {
    struct mine_ipc_perm shm_perm;
    unsigned long long shm_segsz;
    int shm_lpid, shm_cpid;
    unsigned short shm_nattch;
    long long shm_atime, shm_dtime, shm_ctime;
    void *shm_internal;
};
#pragma pack()
struct mine_sembuf {
    unsigned short sem_num;
    short sem_op;
    short sem_flg;
};

extern int mine_host_semget(int, int, int);
extern int mine_host_semop(int, void *, unsigned);
extern int mine_host_semctl(int, int, int, unsigned long long);
extern void *mine_host_shmat(int, const void *, int);
extern int mine_host_shmdt(const void *);
extern int mine_host_shmget(int, unsigned long long, int);
extern int mine_host_shmctl(int, int, void *);

int semget(key_t key, int count, int flags) { return mine_host_semget(key, count, flags); }
int semop(int semid, struct mine_sembuf *operations, size_t count) {
    return mine_host_semop(semid, operations, count);
}
int semctl(int semid, int semnum, int command, ...) {
    va_list arguments;
    va_start(arguments, command);
    unsigned long long argument = va_arg(arguments, unsigned long long);
    va_end(arguments);
    return mine_host_semctl(semid, semnum, command, argument);
}
void *shmat(int shmid, const void *address, int flags) {
    return mine_host_shmat(shmid, address, flags);
}
int shmdt(const void *address) { return mine_host_shmdt(address); }
int shmget(key_t key, size_t size, int flags) {
    return mine_host_shmget(key, size, flags);
}
int shmctl(int shmid, int command, struct mine_shmid_ds *buffer) {
    return mine_host_shmctl(shmid, command, buffer);
}
