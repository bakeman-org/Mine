/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

enum {
    MINE_FONT_REGISTER_OK,
    MINE_FONT_REGISTER_NOT_FOUND,
    MINE_FONT_REGISTER_NO_PERMISSION,
    MINE_FONT_REGISTER_FORMAT,
    MINE_FONT_REGISTER_INVALID,
    MINE_FONT_REGISTER_ALREADY,
    MINE_FONT_REGISTER_DUPLICATE,
    MINE_FONT_REGISTER_PATH,
    MINE_FONT_REGISTER_FAILED,
    MINE_FONT_REGISTER_NOT_REGISTERED,
    MINE_FONT_REGISTER_IN_USE,
};

#ifdef __cplusplus
extern "C" {
#endif
int32_t mine_host_font_register_file(const char *path);
int32_t mine_host_font_unregister_file(const char *path);
#ifdef __cplusplus
}
#endif
