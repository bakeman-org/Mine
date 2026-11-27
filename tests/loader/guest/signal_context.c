/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ucontext.h>
#include <time.h>
#include <unistd.h>

#define CHECK(condition) do { if (!(condition)) { fprintf(stderr, "signal context line %d\n", __LINE__); return 1; } } while (0)

_Static_assert(sizeof(siginfo_t) == 104 && sizeof(ucontext_t) == 56, "Darwin signal frame layout");
_Static_assert(sizeof(uintptr_t) == sizeof(void *), "Darwin guest pointer width");
_Static_assert(offsetof(ucontext_t, uc_mcontext) == 48, "Darwin machine context pointer offset");

static volatile sig_atomic_t received, valid;
static pid_t sender;
static uid_t sender_uid;
static int queued, suspending;
static size_t frame_size;

#if defined(__arm64__)
_Static_assert(sizeof(*((ucontext_t *)0)->uc_mcontext) == 816, "Darwin ARM64 machine context layout");
_Static_assert(offsetof(struct __darwin_mcontext64, __ns) == 288, "Darwin NEON state offset");
extern uintptr_t unblock_with_register(const sigset_t *mask, int suspend);
extern void signal_resume_pc(void);
extern void signal_suspend_pc(void);
extern void signal_resume_selected(void);
__asm__(".text\n"
        ".p2align 2\n"
        ".globl _unblock_with_register\n"
        "_unblock_with_register:\n"
        "stp x19, x20, [sp, #-48]!\n"
        "str x30, [sp, #16]\n"
        "str q8, [sp, #32]\n"
        "mov x19, #0x5a31\n"
        "mov w20, w1\n"
        "movi v8.16b, #0x3c\n"
        "cbnz w20, 3f\n"
        "mov x1, x0\n"
        "mov x0, #2\n"
        "mov x2, #0\n"
        "bl _pthread_sigmask\n"
        ".globl _signal_resume_pc\n"
        "_signal_resume_pc:\n"
        "b 4f\n"
        "3: bl _sigsuspend\n"
        ".globl _signal_suspend_pc\n"
        "_signal_suspend_pc:\n"
        "4:\n"
        "mov x19, #0\n"
        ".globl _signal_resume_selected\n"
        "_signal_resume_selected:\n"
        "b.ne 1f\n"
        "umov x9, v8.d[0]\n"
        "cmp x9, #0x70\n"
        "b.ne 1f\n"
        "neg w9, w20\n"
        "cmp w0, w9\n"
        "csel x0, x19, xzr, eq\n"
        "b 2f\n"
        "1: mov x0, #0\n"
        "2: ldr q8, [sp, #32]\n"
        "ldr x30, [sp, #16]\n"
        "ldp x19, x20, [sp], #48\n"
        "ret\n");
#else
_Static_assert(sizeof(*((ucontext_t *)0)->uc_mcontext) == 712, "Darwin x86_64 machine context layout");
_Static_assert(sizeof(_STRUCT_MCONTEXT_AVX64) == 1032 &&
               offsetof(_STRUCT_MCONTEXT_AVX64, __fs.__fpu_ymmh0) == 772, "Darwin AVX context layout");
struct DivideState { uint64_t xmm, st0; uint32_t mxcsr; uint16_t fcw; uint64_t ymm_high; };
extern int divide_with_signal(struct DivideState *, unsigned avx_mode);
extern void divide_fault_pc(void), divide_resume_pc(void);
static volatile sig_atomic_t divide_delivered;
static unsigned avx_mode;
static unsigned avx_available(void) {
    unsigned eax, ebx, ecx, edx;
    __asm__ volatile("cpuid" : "=a"(eax), "=b"(ebx), "=c"(ecx), "=d"(edx) : "0"(1), "2"(0));
    if ((ecx & 0x18000000u) != 0x18000000u) return 0;
    __asm__ volatile("xgetbv" : "=a"(eax), "=d"(edx) : "c"(0));
    return (eax & 6u) == 6u;
}
__asm__(".text\n"
        ".globl _divide_with_signal\n"
        "_divide_with_signal:\n"
        "subq $16, %rsp\n"
        "stmxcsr (%rsp)\n"
        "fnstcw 4(%rsp)\n"
        "fld1\n"
        "pcmpeqd %xmm7, %xmm7\n"
        "testl %esi, %esi\n"
        "jz 1f\n"
        "vzeroupper\n"
        "cmpl $2, %esi\n"
        "jne 1f\n"
        "vxorps %ymm6, %ymm6, %ymm6\n"
        "vcmpeqps %ymm6, %ymm6, %ymm6\n"
        "vinsertf128 $1, %xmm6, %ymm7, %ymm7\n"
        "1:\n"
        "mov $9, %eax\n"
        "xor %edx, %edx\n"
        "xor %ecx, %ecx\n"
        ".globl _divide_fault_pc\n"
        "_divide_fault_pc:\n"
        "idivl %ecx\n"
        ".globl _divide_resume_pc\n"
        "_divide_resume_pc:\n"
        "movq %xmm7, (%rdi)\n"
        "fstpl 8(%rdi)\n"
        "stmxcsr 16(%rdi)\n"
        "fnstcw 20(%rdi)\n"
        "testl %esi, %esi\n"
        "jz 2f\n"
        "vextractf128 $1, %ymm7, %xmm6\n"
        "movq %xmm6, 24(%rdi)\n"
        "vzeroupper\n"
        "2:\n"
        "ldmxcsr (%rsp)\n"
        "fldcw 4(%rsp)\n"
        "addq $16, %rsp\n"
        "ret\n");
