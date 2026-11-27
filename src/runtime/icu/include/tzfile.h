/* SPDX-License-Identifier: MIT
 * ICU uses these host paths only to identify the user's default time zone.
 * Calendar rules and localized data come from ICU's embedded source package. */
#pragma once
#define TZDIR "/usr/share/zoneinfo"
#define TZDEFAULT "/etc/localtime"
