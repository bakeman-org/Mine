/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#include <mine/pdf_abi.h>
#include <errno.h>
#include <unistd.h>

static inline NSData *mine_read_text_descriptor(int fd, size_t length) {
    if (fd < 0) return nil;
    @try {
        NSMutableData *data = [NSMutableData dataWithLength:length];
        char *bytes = data.mutableBytes;
        size_t offset = 0;
        while (offset < length) {
            ssize_t count = read(fd, bytes + offset, length - offset);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) return nil;
            offset += (size_t)count;
        }
        return data;
    } @finally { close(fd); }
}

static inline NSData *mine_pdf_read_text(int handle, int index, size_t limit) {
    size_t length = 0;
    int fd = mine_pdf_text(handle, index, limit, &length);
    return mine_read_text_descriptor(fd, length);
}
