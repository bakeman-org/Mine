/* SPDX-License-Identifier: MIT */
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unicode/uclean.h>
#include <unicode/ucnv.h>
#include <unicode/unorm2.h>
#include <unicode/unum.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "icu-threads:%d: %s\n", __LINE__, #x);                                 \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static pthread_mutex_t start_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t start_changed = PTHREAD_COND_INITIALIZER;
static int ready;
static void *worker(void *argument) {
    (void)argument;
    REQUIRE(!pthread_mutex_lock(&start_lock));
    if (++ready == 6)
        REQUIRE(!pthread_cond_broadcast(&start_changed));
    while (ready != 6)
        REQUIRE(!pthread_cond_wait(&start_changed, &start_lock));
    REQUIRE(!pthread_mutex_unlock(&start_lock));
    UErrorCode error = U_ZERO_ERROR;
    u_init(&error);
    REQUIRE(U_SUCCESS(error));
    const UNormalizer2 *normalizer = unorm2_getNFCInstance(&error);
    UConverter *converter = ucnv_open("windows-1252", &error);
    UNumberFormat *format = unum_open(UNUM_DECIMAL, NULL, 0, "en_US", NULL, &error);
    REQUIRE(normalizer && converter && format && U_SUCCESS(error));
    for (int i = 0; i < 80; ++i) {
        UChar out[32], source[] = {'A', 0x30a};
        REQUIRE(unorm2_normalize(normalizer, source, 2, out, 32, &error) == 1 && out[0] == 0xc5);
        REQUIRE(ucnv_toUChars(converter, out, 32, "\x80", 1, &error) == 1 && out[0] == 0x20ac);
        REQUIRE(unum_formatInt64(format, 123456789, out, 32, NULL, &error) == 11 &&
                U_SUCCESS(error));
    }
    unum_close(format);
    ucnv_close(converter);
    return NULL;
}
int main(void) {
    pthread_t workers[6];
    for (int i = 0; i < 6; ++i)
        REQUIRE(!pthread_create(workers + i, NULL, worker, NULL));
    for (int i = 0; i < 6; ++i)
        REQUIRE(!pthread_join(workers[i], NULL));
    REQUIRE(!pthread_cond_destroy(&start_changed));
    REQUIRE(!pthread_mutex_destroy(&start_lock));
    u_cleanup();
    UErrorCode error = U_ZERO_ERROR;
    u_init(&error);
    REQUIRE(U_SUCCESS(error) && unorm2_getNFCInstance(&error) && U_SUCCESS(error));
    u_cleanup();
    puts("icu-threads:concurrent-first-use converters formats normalization cleanup-reinitialize");
    return 0;
}
