/* SPDX-License-Identifier: MIT -- exercise the public C ABI from C++. */
#include <arpa/inet.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
extern "C" int main() {
    char text[INET6_ADDRSTRLEN];
    const unsigned char ipv4[] = {192, 0, 2, 7};
    if (inet_ntop(AF_INET, ipv4, text, sizeof(text)) != text || strcmp(text, "192.0.2.7"))
        return 1;
    in6_addr ipv6 = {};
    ipv6.s6_addr[15] = 1;
    if (inet_ntop(AF_INET6, &ipv6, text, sizeof(text)) != text || strcmp(text, "::1"))
        return 2;
    errno = 0;
    if (inet_ntop(AF_INET6, &ipv6, text, 1) || errno != ENOSPC)
        return 3;
    errno = 0;
    if (inet_ntop(-1, &ipv6, text, sizeof(text)) || errno != EAFNOSUPPORT)
        return 4;
    puts("inet-ntop-cxx:Darwin IPv4 IPv6 errors C linkage");
    return 0;
}
