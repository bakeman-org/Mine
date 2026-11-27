/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
typedef struct mine_terminal_attributes {
    uint64_t iflag,oflag,cflag,lflag;uint8_t chars[20];uint64_t ispeed,ospeed;
} mine_terminal_attributes;
