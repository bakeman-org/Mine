/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#include <bzlib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xar/xar.h>
#include <zlib.h>
int main(int argc, char **argv) {
    CHECK(argc == 5);
    char bytes[80] = {0};
    int error = 0;
    FILE *file = fopen(argv[1], "rb");
    CHECK(file);
    BZFILE *bz = BZ2_bzReadOpen(&error, file, 0, 0, NULL, 0);
    CHECK(bz && error == BZ_OK);
    CHECK(BZ2_bzRead(&error, bz, bytes, sizeof(bytes)) == 11 && error == BZ_STREAM_END);
    BZ2_bzReadClose(&error, bz);
    CHECK(error == BZ_OK && !strcmp(bytes, "testpayload"));
    fclose(file);
    gzFile gz = gzopen(argv[2], "rb");
    CHECK(gz);
    memset(bytes, 0, sizeof(bytes));
    CHECK(gzread(gz, bytes, sizeof(bytes)) == 11 && !strcmp(bytes, "testpayload"));
    CHECK(gzclose(gz) == Z_OK);
    xar_t archive = xar_open(argv[3], READ);
    CHECK(archive);
    xar_subdoc_t doc = xar_subdoc_first(archive);
    CHECK(doc && !xar_subdoc_next(doc) && !strcmp(xar_subdoc_name(doc), "delta"));
    const char *value = NULL;
    CHECK(!xar_subdoc_prop_get(doc, "major-version", &value) && value && !strcmp(value, "2"));
    xar_iter_t iter = xar_iter_new();
    CHECK(iter);
    xar_file_t entry = xar_file_first(archive, iter);
    CHECK(entry);
    char *path = xar_get_path(entry);
    CHECK(path && !strcmp(path, "payload"));
    free(path);
    CHECK(!xar_prop_get(entry, "type", &value) && !strcmp(value, "file"));
    CHECK(!xar_extract_tofile(archive, entry, argv[4]));
    CHECK(!xar_file_next(iter));
    xar_iter_free(iter);
    CHECK(!xar_close(archive));
    puts("archives:bzip2 gzip xar metadata and extraction");
    return 0;
}
