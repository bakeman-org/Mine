/* SPDX-License-Identifier: MIT */
#include <CrashReporterClient.h>
void diagnostics_fixture_set(const char *message) {
    CRSetCrashLogMessage(message);
}
const char *diagnostics_fixture_get(void) {
    return CRGetCrashLogMessage();
}
void *diagnostics_fixture_table(void) {
    return &gCRAnnotations;
}
