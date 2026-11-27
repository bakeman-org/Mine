#include <mine/system.h>
extern int fixture_value(void);
int main(void) {
    if (fixture_value() != 42)
        return 29;
    puts("reexport:42");
    return 0;
}
