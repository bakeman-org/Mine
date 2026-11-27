#include <mine/system.h>
extern int optional(void) __attribute__((weak_import));
int main(void) {
    if (optional)
        return 19;
    puts("weak:absent");
    return 0;
}
