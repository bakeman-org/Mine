/* SPDX-License-Identifier: MIT -- image deployment target drives the process ABI. */
#include <mine/guest_identity.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc,char **argv) {
    if(argc!=4)return 2;
    const struct mine_guest_identity *profile=mine_guest_identity_profile();
    unsigned major=(unsigned)atoi(argv[1]),minor=(unsigned)atoi(argv[2]);
    unsigned patch=(unsigned)atoi(argv[3]);
    if(profile->mac_major!=major||profile->mac_minor!=minor||profile->mac_patch!=patch)return 1;
    printf("{\"mac_major\":%u,\"mac_minor\":%u,\"mac_patch\":%u,\"darwin_major\":%u}\n",
           profile->mac_major,profile->mac_minor,profile->mac_patch,profile->darwin_major);
    return 0;
}
