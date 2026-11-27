/* SPDX-License-Identifier: MIT -- public randomization ABI. */
#pragma once
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef const struct __SecRandom *SecRandomRef;
extern const SecRandomRef kSecRandomDefault;
int SecRandomCopyBytes(SecRandomRef random, size_t count, void *bytes);
#ifdef __cplusplus
}
#endif
