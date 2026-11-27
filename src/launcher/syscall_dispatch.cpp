// SPDX-License-Identifier: MIT
// Independent private implementation using the documented Linux SUD ABI.
#include "syscall_dispatch.hpp"
#include "supervised_identity.hpp"
#include "native_arena.h"
#include <fcntl.h>
#include <sys/mman.h>
#include "supervisor.hpp"
#include "common.hpp"
#include "../bridge/signals.hpp"
#include "../bridge/vm.hpp"
#include <atomic>
#include <array>
#include <pthread.h>
#include <cerrno>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <dlfcn.h>
#include <elf.h>
#include <link.h>
#include <map>
#include <string>
#include <tuple>
#include <vector>
#include <linux/audit.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <ucontext.h>
#include <unistd.h>
#ifndef PR_SET_SYSCALL_USER_DISPATCH
#define PR_SET_SYSCALL_USER_DISPATCH 59
#endif
#ifndef PR_SYS_DISPATCH_EXCLUSIVE_ON
#define PR_SYS_DISPATCH_EXCLUSIVE_ON 1
#endif
#ifndef SYS_USER_DISPATCH
#define SYS_USER_DISPATCH 2
#endif
namespace mine {
namespace {
bool selected=false,original_stkflt_blocked=false;
thread_local bool initial_physical=false;
SudMetrics*metrics=nullptr;
bool count_metrics=false;
void *profile_storage=nullptr;
bool profile_return_candidates=false;
struct ProfileImage { uintptr_t start,end,base;std::string path; };
std::vector<ProfileImage> profile_images;
void profile_prepare(){
 if(profile_storage){mine_native_profile_initialize(nullptr);::munmap(profile_storage,mine_native_profile_size());profile_storage=nullptr;}
 profile_images.clear();
 profile_return_candidates=false;mine_native_profile_set_return(0);
 const char*option=std::getenv("MINE_NATIVE_TRAP_PROFILE");
 if(!selected||!option||std::strcmp(option,"1"))return;
 profile_storage=::mmap(nullptr,mine_native_profile_size(),PROT_READ|PROT_WRITE,MAP_SHARED|MAP_ANONYMOUS,-1,0);
 if(profile_storage==MAP_FAILED){profile_storage=nullptr;throw Error("sud_profile_memory",std::strerror(errno),"host");}
 mine_native_profile_initialize(profile_storage);
 const char*returns=std::getenv("MINE_NATIVE_TRAP_RETURN");
 profile_return_candidates=returns&&!std::strcmp(returns,"1");
 mine_native_profile_set_return(profile_return_candidates);
 // Only inherited ELF mappings are known to this supervising parent. A DSO
 // loaded later by the child remains unresolved, with all raw PCs retained.
 ::dl_iterate_phdr([](dl_phdr_info*info,size_t,void*){
  std::string path=info->dlpi_name;
  if(path.empty()){char executable[4096];ssize_t n=::readlink("/proc/self/exe",executable,sizeof executable);if(n>0)path.assign(executable,size_t(n));}
  for(unsigned i=0;i<info->dlpi_phnum;++i){const auto&ph=info->dlpi_phdr[i];
   if(ph.p_type==PT_LOAD&&(ph.p_flags&PF_X))profile_images.push_back({info->dlpi_addr+ph.p_vaddr,info->dlpi_addr+ph.p_vaddr+ph.p_memsz,info->dlpi_addr,path});
  }
  return 0;
 },nullptr);
}
void profile_address(uint64_t address){
 const ProfileImage*image=nullptr;
 for(const auto&candidate:profile_images)if(address>=candidate.start&&address<candidate.end){image=&candidate;break;}
 std::fprintf(stderr,"{\"address\":\"0x%llx\"",(unsigned long long)address);
 if(image){
  std::fprintf(stderr,",\"resolution\":\"inherited_elf_mapping\",\"dso\":%s,\"dso_base\":\"0x%llx\",\"dso_offset\":\"0x%llx\"",json(image->path).c_str(),(unsigned long long)image->base,(unsigned long long)(address-image->base));
  Dl_info symbol{};
  if(::dladdr(reinterpret_cast<void*>(address),&symbol)&&reinterpret_cast<uintptr_t>(symbol.dli_fbase)==image->base&&symbol.dli_sname)
   std::fprintf(stderr,",\"symbol\":%s,\"symbol_offset\":\"0x%llx\"",json(symbol.dli_sname).c_str(),(unsigned long long)(address-reinterpret_cast<uintptr_t>(symbol.dli_saddr)));
 }else std::fputs(",\"resolution\":\"unresolved_in_parent\"",stderr);
 std::fputc('}',stderr);
}
void profile_report(){
 if(!profile_storage)return;
 // waitpid has completed; every child thread is dead before these reads.
 auto summary=mine_native_profile_summary();
 using Key=std::tuple<uint64_t,uint64_t,uint64_t,uint64_t,int64_t>;
 std::map<Key,uint64_t> rows;uint64_t site_total=0,nr_total=summary.other_numbers;
 for(unsigned i=0;i<MINE_NATIVE_PROFILE_SLOTS;++i){MineNativeProfileRow row{};if(mine_native_profile_row(i,&row)){rows[{row.number,row.continuation,row.kernel_address,row.stack_word,row.stack_read_result}]+=row.count;site_total+=row.count;}}
 for(unsigned i=0;i<MINE_NATIVE_PROFILE_NUMBERS;++i)nr_total+=mine_native_profile_number(i);
 std::fprintf(stderr,"{\"event\":\"native_trap_profile\",\"version\":%u,\"resolution_scope\":\"pre_fork_inherited_ELF_only\",\"total\":%llu,\"native_traps\":%llu,\"nr_total\":%llu,\"site_total\":%llu,\"site_overflow\":%llu,\"other_numbers\":%llu,\"site_capacity\":%u,\"probe_limit\":32,\"totals_equal\":%s,\"numbers\":[",
  profile_return_candidates?2u:1u,
  (unsigned long long)summary.total,(unsigned long long)metrics->native_calls.load(),(unsigned long long)nr_total,(unsigned long long)site_total,(unsigned long long)summary.overflow,(unsigned long long)summary.other_numbers,unsigned(MINE_NATIVE_PROFILE_SLOTS),
  summary.total==metrics->native_calls.load()&&summary.total==nr_total&&summary.total==site_total+summary.overflow?"true":"false");
 bool first=true;
 for(unsigned i=0;i<MINE_NATIVE_PROFILE_NUMBERS;++i){auto count=mine_native_profile_number(i);if(count){std::fprintf(stderr,"%s{\"nr\":%u,\"count\":%llu}",first?"":",",i,(unsigned long long)count);first=false;}}
 std::fprintf(stderr,"],\"stack_candidate_enabled\":%s,\"stack_read_attempts\":%llu,\"stack_read_failures\":%llu,\"sites\":[",profile_return_candidates?"true":"false",(unsigned long long)summary.stack_reads,(unsigned long long)summary.stack_read_failures);first=true;
 for(const auto&entry:rows){auto [number,continuation,kernel_address,stack_word,stack_read_result]=entry.first;
  std::fprintf(stderr,"%s{\"nr\":%llu,\"count\":%llu,\"continuation\":",first?"":",",(unsigned long long)number,(unsigned long long)entry.second);first=false;profile_address(continuation);
  // The existing x86_64 classifier uses RIP-2 as the syscall instruction PC.
  std::fputs(",\"instruction_ip\":",stderr);profile_address(continuation>=2?continuation-2:0);
  std::fputs(",\"kernel_call_addr\":",stderr);profile_address(kernel_address);
  if(profile_return_candidates){
   const char*status=stack_read_result==8?"read_8_bytes_unverified":stack_read_result==INT64_MIN?"no_attach_pid":stack_read_result<0?"unreadable":"short_read";
   std::fprintf(stderr,",\"stack_read_status\":\"%s\",\"stack_read_result\":%lld,\"stack_word_candidate\":",status,(long long)stack_read_result);profile_address(stack_word);
  }
  std::fputc('}',stderr);
 }
 std::fputs("]}\n",stderr);
 mine_native_profile_initialize(nullptr);mine_native_profile_set_return(0);::munmap(profile_storage,mine_native_profile_size());profile_storage=nullptr;profile_images.clear();profile_return_candidates=false;
}
struct Message {
 char data[640];unsigned count=0;
 void text(const char*s){while(*s&&count<sizeof data)data[count++]=*s++;}
 void number(uint64_t v,unsigned base=10){char reverse[32];unsigned n=0;do{unsigned d=v%base;reverse[n++]=d<10?'0'+d:'a'+d-10;v/=base;}while(v);while(n&&count<sizeof data)data[count++]=reverse[--n];}
 void emit(){mine_arena_syscall(SYS_write,2,(long)data,count,0,0,0);}
};
int guest_role(uint64_t pc){return sud_guest_pc(pc);}
void event(int kind){if(!count_metrics)return;if(kind==0){metrics->native_calls.fetch_add(1,std::memory_order_relaxed);metrics->native_relayed.fetch_add(1,std::memory_order_relaxed);}else if(kind==1)metrics->guest_calls.fetch_add(1,std::memory_order_relaxed);else if(kind==3)metrics->native_bridge_direct_attempts.fetch_add(1,std::memory_order_relaxed);else metrics->external_signals.fetch_add(1,std::memory_order_relaxed);}
void guest_dispatch(void*context){
 auto*uc=static_cast<ucontext_t*>(context);auto*r=uc->uc_mcontext.gregs;long call=r[REG_RAX];
 switch(call){case 0x2000001:call=SYS_exit_group;break;case 0x2000003:call=SYS_read;break;case 0x2000004:call=SYS_write;break;case 0x2000006:call=SYS_close;break;case 0x2000014:call=SYS_getpid;break;
 default:{Message m;m.text("{\"event\":\"unsupported_syscall\",\"category\":\"unsupported\",\"darwin_number\":");m.number(call);m.text(",\"result\":\"ENOSYS\"}\n");m.emit();call=-1;break;}}
 // Range pin has been released. This existing Guest ABI relay permits Guest
 // signal callbacks to reenter without ever allowing arbitrary Native text.
 uint64_t mask;std::memcpy(&mask,&uc->uc_sigmask,8);mask&=~(1ull<<(SIGSYS-1));
 if(mine_arena_syscall(SYS_rt_sigprocmask,SIG_SETMASK,(long)&mask,0,8,0,0))mine_arena_syscall(SYS_exit_group,125,0,0,0,0,0);
 long value=call<0?-ENOSYS:mine_arena_syscall(call,r[REG_RDI],r[REG_RSI],r[REG_RDX],r[REG_R10],r[REG_R8],r[REG_R9]);
 if(value<0&&value>=-4095){r[REG_RAX]=darwin_errno(-value);r[REG_EFL]|=1;}else{r[REG_RAX]=value;r[REG_EFL]&=~greg_t(1);}
}
}
void sud_set_metrics(SudMetrics*value,size_t){
 metrics=value;profile_prepare();
 // Diagnostics must not make every production syscall contend on a shared
 // cache line. Profiling explicitly requests the same exact counters.
 count_metrics=std::getenv("MINE_SUD_METRICS")||profile_storage;
}
bool sud_original_stkflt_blocked(){return original_stkflt_blocked;}
bool sud_enabled(){return selected;}
bool sud_inclusive(){return mine_arena_inclusive()!=0;}
void sud_select(bool value){selected=value;}
void sud_thread_enter(){
 if(!selected||mine_arena_attached())return;
 int error=mine_arena_enter(initial_physical);initial_physical=false;
 if(error)throw Error("sud_unavailable",std::strerror(error),"host");
 if(count_metrics)metrics->thread_setups.fetch_add(1,std::memory_order_relaxed);
}
void sud_thread_leave(){if(selected)mine_arena_leave();}
void sud_thread_retire(){if(selected)mine_arena_retire();}
int sud_supervisor_identity(int child, uint64_t parent_start) {
    SudIdentity identity{sud_identity_magic,sizeof(SudIdentity),1,::getpid(),child,
        parent_start,supervised_start_ticks(child)};
    if(!identity.parent_start || !identity.child_start)
        throw Error("sud_identity","cannot read process birth identity","host");
    int identity_fd=::memfd_create(sud_identity_name,MFD_CLOEXEC|MFD_ALLOW_SEALING);
    if(identity_fd<0 || ::write(identity_fd,&identity,sizeof(identity))!=sizeof(identity) ||
       ::fcntl(identity_fd,F_ADD_SEALS,F_SEAL_WRITE|F_SEAL_GROW|F_SEAL_SHRINK|F_SEAL_SEAL))
        {int error=errno;if(identity_fd>=0)::close(identity_fd);throw Error("sud_identity",std::strerror(error),"host");}
    return identity_fd;
}
void sud_process_begin(){
 struct sigaction previous{};sigset_t pending,inherited;
 if(sigpending(&pending)||pthread_sigmask(SIG_SETMASK,nullptr,&inherited))throw Error("sud_signal_state","cannot inspect inherited native signal state","host");
 if(sigismember(&pending,SIGSTKFLT)==1||sigaction(SIGSTKFLT,nullptr,&previous)||previous.sa_handler!=SIG_DFL)throw Error("sud_signal_conflict","SIGSTKFLT already owned or pending","host");
 if(sigaction(SIGSYS,nullptr,&previous)||(previous.sa_handler!=SIG_DFL&&previous.sa_handler!=SIG_IGN))throw Error("sud_signal_conflict","SIGSYS already owned","host");
 original_stkflt_blocked=sigismember(&inherited,SIGSTKFLT)==1;
 if(sigismember(&inherited,SIGSYS)==1)sigaddset(&inherited,SIGSTKFLT);else sigdelset(&inherited,SIGSTKFLT);
 bool blocks=sigismember(&previous.sa_mask,SIGSYS)==1;sigdelset(&previous.sa_mask,SIGSYS);sigdelset(&previous.sa_mask,SIGSTKFLT);if(blocks)sigaddset(&previous.sa_mask,SIGSTKFLT);
 sigaddset(&inherited,SIGSYS);
 if(pthread_sigmask(SIG_SETMASK,&inherited,nullptr)||sigaction(SIGSTKFLT,&previous,nullptr))throw Error("sud_signal_state","cannot migrate inherited SIGSYS state","host");
 uintptr_t guest_base=0,guest_size=0;
 if(prepare_guest_arena(&guest_base,&guest_size))mine_arena_use_inclusive(guest_base,guest_size);
 int error=mine_arena_initialize(guest_role,guest_dispatch,event,original_stkflt_blocked);
 if(error)throw Error("sud_arena_setup",std::strerror(error),"host");
 metrics->libc_start.store(mine_arena_address());metrics->libc_bytes.store(mine_arena_size());
 initial_physical=true;sud_thread_enter();
}
void sud_report() {
    if(std::getenv("MINE_SUD_METRICS")){
    std::fprintf(stderr,"{\"event\":\"sud_metrics\",\"guest_calls\":%llu,\"native_traps\":%llu,\"native_relays\":%llu,\"external_sigsys\":%llu,\"thread_setups\":%llu,\"arena_start\":\"0x%llx\",\"arena_bytes\":%llu,\"native_bridge_direct_attempts\":%llu}\n",
        (unsigned long long)metrics->guest_calls.load(),(unsigned long long)metrics->native_calls.load(),
        (unsigned long long)metrics->native_relayed.load(),
        (unsigned long long)metrics->external_signals.load(),(unsigned long long)metrics->thread_setups.load(),
        (unsigned long long)metrics->libc_start.load(),(unsigned long long)metrics->libc_bytes.load(),
        (unsigned long long)metrics->native_bridge_direct_attempts.load());}
    profile_report();
}
}
