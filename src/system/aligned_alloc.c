/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <stdlib.h>

void *aligned_alloc(size_t alignment, size_t size) {
    if (!alignment || (alignment & (alignment - 1)) || size % alignment) {
        errno = EINVAL;
        return NULL;
    }
    void *result = NULL;
    int error = posix_memalign(&result, alignment < sizeof(void *) ? sizeof(void *) : alignment, size);
    if (error)
        errno = error;
    return result;
}
