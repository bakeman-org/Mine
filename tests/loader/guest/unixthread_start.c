/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int initialized;
__attribute__((constructor)) static void initialize(void) { initialized = 1; }
static void finalize(void) { puts("legacy:atexit"); }

int check_start(uintptr_t *sp) {
    uintptr_t argc = sp[0];
    if (argc != 3 || !initialized) return 41;
    char **argv = (char **)(sp + 1);
    if (!argv[0] || strcmp(argv[1], "two words") || strcmp(argv[2], "") || argv[3]) return 42;
    char **env = argv + argc + 1, **apple = env;
    int marker = 0, path = 0;
    while (*apple) {
        if (!strcmp(*apple, "MINE_LEGACY_TEST=marker")) marker = 1;
        ++apple;
    }
    for (++apple; *apple; ++apple)
        if (!strncmp(*apple, "executable_path=", 16) && strstr(*apple, "legacy-probe")) path = 1;
    if (!marker || !path || *_NSGetArgc() != (int)argc) return 43;
    printf("legacy:argc=%d args=ok env=ok apple=ok init=ok spmod16=%d argv_identity=%d\n",
           (int)argc, (int)((uintptr_t)sp & 15), *_NSGetArgv() == argv);
    return atexit(finalize) ? 44 : 23;
}