static void handle_divide(int number, siginfo_t *info, void *context) {
    ucontext_t *user = context;
    x86_thread_state64_t *state = &user->uc_mcontext->__ss;
    struct __darwin_x86_float_state64 *fp = &user->uc_mcontext->__fs;
    uint64_t initial_xmm;
    memcpy(&initial_xmm, fp->__fpu_xmm7.__xmm_reg, sizeof initial_xmm);
    const uint8_t one[10] = {0, 0, 0, 0, 0, 0, 0, 0x80, 0xff, 0x3f};
    divide_delivered = number == SIGFPE && info->si_signo == SIGFPE &&
                       info->si_code == FPE_INTDIV && info->si_addr == (void *)&divide_fault_pc &&
                       state->__rip == (uintptr_t)&divide_fault_pc && initial_xmm == UINT64_MAX &&
                       !memcmp(fp->__fpu_stmm0.__mmst_reg, one, sizeof one) &&
                       sigismember(&user->uc_sigmask, SIGHUP) == 1;
    if (avx_mode && user->uc_mcsize == sizeof(_STRUCT_MCONTEXT_AVX64)) {
        _STRUCT_MCONTEXT_AVX64 *avx = (void *)user->uc_mcontext;
        uint64_t initial_high;
        memcpy(&initial_high, avx->__fs.__fpu_ymmh7.__xmm_reg, sizeof initial_high);
        divide_delivered &= initial_high == (avx_mode == 2 ? UINT64_MAX : 0);
        const uint64_t selected_high = UINT64_C(0xfedcba9876543210);
        memcpy(avx->__fs.__fpu_ymmh7.__xmm_reg, &selected_high, sizeof selected_high);
    } else if (avx_mode) {
        divide_delivered = 0;
    }
    state->__rip = (uintptr_t)&divide_resume_pc;
    state->__rax = 0x2f51;
    const uint64_t selected_xmm = UINT64_C(0x3141592653589793);
    memcpy(fp->__fpu_xmm7.__xmm_reg, &selected_xmm, sizeof selected_xmm);
    fp->__fpu_stmm0.__mmst_reg[8] = 0;
    fp->__fpu_stmm0.__mmst_reg[9] = 0x40; // Change the saved x87 input from 1 to 2.
    fp->__fpu_fcw = (fp->__fpu_fcw & ~0x0c00u) | 0x0400u;
    fp->__fpu_mxcsr = (fp->__fpu_mxcsr & ~0x6000u) | 0x2000u;
    sigaddset(&user->uc_sigmask, SIGUSR2);
    sigaddset(&user->uc_sigmask, SIGSYS);
    sigdelset(&user->uc_sigmask, SIGHUP);
}
#endif

static void handle_signal(int number, siginfo_t *info, void *context) {
    ++received;
    ucontext_t *user = context;
    if (number != SIGUSR1 || !info || info->si_signo != number || info->si_code != (queued ? SI_QUEUE : SI_USER) ||
        info->si_pid != sender || info->si_uid != sender_uid || !user || !user->uc_mcontext ||
        user->uc_mcsize != frame_size || user->uc_onstack || user->uc_link)
        return;
    if (queued && info->si_value.sival_int != 20261127) return;
    sigset_t active;
    if (pthread_sigmask(SIG_SETMASK, NULL, &active) || sigismember(&active, SIGUSR1) != 1 ||
        sigismember(&active, SIGALRM) != 1)
        return;
#if defined(__arm64__)
    arm_thread_state64_t *state = &user->uc_mcontext->__ss;
    const uintptr_t interrupted = (uintptr_t)(suspending ? &signal_suspend_pc : &signal_resume_pc);
    if (state->__pc != interrupted || state->__x[19] != 0x5a31 ||
        !state->__sp || (state->__sp & 15) || sigismember(&user->uc_sigmask, SIGUSR1) != suspending ||
        (uint64_t)user->uc_mcontext->__ns.__v[8] != UINT64_C(0x3c3c3c3c3c3c3c3c))
        return;
    state->__x[19] = 0x1f37;
    state->__pc = (uintptr_t)&signal_resume_selected;
    state->__cpsr = 0x40000000u;
    user->uc_mcontext->__ns.__v[8] = 0x70;
    sigaddset(&user->uc_sigmask, SIGUSR2);
#else
    if (!user->uc_mcontext->__ss.__rip || !user->uc_mcontext->__ss.__rsp) return;
#endif
    valid = 1;
}

