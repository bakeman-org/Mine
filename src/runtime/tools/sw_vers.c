/* SPDX-License-Identifier: MIT */
#include <mine/guest_identity.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    const struct mine_guest_identity *identity = mine_guest_identity_profile();
    char version[32];
    if (identity->mac_patch)
        snprintf(version, sizeof(version), "%u.%u.%u",
                 identity->mac_major, identity->mac_minor, identity->mac_patch);
    else
        snprintf(version, sizeof(version), "%u.%u", identity->mac_major, identity->mac_minor);

    if (argc == 1) {
        printf("ProductName:\t\tmacOS\nProductVersion:\t\t%s\nBuildVersion:\t\t%s\n",
               version, identity->build);
        return 0;
    }
    if (argc == 2 && argv[1][0] == '-') {
        const char *option = argv[1] + 1;
        if (*option == '-') ++option;
        if (!strcmp(option, "productName")) return puts("macOS") == EOF;
        if (!strcmp(option, "productVersion")) return puts(version) == EOF;
        if (!strcmp(option, "productVersionExtra")) return puts("") == EOF;
        if (!strcmp(option, "buildVersion")) return puts(identity->build) == EOF;
    }
    fputs("usage: sw_vers [-productName | -productVersion | -productVersionExtra | -buildVersion]\n",
          stderr);
    return 1;
}
