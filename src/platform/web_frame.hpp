// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include "../../sdk/include/mine/web_session_abi.h"
namespace mine {
void web_frame_session_open(int fd);
void web_frame_session_close(int fd);
int web_frame_session_write(int fd,const mine_web_session_packet *,const void *);
void web_frame_presented(uint64_t renderer);
void web_frame_renderer_destroyed(uint64_t renderer);
uintptr_t web_frame_symbol(const char *name);
}
