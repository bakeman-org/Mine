#include <mine/system.h>
int main(void) {
    if (write(-1, "x", 1) != -1 || errno != 9)
        return 20;
    void *p = calloc(4, 8);
    if (!p)
        return 21;
    for (int i = 0; i < 32; ++i)
        if (((char *)p)[i])
            return 22;
    free(p);
    puts("errno:EBADF");
    return 0;
}
