#include <mine/system.h>
static int compare(const void *a, const void *b) {
    return *(const int *)a - *(const int *)b;
}
int main(void) {
    int v[] = {9, 1, 7, 2};
    qsort(v, 4, sizeof(int), compare);
    if (v[0] != 1 || v[1] != 2 || v[2] != 7 || v[3] != 9)
        return 14;
    puts("callback:sorted");
    return 0;
}
