/* SPDX-License-Identifier: MIT -- reuse the same system CSPRNG as Mine SecKey. */
#include <Security/SecRandom.h>
#include <Security/SecBase.h>
#include <stdlib.h>

const SecRandomRef kSecRandomDefault = NULL;

int SecRandomCopyBytes(SecRandomRef random, size_t count, void *bytes) {
    if (random != kSecRandomDefault || (count && !bytes))
        return errSecParam;
    if (count)
        arc4random_buf(bytes, count);
    return errSecSuccess;
}
