/* SPDX-License-Identifier: MIT */
#include <CrashReporterClient.h>
#include <execinfo.h>
#include <stdio.h>
#include <string.h>
int main(void) {
    CRSetCrashLogMessage("installed SDK");
    void *trace[4];
    if (gCRAnnotations.version != 5 || strcmp(CRGetCrashLogMessage(), "installed SDK") ||
        backtrace(trace, 4) < 1)
        return 1;
    puts("diagnostics:installed archive headers backtrace");
    return 0;
}
