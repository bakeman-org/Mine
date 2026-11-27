/* SPDX-License-Identifier: MIT */
extern int visibility_local(void);
int visibility_flat(void) {
    return visibility_local();
}
