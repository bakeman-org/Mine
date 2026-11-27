#include <mine/system.h>
int main(void) {
    const char text[] = "direct:darwin\n";
    long result;
    unsigned char error;
    __asm__ volatile("syscall; setc %1"
                     : "=a"(result), "=qm"(error)
                     : "a"(0x2000004L), "D"(1L), "S"(text), "d"(sizeof(text) - 1)
                     : "rcx", "r11", "memory");
    if (error || result != sizeof(text) - 1)
        return 23;
    __asm__ volatile("syscall; setc %1"
                     : "=a"(result), "=qm"(error)
                     : "a"(0x2000004L), "D"(-1L), "S"(text), "d"(1L)
                     : "rcx", "r11", "memory");
    return !error || result != 9 ? 24 : 0;
}
