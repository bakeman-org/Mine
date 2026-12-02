// SPDX-License-Identifier: MIT
// Host-side crash reporter. Installs fatal-signal handlers for the launcher and
// the guest child so that a host fault (bad pointer in the loader, the arm64
// runtime, a bridge call, ...) produces a self-contained report instead of a
// silent SIGSEGV.
//
// The report contains the faulting signal, si_code/si_addr, the registers, the
// host unwind of the crashing thread, the tail of the verbose launch log and
// source file:line for every frame (resolved with addr2line against the build's
// DWARF line tables, so builds must keep -g).
#pragma once

namespace mine {
// Resolves the crash log destination, opens it, snapshots the module map and
// installs the signal handlers. Safe to call once from main() before the guest
// starts; the handlers are inherited by the guest child on purpose.
void install_crash_reporter();

// Path of the current crash log, or "" when file logging is disabled with
// MINE_CRASH_LOG=0. Never null.
const char *crash_log_path();

// Writes a plain-text note into the crash log (also used by the guest signal
// path to annotate a report with the guest PC when available).
void crash_reporter_note(const char *what, unsigned long long value);
} // namespace mine
