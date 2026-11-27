# SPDX-License-Identifier: MIT
# Inclusive SUD (PR_SYS_DISPATCH_INCLUSIVE_ON over the guest VA arena) is the
# production path on Linux 6.4+; MINE_SUD_INCLUSIVE=0 selects exclusive and
# ptrace remains a host fallback. Shared Native code also links in
# platform-only test executables.
target_sources(mine_core PRIVATE
  src/launcher/supervisor.cpp
  src/launcher/syscall_dispatch.cpp
  src/launcher/exec_signals.cpp
  src/launcher/native_arena.c
  src/launcher/native_wait.S
  src/launcher/native_bridge_syscall.S)
set_source_files_properties(src/launcher/native_arena.c PROPERTIES
  COMPILE_OPTIONS "-O2;-fexceptions;-fasynchronous-unwind-tables")
add_executable(mine-exec-normalize
  src/launcher/exec_normalize.c src/launcher/exec_normalize_start.S)
target_compile_options(mine-exec-normalize PRIVATE -O2 -fno-stack-protector -fno-pie)
target_link_options(mine-exec-normalize PRIVATE -no-pie -nostdlib -static)
set_target_properties(mine-exec-normalize PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
add_dependencies(mine mine-exec-normalize)
install(TARGETS mine-exec-normalize RUNTIME DESTINATION bin)
