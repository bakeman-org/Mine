/* SPDX-License-Identifier: MIT */
#pragma once
#define TIOCGWINSZ 0x40087468UL
#define TIOCSWINSZ 0x80087467UL
#define TIOCSCTTY 0x20007461UL
#define TIOCGETA 0x40487413UL
#define TIOCSETA 0x80487414UL
#define TIOCSETAW 0x80487415UL
#define TIOCSETAF 0x80487416UL
#define FIONBIO 0x8004667eUL
#define FIOCLEX 0x20006601UL
#define FIONCLEX 0x20006602UL
struct winsize {
    unsigned short ws_row, ws_col, ws_xpixel, ws_ypixel;
};
#ifdef __cplusplus
extern "C" {
#endif
int ioctl(int, unsigned long, ...);
#ifdef __cplusplus
}
#endif
