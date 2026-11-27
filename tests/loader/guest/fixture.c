#include <mine/system.h>
static int state;
static int number = 35;
static int *rebased = &number;
__thread int fixture_tls = 9;
__attribute__((constructor)) static void init(void) {
    state = 7;
    puts("library:init");
}
__attribute__((destructor)) static void fini(void) {
    puts("library:fini");
}
int fixture_value(void) {
    return state + *rebased;
}
int fixture_tls_increment(void) {
    return ++fixture_tls;
}
