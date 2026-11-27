// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <span>
#include <spawn.h>
#include <sys/types.h>
namespace mine {
// Return the canonical Linux mask that a new native image should inherit.
int exec_signal_mask(sigset_t *);
// Replace the current image and restore the caller's Mine signal state on failure.
int exec_native_image(const char *, char *const[], char *const[], bool single_threaded);
// Native attributes are canonical Linux masks/defaults and override inheritance.
// Call prepare() after stdio/report dup actions, before closefrom(close_from()).
class ExecSpawn {
    int destination_, reader_ = -1, writer_ = -1, error_ = 0;
    bool normalized_ = false;
    uint32_t mitigations_ = 0;

  public:
    // first_closed=-1 preserves all unrelated caller descriptors.
    explicit ExecSpawn(int first_closed);
    // Sorted file-action sources and destinations to leave available.
    explicit ExecSpawn(std::span<const int> action_fds, uint32_t mitigations = 0);
    ~ExecSpawn();
    ExecSpawn(const ExecSpawn &) = delete;
    ExecSpawn &operator=(const ExecSpawn &) = delete;
    int prepare(posix_spawn_file_actions_t *);
    int report_fd() const { return normalized_ ? destination_ : -1; }
    int close_from() const;
    int spawn(pid_t *, const char *, const posix_spawn_file_actions_t *, const posix_spawnattr_t *,
              char *const[], char *const[]);
};
} // namespace mine
