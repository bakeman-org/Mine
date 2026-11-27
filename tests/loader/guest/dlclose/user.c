#include <unistd.h>
int plugin_state(void);
__attribute__((constructor)) static void user_init(void) { write(2, "UINIT\n", 6); }
__attribute__((destructor)) static void user_term(void) { write(2, "UTERM\n", 6); }
int user_call(void) { return plugin_state(); }
