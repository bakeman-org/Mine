#include <mine/system.h>
static int value;
__attribute__((constructor)) static void init(void) {
    value = 73;
    puts("plugin:init");
}
__attribute__((destructor)) static void fini(void) {
    puts("plugin:fini");
}
int plugin_value(void) {
    return value;
}
