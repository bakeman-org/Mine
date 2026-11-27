/* SPDX-License-Identifier: MIT -- reuse the locked curl ISC parser for TLS IP names. */
#include "inet_bridge.h"
extern int curlx_inet_pton(int,const char *,void *);
int mine_curl_inet_pton(int family,const char *text,void *address) {
    return curlx_inet_pton(family,text,address);
}
