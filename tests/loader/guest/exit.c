#include <mine/system.h>
static void done(void) {
    puts("exit:atexit");
}
int main(void) {
    atexit(done);
    exit(37);
}
