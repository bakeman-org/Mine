#include <mine/system.h>
static void *worker(void *unused) {
    (void)unused;
    for (;;)
        pthread_self();
}
int main(void) {
    pthread_t thread;
    if (pthread_create(&thread, NULL, worker, NULL))
        return 54;
    puts("threads:process-exit");
    return 0;
}
