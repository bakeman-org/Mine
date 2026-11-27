#include <mine/system.h>
extern int fixture_value(void);
static void done(void) {
    puts("main:atexit");
}
int main(void) {
    if (fixture_value() != 42)
        return 11;
    atexit(done);
    puts("linked:42");
    return 0;
}
