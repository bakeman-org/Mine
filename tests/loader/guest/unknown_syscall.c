int main(void) {
    long value;
    unsigned char error;
    __asm__ volatile("syscall; setc %1"
                     : "=a"(value), "=qm"(error)
                     : "a"(0x2007fffL)
                     : "rcx", "r11", "memory");
    return error && value == 78 ? 0 : 25;
}
