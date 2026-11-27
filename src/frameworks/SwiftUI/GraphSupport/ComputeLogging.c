/* SPDX-License-Identifier: MIT */
#include <platform/log.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
struct MineComputeLog {char *subsystem,*category;};
platform_log_t platform_log_create(const char *subsystem,const char *category) {
    platform_log_t log=malloc(sizeof(*log));if(!log)abort();
    log->subsystem=strdup(subsystem?subsystem:"");log->category=strdup(category?category:"");return log;
}
void mine_compute_log(platform_log_t log,const char *level,const char *format,...) {
    fprintf(stderr,"[%s:%s] %s: ",log->subsystem,log->category,level);
    va_list args;va_start(args,format);vfprintf(stderr,format,args);va_end(args);fputc('\n',stderr);
}

#include <errno.h>
void mine_compute_perror(const char *prefix) {
    int saved=errno;
    if(prefix&&*prefix)fprintf(stderr,"%s: %s\n",prefix,strerror(saved));
    else fprintf(stderr,"%s\n",strerror(saved));
    errno=saved;
}
