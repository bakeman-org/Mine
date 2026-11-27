/* SPDX-License-Identifier: MIT -- private native renderer completion protocol. */
#pragma once
#include <errno.h>
#include <stdint.h>
#include <sys/stat.h>
#include <unistd.h>
#define MINE_RENDER_RESULT_ARGUMENT "--mine-result-v1"
#define MINE_RENDER_RESULT_FD 3
#define MINE_RENDER_RESULT_MAGIC UINT32_C(0x4d525231)
struct mine_render_result {
    uint32_t magic;
    int32_t status;
    uint64_t bytes;
};
/* The data file is complete before this record is sent. A guest SIGCHLD
 * handler can reap the helper, so its wait status is not the sole response. */
static inline int mine_render_complete(int status) {
    struct stat output;
    struct mine_render_result result = {MINE_RENDER_RESULT_MAGIC, status, 0};
    if (fstat(STDOUT_FILENO, &output) || output.st_size < 0)
        result.status = 3;
    else
        result.bytes = (uint64_t)output.st_size;
    const char *data = (const char *)&result;
    size_t used = 0;
    while (used < sizeof(result)) {
        ssize_t count = write(MINE_RENDER_RESULT_FD, data + used, sizeof(result) - used);
        if (count < 0 && errno == EINTR)
            continue;
        if (count <= 0)
            return 3;
        used += (size_t)count;
    }
    return result.status;
}
