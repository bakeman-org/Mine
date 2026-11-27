/* SPDX-License-Identifier: MIT -- line input uses Mine's existing FILE adapter. */
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>

ssize_t getdelim(char **line, size_t *capacity, int delimiter, FILE *file) {
    if (!line || !capacity || !file) {
        errno = EINVAL;
        return -1;
    }
    size_t length = 0;
    ssize_t result = -1;
    flockfile(file);
    for (;;) {
        if (!*line || *capacity < length + 2) {
            size_t next = !*line || *capacity < 128 ? 128 : *capacity;
            if (next < length + 2)
                next = next > (size_t)SSIZE_MAX / 2 ? (size_t)SSIZE_MAX + 1 : next * 2;
            char *buffer = realloc(*line, next);
            if (!buffer)
                break;
            *line = buffer;
            *capacity = next;
        }
        int value = fgetc(file);
        if (value == EOF) {
            if (length && !ferror(file))
                result = (ssize_t)length;
            break;
        }
        (*line)[length++] = (char)value;
        if ((unsigned char)value == (unsigned char)delimiter) {
            result = (ssize_t)length;
            break;
        }
        if (length == (size_t)SSIZE_MAX) {
            errno = EOVERFLOW;
            break;
        }
    }
    if (*line && *capacity > length)
        (*line)[length] = 0;
    funlockfile(file);
    return result;
}

ssize_t getline(char **line, size_t *capacity, FILE *file) {
    return getdelim(line, capacity, '\n', file);
}
