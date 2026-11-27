/* SPDX-License-Identifier: MIT */
#include <mine/office_abi.h>

extern int mine_host_office_text(int, int, size_t, size_t *);

int mine_office_text(int source, int kind, size_t limit, size_t *length) {
    return mine_host_office_text(source, kind, limit, length);
}
