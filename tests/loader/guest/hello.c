#include <mine/system.h>
int main(int argc, char **argv, char **envp, char **apple) {
    if (argc != 2 || strcmp(argv[1], "argument") || !envp || !apple || !apple[0])
        return 10;
    puts("Hello from Mach-O");
    return 0;
}
