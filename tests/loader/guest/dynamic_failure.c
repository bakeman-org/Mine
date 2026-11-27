#include <mine/system.h>
int main(int argc, char **argv) {
    if (argc != 2)
        return 31;
    unsigned count = _dyld_image_count();
    for (int i = 0; i < 2; ++i) {
        if (dlopen(argv[1], RTLD_NOW) || !dlerror() || _dyld_image_count() != count)
            return 32;
    }
    puts("dynamic:rollback");
    return 0;
}
