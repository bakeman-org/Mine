/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
#include <errno.h>
#include <execinfo.h>
#include <libunwind.h>
#include <mach-o/dyld_priv.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

__attribute__((noinline)) int backtrace(void **buffer, int capacity) {
    if (capacity <= 0)
        return 0;
    unw_context_t context;
    unw_cursor_t cursor;
    if (unw_getcontext(&context) || unw_init_local(&cursor, &context))
        return 0;
    int count = 0;
    while (count < capacity && unw_step(&cursor) > 0) {
        unw_word_t pc;
        if (unw_get_reg(&cursor, UNW_REG_IP, &pc) || !pc ||
            !dyld_image_header_containing_address((void *)pc))
            break; // Host ELF frames are outside the guest's unwind domain.
        buffer[count++] = (void *)pc;
    }
    return count;
}
static int format_frame(char *output, size_t size, int index, const void *pc, const Dl_info *info) {
    char image[36] = "???";
    const char *symbol = "0x0";
    uintptr_t offset = (uintptr_t)pc;
    if (info->dli_fname) {
        const char *tail = strrchr(info->dli_fname, '/');
        strlcpy(image, tail ? tail + 1 : info->dli_fname, sizeof(image));
        symbol = image;
        offset -= (uintptr_t)info->dli_fbase;
    }
    if (info->dli_sname) {
        symbol = info->dli_sname;
        offset = (uintptr_t)pc - (uintptr_t)info->dli_saddr;
    }
    return snprintf(output, size, "%-4d%-35s 0x%016lx %s + %lu", index, image, (uintptr_t)pc,
                    symbol, offset);
}
char **backtrace_symbols(void *const *buffer, int count) {
    if (count < 0) {
        errno = EINVAL;
        return NULL;
    }
    if (!count)
        return malloc(0);
    Dl_info *info = calloc((size_t)count, sizeof(*info));
    if (!info)
        return NULL;
    size_t total = (size_t)count * sizeof(char *);
    for (int i = 0; i < count; ++i) {
        dladdr(buffer[i], info + i);
        int length = format_frame(NULL, 0, i, buffer[i], info + i);
        if (length < 0 || (size_t)length >= SIZE_MAX - total) {
            free(info);
            errno = length < 0 ? EILSEQ : ENOMEM;
            return NULL;
        }
        total += (size_t)length + 1;
    }
    char **result = malloc(total);
    if (result) {
        char *text = (char *)(result + count);
        for (int i = 0; i < count; ++i) {
            result[i] = text;
            int length =
                format_frame(text, total - (size_t)(text - (char *)result), i, buffer[i], info + i);
            if (length < 0) {
                free(result);
                result = NULL;
                break;
            }
            text += (size_t)length + 1;
        }
    }
    int saved = errno;
    free(info);
    errno = saved;
    return result;
}
void backtrace_symbols_fd(void *const *buffer, int count, int fd) {
    for (int i = 0; i < count; ++i) {
        char line[1025];
        Dl_info info = {0};
        dladdr(buffer[i], &info);
        int length = format_frame(line, sizeof(line) - 1, i, buffer[i], &info);
        if (length < 0)
            return;
        size_t used = (size_t)length < sizeof(line) - 2 ? (size_t)length : sizeof(line) - 2;
        line[used++] = '\n';
        size_t written = 0;
        while (written < used) {
            ssize_t n = write(fd, line + written, used - written);
            if (n < 0 && errno == EINTR)
                continue;
            if (n <= 0)
                return;
            written += (size_t)n;
        }
    }
}
