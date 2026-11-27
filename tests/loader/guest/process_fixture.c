/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static char **initial_environment;
static int constructor_ok;
__attribute__((constructor)) static void initialize(void) {
    initial_environment = *_NSGetEnviron();
    char *initial = getenv("MINE_CRT_INITIAL");
    constructor_ok = *_NSGetArgc() == 2 && *_NSGetArgv() && initial &&
                     !strcmp(initial, "present") && *_NSGetProgname() &&
                     !strcmp(*_NSGetProgname(), "process_runtime");
    if (setenv("MINE_CRT_CONSTRUCTOR", "ready", 1))
        constructor_ok = 0;
}
int process_fixture_constructor_ok(char **environment) {
    return constructor_ok && environment == initial_environment;
}
char ***process_fixture_environment(void) {
    return _NSGetEnviron();
}
char **process_fixture_progname(void) {
    return _NSGetProgname();
}
int *process_fixture_argc(void) {
    return _NSGetArgc();
}
char ***process_fixture_argv(void) {
    return _NSGetArgv();
}
char *process_fixture_getenv(const char *name) {
    return getenv(name);
}
