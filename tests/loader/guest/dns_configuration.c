/* SPDX-License-Identifier: MIT -- real namespace resolver ABI and notifications. */
#include <dnsinfo.h>
#include <dlfcn.h>
#include <notify.h>
#include <mine/resolver_abi.h>
#include <arpa/inet.h>
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/wait.h>
#include <unistd.h>

#define CHECK(expr) do { if(!(expr)) {fprintf(stderr,"dns-configuration:%d: %s (errno=%d)\n",__LINE__,#expr,errno);return 1;} } while(0)
_Static_assert(sizeof(dns_config_t)==48 && sizeof(dns_resolver_t)==96,"Darwin DNS LP64 sizes");
_Static_assert(offsetof(dns_config_t,resolver)==4 && offsetof(dns_resolver_t,nameserver)==12,
               "Darwin DNS pointer alignment");
static int writeConfiguration(const char *path,const char *text) {
    FILE *file=fopen(path,"w");
    if(!file)return 0;
    int okay=fputs(text,file)>=0;
    return !fclose(file) && okay;
}
static int readable(int fd,int ms) {
    fd_set set;FD_ZERO(&set);FD_SET(fd,&set);
    struct timeval timeout={ms/1000,(ms%1000)*1000};
    return select(fd+1,&set,NULL,NULL,&timeout);
}
int main(int argc,char **argv) {
    void *library=dlopen("/usr/lib/libSystem.dylib",RTLD_LAZY|RTLD_NOLOAD);
    CHECK(library);
    const char *(*key)(void)=dlsym(library,"dns_configuration_notify_key");
    dns_config_t *(*copy)(void)=dlsym(library,"dns_configuration_copy");
    void (*release)(dns_config_t *)=dlsym(library,"dns_configuration_free");
    CHECK(key && copy && release);
    CHECK(!strcmp(key(),"com.apple.system.SystemConfiguration.dns_configuration"));
    dns_config_t *first=copy(),*second=copy();
    CHECK(first && second && first!=second && first->generation && first->generation==second->generation);
    CHECK(first->version==DNSINFO_VERSION && first->n_resolver==1 && first->resolver &&
          !first->n_scoped_resolver && !first->n_service_specific_resolver);
    dns_resolver_t *resolver=first->resolver[0];
    struct mine_resolver_config native;
    CHECK(!mine_resolver_snapshot(&native) && resolver->n_nameserver==native.count &&
          resolver->search_order==DEFAULT_SEARCH_ORDER);
    for(int i=0;i<native.count;i++) {
        struct sockaddr *expected=(struct sockaddr *)native.servers[i];
        CHECK(!memcmp(resolver->nameserver[i],expected,expected->sa_len));
    }
    unsigned search=0;
    while(search<6 && native.search[search][0]) {
        CHECK(resolver->search && search<(unsigned)resolver->n_search &&
              !strcmp(resolver->search[search],native.search[search]));
        search++;
    }
    CHECK(search==(unsigned)resolver->n_search && resolver->n_sortaddr==native.sort_count);
    if(native.domain[0])CHECK(resolver->domain && !strcmp(resolver->domain,native.domain));
    CHECK(resolver->timeout==(unsigned)native.retrans && resolver->port==53);
    release(second);release(NULL);
    int token,fd,checkToken,changed;
    CHECK(!notify_register_file_descriptor(key(),&fd,0,&token) && fd>=0);
    CHECK(!notify_register_check(key(),&checkToken));
    CHECK(!notify_check(checkToken,&changed) && changed);
    CHECK(!notify_check(checkToken,&changed) && !changed);
    CHECK(!readable(fd,100));
    if(argc==2) {
        CHECK(native.count==2 && resolver->n_search==2 && !strcmp(resolver->search[0],"alpha.test"));
        dispatch_queue_t queue=dispatch_queue_create("mine.dns.configuration",DISPATCH_QUEUE_SERIAL);
        dispatch_semaphore_t semaphore=dispatch_semaphore_create(0);
        __block int deliveredToken=-1;
        int dispatchToken;
        CHECK(queue && semaphore && !notify_register_dispatch(key(),&dispatchToken,queue,^(int value){
            deliveredToken=value;dispatch_semaphore_signal(semaphore);
        }));
        const char *same="# comment-only change is not configuration\n"
            "nameserver 192.0.2.53\nnameserver 2001:db8::53\nsearch alpha.test beta.test\noptions timeout:2 attempts:3 ndots:2 rotate\n";
        CHECK(writeConfiguration(argv[1],same));
        CHECK(!readable(fd,1300));
        CHECK(!notify_check(checkToken,&changed) && !changed);
        CHECK(writeConfiguration(argv[1],"nameserver 198.51.100.53\nsearch gamma.test\noptions timeout:3 attempts:2 ndots:4\n"));
        CHECK(readable(fd,3000)==1);
        uint32_t message;
        CHECK(read(fd,&message,sizeof(message))==sizeof(message) && ntohl(message)==(unsigned)token);
        CHECK(!dispatch_semaphore_wait(semaphore,dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC)) && deliveredToken==dispatchToken);
        CHECK(!notify_check(checkToken,&changed) && changed);
        CHECK(!notify_check(checkToken,&changed) && !changed);
        second=copy();
        CHECK(second && second->generation>first->generation && second->resolver[0]->n_nameserver==1 &&
              second->resolver[0]->n_search==1 && !strcmp(second->resolver[0]->search[0],"gamma.test"));
        CHECK(resolver->n_nameserver==2 && !strcmp(resolver->search[0],"alpha.test"));
        release(second);
        CHECK(!readable(fd,1100));
        CHECK(notify_set_state(token,42)==NOTIFY_STATUS_NOT_AUTHORIZED);
        CHECK(notify_post(key())==NOTIFY_STATUS_NOT_AUTHORIZED);
        CHECK(!notify_cancel(dispatchToken));
        dispatch_release(semaphore);dispatch_release(queue);
    }
#if !defined(__arm64__)
    pid_t child=fork();
    CHECK(child>=0);
    if(!child) {dns_config_t *value=copy();if(!value)_exit(2);release(value);_exit(0);}
    int status;
    CHECK(waitpid(child,&status,0)==child && WIFEXITED(status) && !WEXITSTATUS(status));
#endif
    CHECK(!notify_cancel(token) && !notify_cancel(checkToken));
    release(first);dlclose(library);
    printf("dns-configuration: packed ABI real IPv4/IPv6 resolver owned snapshots stable generation %s %s\n",
           argc==2 ? "change/FD/dispatch/coalescing" : "FD registration",
#if defined(__arm64__)
           "fork=not-tested(ARM-runtime-unavailable)"
#else
           "fork=passed"
#endif
    );
    return 0;
}
