/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "thread-names:%d\n", __LINE__);                                        \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
static unsigned ready, release;
static void *worker(void *argument) {
    char name[64];
    REQUIRE(pthread_is_threaded_np());
    REQUIRE(!pthread_getname_np(pthread_self(), name, sizeof(name)) && !*name);
    REQUIRE(!pthread_setname_np(argument));
    __atomic_add_fetch(&ready, 1, __ATOMIC_RELEASE);
    while (!__atomic_load_n(&release, __ATOMIC_ACQUIRE))
        sched_yield();
    REQUIRE(!pthread_getname_np(pthread_self(), name, sizeof(name)) && !strcmp(name, argument));
    return NULL;
}
int main(void) {
    REQUIRE(!pthread_is_threaded_np());
    pthread_t invalid;
    REQUIRE(pthread_create(&invalid, NULL, NULL, NULL) == EINVAL && !pthread_is_threaded_np());
    char name[65], output[80];
    memset(name, 'a', 63);
    name[63] = 0;
    REQUIRE(!pthread_setname_np(name));
    memset(output, '!', sizeof(output));
    REQUIRE(!pthread_getname_np(pthread_self(), output, 64) && !strcmp(output, name) &&
            output[64] == '!');
    REQUIRE(!pthread_getname_np(pthread_self(), output, 4) && !strcmp(output, "aaa") &&
            output[4] == 'a');
    REQUIRE(!pthread_getname_np(pthread_self(), output, 1) && !output[0]);
    REQUIRE(!pthread_getname_np(pthread_self(), NULL, 0));
    name[63] = 'a';
    name[64] = 0;
    REQUIRE(pthread_setname_np(name) == -1 && errno == ENAMETOOLONG);
    REQUIRE(!pthread_getname_np(pthread_self(), output, sizeof(output)) && strlen(output) == 63);
    int fd = open("/proc/thread-self/comm", O_RDONLY);
    REQUIRE(fd >= 0 && read(fd, output, sizeof(output)) == 16 && !close(fd));
    REQUIRE(output[14] == 'a' && output[15] == '\n');
    REQUIRE(!pthread_setname_np(NULL));
    REQUIRE(!pthread_getname_np(pthread_self(), output, sizeof(output)) && !*output);
    pthread_t workers[2];
    REQUIRE(!pthread_create(workers, NULL, worker, "first-worker-name-longer-than-linux"));
    REQUIRE(!pthread_create(workers + 1, NULL, worker, "second-worker"));
    while (__atomic_load_n(&ready, __ATOMIC_ACQUIRE) != 2)
        sched_yield();
    REQUIRE(!pthread_getname_np(workers[0], output, sizeof(output)) &&
            !strcmp(output, "first-worker-name-longer-than-linux"));
    REQUIRE(!pthread_getname_np(workers[1], output, 7) && !strcmp(output, "second"));
    __atomic_store_n(&release, 1, __ATOMIC_RELEASE);
    REQUIRE(!pthread_join(workers[0], NULL) && !pthread_join(workers[1], NULL));
    REQUIRE(pthread_is_threaded_np());
    REQUIRE(pthread_getname_np(workers[0], output, sizeof(output)) == ESRCH);
    REQUIRE(pthread_getname_np(NULL, NULL, 0) == ESRCH);
    puts("threads:names63 truncation kernel-name identity ever-threaded");
    return 0;
}
