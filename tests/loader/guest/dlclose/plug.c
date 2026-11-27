#include <unistd.h>
static int state = 0;
static void atexit_marker(void) { write(2, "ATEXIT\n", 7); }
__attribute__((constructor)) static void init_fn(void) {
    write(2, "INIT\n", 5);
    state = 7;
    atexit(atexit_marker);
}
__attribute__((destructor)) static void term_fn(void) { write(2, "TERM\n", 5); }
int plugin_state(void) { return state; }
