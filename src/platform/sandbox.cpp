// SPDX-License-Identifier: MIT -- Named Darwin restrictions enforced by the Linux kernel.
#include <cerrno>
#include <cstdint>
#include <cstring>
#include <fcntl.h>
#include <dirent.h>
#include <cstdlib>
#include <sys/stat.h>
#include <linux/landlock.h>
#include <linux/prctl.h>
#include <seccomp.h>
#include <string>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <unistd.h>
namespace mine {
int darwin_errno(int);
namespace {
int writes(bool allowTemporary,const char *temp) {
#ifdef LANDLOCK_RESTRICT_SELF_TSYNC
    const int abi=syscall(SYS_landlock_create_ruleset,nullptr,0,LANDLOCK_CREATE_RULESET_VERSION);
    if(abi<0)return errno;
    if(abi<3)return ENOTSUP;
    struct landlock_ruleset_attr rules{};
    rules.handled_access_fs=LANDLOCK_ACCESS_FS_WRITE_FILE|LANDLOCK_ACCESS_FS_REMOVE_DIR|LANDLOCK_ACCESS_FS_REMOVE_FILE|
        LANDLOCK_ACCESS_FS_MAKE_CHAR|LANDLOCK_ACCESS_FS_MAKE_DIR|LANDLOCK_ACCESS_FS_MAKE_REG|LANDLOCK_ACCESS_FS_MAKE_SOCK|
        LANDLOCK_ACCESS_FS_MAKE_FIFO|LANDLOCK_ACCESS_FS_MAKE_BLOCK|LANDLOCK_ACCESS_FS_MAKE_SYM|LANDLOCK_ACCESS_FS_REFER|
        LANDLOCK_ACCESS_FS_TRUNCATE;
    int set=syscall(SYS_landlock_create_ruleset,&rules,sizeof(rules),0);if(set<0)return errno;
    int error=0;
    if(allowTemporary){
        const char *paths[]={"/var/tmp",temp&&*temp?temp:"/tmp"};
        for(const char *path:paths){
            if(path[0]!='/'){error=EINVAL;break;}
            int directory=open(path,O_PATH|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
            if(directory<0){error=errno;break;}
            struct landlock_path_beneath_attr allow{};allow.allowed_access=rules.handled_access_fs;allow.parent_fd=directory;
            if(syscall(SYS_landlock_add_rule,set,LANDLOCK_RULE_PATH_BENEATH,&allow,0)<0)error=errno;
            close(directory);if(error)break;
        }
    }
    if(!error && prctl(PR_SET_NO_NEW_PRIVS,1L,0L,0L,0L)<0)error=errno;
    if(!error && syscall(SYS_landlock_restrict_self,set,LANDLOCK_RESTRICT_SELF_TSYNC)<0)
        error=errno==EINVAL?ENOTSUP:errno;
    close(set);return error;
#else
    (void)allowTemporary;(void)temp;return ENOTSUP;
#endif
}
int network(bool all) {
    scmp_filter_ctx filter=seccomp_init(SCMP_ACT_ALLOW);
    if(!filter)return ENOMEM;
    int result=seccomp_attr_set(filter,SCMP_FLTATR_CTL_TSYNC,1);
    // A socket acquired before the restriction can use ordinary read/write.
    // The kernel filter cannot identify the descriptor type for those calls.
    // Decline the policy for processes with existing socket capabilities.
    DIR *files=opendir("/proc/self/fd");
    if(!files){int error=errno;seccomp_release(filter);return error;}
    bool socketOpen=false;
    while(dirent *entry=readdir(files)){
        char *end=nullptr;long fd=strtol(entry->d_name,&end,10);
        if(end==entry->d_name || *end || fd<0)continue;
        struct stat info{};
        if(fstat(static_cast<int>(fd),&info)==0 && S_ISSOCK(info.st_mode)){socketOpen=true;break;}
    }
    closedir(files);
    if(socketOpen){seccomp_release(filter);return ENOTSUP;}

    // Existing connected socket descriptors are capabilities already inherited
    // from the caller. Block both creation and reuse of internet connections for
    // the local-only profile unless the kernel can distinguish their family.
    if(!all){
        // Classic seccomp cannot inspect socket address pointers at connect().
        // Without a supervisor, pre-existing unconnected internet descriptors
        // could connect after applying this profile. Reject the weaker policy.
        seccomp_release(filter);return ENOTSUP;
    }
    const char *operations[]={"socket","socketpair","connect","bind","listen","accept","accept4","sendto","sendmsg","sendmmsg",
                               "recvfrom","recvmsg","recvmmsg","pidfd_getfd","io_uring_setup","io_uring_enter"};
    for(const char *name:operations) {
        int number=seccomp_syscall_resolve_name(name);
        if(!result && number!=__NR_SCMP_ERROR)result=seccomp_rule_add(filter,SCMP_ACT_ERRNO(EPERM),number,0);
    }
    if(!result)result=seccomp_load(filter);
    seccomp_release(filter);return result<0?-result:0;
}
int apply(int profile,const char *temporary) {
    int error=profile==1||profile==2?writes(profile==2,temporary):
              profile==3||profile==4?network(profile==4):ENOTSUP;
    return error?darwin_errno(error):0;
}
}
uintptr_t sandbox_symbol(const std::string &name){return name=="_mine_host_sandbox_profile"?reinterpret_cast<uintptr_t>(&apply):0;}
}
