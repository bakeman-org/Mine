/* SPDX-License-Identifier: MIT */
#include <exception>
#include <mine/system.h>
#include <stdio.h>
static void terminate_handler() {
    puts("terminate:handler");
    fflush(stdout);
    _exit(73);
}
__attribute__((noinline)) static void throwing() {
    throw 41;
}
__attribute__((noinline)) static void no_exception() noexcept {
    throwing();
}
extern "C" int main(int argc, char **argv) {
    if (argc != 2)
        return 1;
    std::set_terminate(terminate_handler);
    if (argv[1][0] == 'n')
        no_exception();
    else
        throwing();
    return 2;
}
