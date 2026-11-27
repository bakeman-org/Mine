/* SPDX-License-Identifier: MIT -- x86_64 Darwin process wait status. */
#pragma once
#include <sys/cdefs.h>
#include <sys/types.h>
#include <sys/resource.h>
#include <signal.h>
#define WNOHANG 1
#define WUNTRACED 2
#define WCONTINUED 16
/* waitid selector bits. Darwin spells WNOWAIT as a waitid-only mask; the
 * WCONTINUED bit above is shared between waitpid options and this selector. */
#define WEXITED 0x00000004
#define WSTOPPED 0x00000008
#define WNOWAIT 0x00000020
#define WEXITSTATUS(status) (((status) >> 8) & 0xff)
#define WTERMSIG(status) ((status) & 0x7f)
#define WSTOPSIG(status) ((status) >> 8)
#define WIFEXITED(status) (WTERMSIG(status) == 0)
#define WIFSIGNALED(status) (WTERMSIG(status) != 0 && WTERMSIG(status) != 0177)
#define WIFSTOPPED(status) (WTERMSIG(status) == 0177 && WSTOPSIG(status) != 19)
#define WIFCONTINUED(status) (WTERMSIG(status) == 0177 && WSTOPSIG(status) == 19)
#define WCOREDUMP(status) ((status) & 0x80)
/* idtype_t values from the Darwin ABI. P_PID is 1, not the Linux 1 for
 * P_PID either, but the remaining members differ and must not be reused. */
typedef enum { P_ALL = 0, P_PID = 1, P_PGID = 2, P_PID_FAST = 3, P_PGID_FAST = 4 } idtype_t;
/* si_code values written into siginfo_t by waitid. Darwin's numbering is not
 * the Linux CLD_* numbering; both must stay distinct. */
#define CLD_EXITED 1
#define CLD_KILLED 2
#define CLD_DUMPED 3
#define CLD_TRAPPED 4
#define CLD_STOPPED 5
#define CLD_CONTINUED 6
__BEGIN_DECLS
pid_t waitpid(pid_t, int *, int);
pid_t wait4(pid_t, int *, int, struct rusage *);
/* Darwin waitid waits for one child described by (idtype, id) and fills the
 * caller's siginfo_t. It returns 0 or -1; the status is not the wait4 word. */
int waitid(idtype_t, id_t, siginfo_t *, int);
__END_DECLS
