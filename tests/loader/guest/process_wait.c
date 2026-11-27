/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#include <errno.h>
#include <mine/task_abi.h>
#include <signal.h>
#include <sys/wait.h>
#include <sys/sysctl.h>
#include <string.h>
#include <unistd.h>

extern volatile unsigned long __stack_chk_guard[];
static volatile sig_atomic_t delivered;
static void receive(int number) { delivered = number; }

__attribute__((noinline)) static int guarded(int change) {
    if (change)
        __stack_chk_guard[0] ^= 1;
    return 0;
}

int main(int argc, char **argv) {
    CHECK(__stack_chk_guard[0] != 0);
    if (argc > 1)
        return guarded(1);
    CHECK(guarded(0) == 0);
    struct kinfo_proc info;
    int mib[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    size_t size = 0;
    CHECK(sysctl(mib, 4, 0, &size, 0, 0) == 0 && size == sizeof(info));
    CHECK(sysctl(mib, 4, &info, &size, 0, 0) == 0 && info.kp_proc.p_pid == getpid());
    CHECK(info.kp_eproc.e_ppid == getppid() && info.kp_eproc.effective_uid == geteuid());
    CHECK(!(info.kp_proc.p_flag & P_TRACED) && info.kp_proc.p_starttime.seconds > 0);
    size = 12;
    CHECK(sysctl(mib, 4, &info, &size, 0, 0) == -1 && errno == ENOMEM && size == 12);
    CHECK(signal(SIGUSR1, receive) != SIG_ERR);
    CHECK(kill(getpid(), SIGUSR1) == 0 && delivered == SIGUSR1);
    CHECK(signal(SIGUSR1, SIG_IGN) == receive);
    CHECK(signal(SIGKILL, SIG_IGN) == SIG_ERR && errno == EINVAL);

    struct mine_task_process child;
    const char *args[] = {"sleep", "5", 0}, *env[] = {0};
    int io[] = {-1, -1, -1}, status = -1;
    CHECK(mine_task_launch("/bin/sleep", args, env, 0, io, &child) == 0);
    CHECK(waitpid(child.process, &status, WNOHANG) == 0 && status == -1);
    CHECK(kill(child.process, SIGSTOP) == 0);
    CHECK(waitpid(child.process, &status, WUNTRACED) == child.process);
    CHECK(WIFSTOPPED(status) && WSTOPSIG(status) == SIGSTOP);
    CHECK(kill(child.process, SIGCONT) == 0);
    CHECK(waitpid(child.process, &status, WCONTINUED) == child.process && WIFCONTINUED(status));
    CHECK(kill(child.process, SIGTERM) == 0);
    CHECK(waitpid(child.process, &status, 0) == child.process);
    CHECK(WIFSIGNALED(status) && WTERMSIG(status) == SIGTERM);
    CHECK(waitpid(child.process, 0, 0) == -1 && errno == ECHILD);
    if (child.signal_fd >= 0) close(child.signal_fd);
    puts("process:stack guard signal delivery wait stop continue termination");
    return 0;
}
