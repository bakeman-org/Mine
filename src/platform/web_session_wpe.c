/* SPDX-License-Identifier: MIT -- public WPEPlatform GPU browser helper. */
#define MINE_WEB_WPE 1
#include "web_session.c"
#include <limits.h>
#if !WEBKIT_CHECK_VERSION(2,54,0)
#error "Mine GPU browser requires public WPEPlatform 2.54 or newer"
#endif
int main(int argc,char **argv) {
    int result=mine_web_session_main(argc,argv);
    // Only initialization returns 1. No greeting or page input has been sent
    // then, so the ordinary GTK backend can take the same socket and options.
    if(result==1) {
        char helper[PATH_MAX];ssize_t size=readlink("/proc/self/exe",helper,sizeof(helper)-1);
        if(size>0&&size<(ssize_t)sizeof(helper)-1) {
            helper[size]=0;char *name=strrchr(helper,'/');
            if(name&&(size_t)(name+1-helper)+sizeof("mine-web-render")<=sizeof(helper)) {
                strcpy(name+1,"mine-web-render");argv[0]=helper;execv(helper,argv);
            }
        }
    }
    return result;
}