int main(int argc, char **argv) {
#if defined(__x86_64__)
    const unsigned avx = avx_available();
    frame_size = avx ? sizeof(_STRUCT_MCONTEXT_AVX64) : sizeof(*((ucontext_t *)0)->uc_mcontext);
#else
    frame_size = sizeof(*((ucontext_t *)0)->uc_mcontext);
#endif
    suspending = argc > 1 && argv[1][0] == 's';
    const int senderArg = suspending ? 2 : 1;
    queued = argc > senderArg;
    sender = queued ? (pid_t)atoi(argv[senderArg]) : getpid();
    sender_uid = getuid();
    struct sigaction action = {.sa_sigaction = handle_signal, .sa_flags = SA_SIGINFO | SA_RESTART};
    struct sigaction old, queried;
    CHECK(!sigemptyset(&action.sa_mask) && !sigaddset(&action.sa_mask, SIGALRM));
    CHECK(!sigaction(SIGUSR1, &action, &old));
    CHECK(!sigaction(SIGUSR1, NULL, &queried) && queried.sa_sigaction == handle_signal);
    CHECK(queried.sa_flags == action.sa_flags && sigismember(&queried.sa_mask, SIGALRM) == 1);

    sigset_t blocked, saved;
    CHECK(!sigemptyset(&blocked) && !sigaddset(&blocked, SIGUSR1));
    CHECK(!pthread_sigmask(SIG_BLOCK, &blocked, &saved));
    if (queued) {
        printf("signal-ready %d\n", getpid());
        fflush(stdout);
        const struct timespec wait = {.tv_nsec = 1000000};
        sigset_t pending = 0;
        for (unsigned attempt = 0; attempt < 2000; ++attempt) {
            CHECK(!sigpending(&pending));
            if (sigismember(&pending, SIGUSR1)) break;
            CHECK(!nanosleep(&wait, NULL));
        }
        CHECK(sigismember(&pending, SIGUSR1) == 1);
    } else {
        CHECK(!raise(SIGUSR1));
    }
    CHECK(received == 0);
#if defined(__arm64__)
    sigset_t temporary = 0;
    CHECK(unblock_with_register(suspending ? &temporary : &blocked, suspending) == 0x1f37);
    CHECK(!suspending || errno == EINTR);
    sigset_t restored;
    CHECK(!pthread_sigmask(SIG_SETMASK, NULL, &restored));
    CHECK(sigismember(&restored, SIGUSR2) == 1 && sigismember(&restored, SIGALRM) == 0 &&
          sigismember(&restored, SIGUSR1) == suspending);
#else
    CHECK(!pthread_sigmask(SIG_UNBLOCK, &blocked, NULL));
#endif
    CHECK(received == 1 && valid);
    CHECK(!pthread_sigmask(SIG_SETMASK, &saved, NULL) && !sigaction(SIGUSR1, &old, NULL));
#if defined(__x86_64__)
    action.sa_sigaction = handle_divide;
    CHECK(!sigaction(SIGFPE, &action, &old));
    for (avx_mode = avx; avx_mode <= 2 * avx; ++avx_mode) {
        sigset_t fault_mask = 0, returned_mask;
        CHECK(!sigaddset(&fault_mask, SIGHUP) && !pthread_sigmask(SIG_BLOCK, &fault_mask, NULL));
        struct DivideState restored_fp;
        CHECK(divide_with_signal(&restored_fp, avx_mode) == 0x2f51 && divide_delivered);
        CHECK(restored_fp.xmm == UINT64_C(0x3141592653589793) && restored_fp.st0 == UINT64_C(0x4000000000000000));
        CHECK((restored_fp.mxcsr & 0x6000u) == 0x2000u && (restored_fp.fcw & 0x0c00u) == 0x0400u);
        CHECK(!avx_mode || restored_fp.ymm_high == UINT64_C(0xfedcba9876543210));
        CHECK(!pthread_sigmask(SIG_SETMASK, NULL, &returned_mask));
        CHECK(sigismember(&returned_mask, SIGUSR2) == 1 && sigismember(&returned_mask, SIGSYS) == 1 &&
              sigismember(&returned_mask, SIGHUP) == 0 && sigismember(&returned_mask, SIGFPE) == 0);
        CHECK(!pthread_sigmask(SIG_SETMASK, &saved, NULL));
    }
    CHECK(!sigaction(SIGFPE, &old, NULL));
#endif
    puts("signal-context: queued signal metadata, Darwin frame and context return passed");
    return 0;
}
