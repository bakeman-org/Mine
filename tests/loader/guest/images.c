#include <mine/system.h>
static unsigned notified;
static int new_image;
static void added(const void *header, long slide) {
    if (!header || !slide)
        exit(35);
    ++notified;
    if (new_image)
        puts("images:added-before-init");
}
int main(void) {
    unsigned int n = _dyld_image_count(), size = 0;
    if (n < 2 || !_dyld_get_image_header(0) || !_dyld_get_image_name(1))
        return 26;
    if (_NSGetExecutablePath(NULL, &size) != -1 || !size)
        return 27;
    char *name = malloc(size);
    if (_NSGetExecutablePath(name, &size) || strcmp(name, _dyld_get_image_name(0)))
        return 28;
    free(name);
    _dyld_register_func_for_add_image(added);
    if (notified != n)
        return 36;
    new_image = 1;
    void *handle = dlopen("@rpath/libplugin.dylib", RTLD_NOW);
    if (!handle || notified != n + 1 || dlclose(handle))
        return 38;
    puts("images:enumerated");
    return 0;
}
