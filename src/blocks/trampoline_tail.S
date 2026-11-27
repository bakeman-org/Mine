/* SPDX-License-Identifier: MIT
 * objc4's checked template bounds require TEXT to extend past the last slot.
 * LLD otherwise ends TEXT exactly at that slot; keep the upstream assembly
 * unchanged and provide a trailing byte in a separate read-only section. */
.section __TEXT,__tramp_tail,regular
.byte 0
