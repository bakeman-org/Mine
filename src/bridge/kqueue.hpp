// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <string>

struct kevent;
struct kevent64_s;
struct timespec;

namespace mine {
int kqueue_events(int, const struct kevent *, int, struct kevent *, int, unsigned,
                  const timespec *, int cancel_fd, const uint8_t *checked_mach_buffers);
int kqueue_events64(int, const kevent64_s *, int, kevent64_s *, int, unsigned,
                    const timespec *, int cancel_fd, const uint8_t *checked_mach_buffers);
int kqueue_close_fd(int fd);
int kqueue_dup_fd(int fd, int target);
int kqueue_fcntl_dup_fd(int fd, int command, int minimum);
void kqueue_fork_prepare();
void kqueue_fork_finish(bool child);
uintptr_t kqueue_symbol(const std::string &name);
}
