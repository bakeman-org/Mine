/* SPDX-License-Identifier: MIT -- explicit transport layout, never native passwd. */
#ifndef MINE_PASSWD_ABI_H
#define MINE_PASSWD_ABI_H
#include <stdint.h>
struct mine_passwd {
    char *name, *password;
    uint32_t uid, gid;
    int64_t change;
    char *login_class, *gecos, *directory, *shell;
    int64_t expire;
};
#endif
