/* SPDX-License-Identifier: MIT */
#include <CrashReporterClient.h>
#include <stddef.h>
_Static_assert(sizeof(struct crashreporter_annotations_t) == 64, "Darwin v5 annotations");
_Static_assert(offsetof(struct crashreporter_annotations_t, message) == 8 &&
                   offsetof(struct crashreporter_annotations_t, abort_cause) == 56,
               "Darwin annotation fields");
CRASHREPORTER_ANNOTATIONS_INITIALIZER()
