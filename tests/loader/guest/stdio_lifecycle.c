/* SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(int argc, char **argv) {
    if (argc != 3)
        return 1;
    FILE *file = fopen(argv[1], "w");
    // Keep the caller buffer alive through normal termination's implicit flush.
    static char buffer[1024];
    if (!file || setvbuf(file, buffer, _IOFBF, sizeof(buffer)) || fputs("buffered", file) == EOF)
        return 2;
    if (argv[2][0] == 'e')
        exit(0);
    if (argv[2][0] == '_')
        _exit(0);
    return 0;
}
