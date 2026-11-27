// SPDX-License-Identifier: MIT -- real XDG autostart configuration and Mine registrations.
#include "../../sdk/include/mine/login_items_abi.h"
#include "allocation.hpp"
#include "../launcher/bundle.hpp"
#include "loader.hpp"
#include "namespace_path.hpp"
#include <fcntl.h>
#include <sys/file.h>
#include <cstdio>
#include <cerrno>
#include <fstream>
#include <algorithm>
#include <glib.h>
#include <sys/stat.h>
#include <unistd.h>
#include <cstddef>
#include <cstring>
#include <filesystem>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>
namespace mine {
int darwin_errno(int);
namespace {
namespace fs=std::filesystem;
std::mutex mutations;
static_assert(sizeof(mine_login_item)==24&&offsetof(mine_login_item,resolution_error)==16);
struct Row {std::string source,target;int error=45;uint32_t flags=0;uint64_t order=0;};
struct Owned {uint64_t count=0;std::vector<void*> blocks;~Owned(){for(auto p:blocks)guest_free(p);}};
std::mutex ownersMutex;
std::map<mine_login_item*,std::unique_ptr<Owned>> owners;
std::vector<std::string> split(const std::string&s,char separator){std::vector<std::string> out;size_t at=0;while(at<=s.size()){auto end=s.find(separator,at);auto value=s.substr(at,end==std::string::npos?end:end-at);if(!value.empty())out.push_back(value);if(end==std::string::npos)break;at=end+1;}return out;}
std::string string(GKeyFile *key,const char*name){char*s=g_key_file_get_string(key,"Desktop Entry",name,nullptr);std::string result=s?s:"";g_free(s);return result;}
bool boolean(GKeyFile*key,const char*name,bool &value){value=false;if(!g_key_file_has_key(key,"Desktop Entry",name,nullptr))return true;GError*error=nullptr;value=g_key_file_get_boolean(key,"Desktop Entry",name,&error);bool ok=!error;g_clear_error(&error);return ok;}
int fileError(GError*error){if(error&&error->domain==G_FILE_ERROR){if(error->code==G_FILE_ERROR_ACCES)return 13;if(error->code==G_FILE_ERROR_NOENT)return 2;if(error->code==G_FILE_ERROR_NOMEM)return 12;}return 79;}
std::string executable(const std::string&name,const std::string&path){
    if(name.empty())return {};
    std::vector<fs::path> candidates;
    if(name[0]=='/')candidates.emplace_back(name);
    else if(name.find('/')==std::string::npos)for(const auto&directory:split(path,':'))candidates.emplace_back(fs::path(directory)/name);
    else return {};
    for(const auto&candidate:candidates){struct stat st{};if(!::stat(candidate.c_str(),&st)&&S_ISREG(st.st_mode)&&!::access(candidate.c_str(),X_OK)){std::error_code ec;auto real=fs::canonical(candidate,ec);if(!ec)return real.string();}}
    return {};
}

// The wrapper reuses the normal Mine CLI and its exact bundle resolver. The
// registration stores configuration, and its Exec really launches that target.
std::string quoteExec(const std::string &value) {
    std::string out="\"";
    for(char c:value) {
        if(c=='\n'||c=='\r'||!c)throw std::invalid_argument("newline in Exec token");
        if(c=='%')out+="%%";
        else {if(c=='\"'||c=='`'||c=='$'||c=='\\')out+='\\';out+=c;}
    }
    return out+'\"';
}
std::string execLine(const std::string &target,bool macho,bool hidden,
                     const std::string &launcher,const std::string &runtime,
                     const std::string &environment) {
    if(!macho)return quoteExec(target);
    std::string out;
    if(hidden)out=quoteExec(environment)+" "+quoteExec("MINE_LOGIN_ITEM_HIDDEN=1")+" ";
    return out+quoteExec(launcher)+" run --runtime "+quoteExec(runtime)+" "+quoteExec(target);
}
int targetKind(const std::string &target,bool &macho,bool &bundle) {
    std::error_code ec;auto status=fs::status(target,ec);
    if(ec)return darwin_errno(ec.value());
    bundle=fs::is_directory(status);fs::path resolved;
    try {resolved=bundle?application(target):fs::path(target);}
    catch(const Error&){return 22;}
    struct stat st{};
    if(::stat(resolved.c_str(),&st))return darwin_errno(errno);
    if(!S_ISREG(st.st_mode)||::access(resolved.c_str(),X_OK))return 13;
    uint32_t magic=0;std::ifstream stream(resolved,std::ios::binary);stream.read(reinterpret_cast<char*>(&magic),4);
    macho=magic==0xfeedfacf||magic==0xcffaedfe||magic==0xcafebabe||magic==0xbebafeca||magic==0xcafebabf||magic==0xbfbafeca;
    if(bundle&&!macho)return 45;
    return 0;
}
bool ownedEntry(GKeyFile *key,const fs::path &source,const std::string &home) {
    if(source.parent_path()!=fs::path(home)/"autostart")return false;
    auto id=string(key,"X-Mine-LoginItem-ID");
    if(!g_uuid_string_is_valid(id.c_str())||source.filename()!="mine-login-"+id+".desktop"||
       string(key,"X-Mine-LoginItem-Version")!="1")return false;
    auto target=string(key,"X-Mine-LoginItem-Target");
    bool hidden=false,macho=false;
    if(target.empty()||target[0]!='/'||!boolean(key,"X-Mine-LoginItem-Hidden",hidden)||
       !boolean(key,"X-Mine-LoginItem-MachO",macho))return false;
    try {
        return string(key,"Exec")==execLine(target,macho,hidden,string(key,"X-Mine-LoginItem-Launcher"),
                    string(key,"X-Mine-LoginItem-Runtime"),string(key,"X-Mine-LoginItem-Environment"));
    }catch(const std::invalid_argument&){return false;}
}

int records(const char*home,const char*dirs,const char*desktop,const char*path,std::vector<Row>&out){
    if(!home||home[0]!='/'||!dirs||!desktop||!path)return 22;
    if(!g_utf8_validate(home,-1,nullptr)||!g_utf8_validate(dirs,-1,nullptr)||!g_utf8_validate(desktop,-1,nullptr)||!g_utf8_validate(path,-1,nullptr))return 92;
    std::vector<fs::path> roots{fs::path(home)/"autostart"};for(const auto&d:split(dirs,':')){if(d[0]!='/')return 22;roots.emplace_back(fs::path(d)/"autostart");}
    std::map<std::string,fs::path> selected;
    for(const auto&root:roots){std::error_code ec;fs::directory_iterator iterator(root,ec),end;if(ec){if(ec==std::errc::no_such_file_or_directory)continue;return darwin_errno(ec.value());}for(;iterator!=end;iterator.increment(ec)){if(ec)return darwin_errno(ec.value());auto name=iterator->path().filename().string();if(name.ends_with(".desktop")){if(!g_utf8_validate(name.c_str(),-1,nullptr))return 92;selected.emplace(name,iterator->path());}}if(ec)return darwin_errno(ec.value());}
    const auto desktops=split(desktop,':');
    for(const auto&entry:selected){
        std::unique_ptr<GKeyFile,decltype(&g_key_file_unref)> key(g_key_file_new(),g_key_file_unref);GError*error=nullptr;
        if(!g_key_file_load_from_file(key.get(),entry.second.c_str(),G_KEY_FILE_NONE,&error)){int status=fileError(error);g_clear_error(&error);return status;}
        bool hidden=false;if(!boolean(key.get(),"Hidden",hidden))return 79;if(hidden)continue;
        if(string(key.get(),"Type")!="Application")return 79;
        bool only=g_key_file_has_key(key.get(),"Desktop Entry","OnlyShowIn",nullptr),notIn=g_key_file_has_key(key.get(),"Desktop Entry","NotShowIn",nullptr);if(only&&notIn)return 79;
        if(only||notIn){gsize count=0;GError*err=nullptr;gchar**values=g_key_file_get_string_list(key.get(),"Desktop Entry",only?"OnlyShowIn":"NotShowIn",&count,&err);if(err){g_clear_error(&err);g_strfreev(values);return 79;}bool match=false;for(gsize i=0;i<count;i++)for(const auto&d:desktops)if(d==values[i])match=true;g_strfreev(values);if((only&&!match)||(!only&&match))continue;}
        auto tryExec=string(key.get(),"TryExec");if(!tryExec.empty()&&executable(tryExec,path).empty())continue;
        Row row;row.source=entry.second.string();auto command=string(key.get(),"Exec");bool dbus=false;if(!boolean(key.get(),"DBusActivatable",dbus))return 79;
        // Desktop-specific conditions have unknown eligibility here. Preserve
        // an opaque item with ENOTSUP resolution, as for a complex Exec, while
        // keeping unrelated Mine registrations queryable. Known desktop and
        // TryExec exclusions above still remove definitely ineligible entries.
        if(g_key_file_has_key(key.get(),"Desktop Entry","X-GNOME-Autostart-enabled",nullptr)||g_key_file_has_key(key.get(),"Desktop Entry","X-KDE-autostart-condition",nullptr)||g_key_file_has_key(key.get(),"Desktop Entry","AutostartCondition",nullptr)){
            out.push_back(std::move(row));continue;
        }
        if(command.empty()&&!dbus)return 79;
        if(ownedEntry(key.get(),entry.second,home)) {
            row.target=string(key.get(),"X-Mine-LoginItem-Target");
            bool requestedHidden=false,macho=false,bundle=false;
            boolean(key.get(),"X-Mine-LoginItem-Hidden",requestedHidden);
            row.error=targetKind(row.target,macho,bundle);
            row.flags=MINE_LOGIN_HIDDEN_KNOWN|MINE_LOGIN_OWNED|
                (requestedHidden?MINE_LOGIN_HIDDEN:0)|(bundle?MINE_LOGIN_BUNDLE:0);
            row.order=g_key_file_get_uint64(key.get(),"Desktop Entry","X-Mine-LoginItem-Order",nullptr);
            out.push_back(std::move(row));continue;
        }
        // Conservative representable subset of Desktop Entry Exec syntax: one literal program,
        // optionally one complete double-quoted absolute path; no lost arguments/field codes.
        bool quoted=command.size()>1&&command.front()=='"'&&command.back()=='"';
        if(quoted)command=command.substr(1,command.size()-2);
        bool plain=!command.empty()&&command.find_first_of("%\\\"'`$|&;<>~()*?#\n\r\t")==std::string::npos;
        if(!quoted&&command.find(' ')!=std::string::npos)plain=false;
        if(quoted&&command.front()!='/')plain=false;
        if(plain){row.target=executable(command,path);row.error=row.target.empty()?2:0;}
        out.push_back(std::move(row));
    }
    std::stable_sort(out.begin(),out.end(),[](const Row&a,const Row&b){return a.order<b.order;});
    return 0;
}
char*copy(Owned&owner,const std::string&value){auto*p=static_cast<char*>(guest_malloc(value.size()+1));if(!p)throw std::bad_alloc();try{owner.blocks.push_back(p);}catch(...){guest_free(p);throw;}std::memcpy(p,value.c_str(),value.size()+1);return p;}
int read(const char*home,const char*dirs,const char*desktop,const char*path,mine_login_item**out,uint64_t*count){
    if(!out||!count)return 14;
    *out=nullptr;*count=0;
    try{std::vector<Row> rows;int status=records(home,dirs,desktop,path,rows);if(status)return status;if(rows.empty())return 0;
        auto owner=std::make_unique<Owned>();owner->count=rows.size();auto*result=static_cast<mine_login_item*>(guest_calloc(rows.size(),sizeof(mine_login_item)));if(!result)return 12;try{owner->blocks.push_back(result);}catch(...){guest_free(result);throw;}
        for(size_t i=0;i<rows.size();i++){result[i].source_path=copy(*owner,rows[i].source);if(!rows[i].target.empty())result[i].target_path=copy(*owner,rows[i].target);result[i].resolution_error=rows[i].error;result[i].flags=rows[i].flags;}
        {std::lock_guard lock(ownersMutex);owners.emplace(result,std::move(owner));}*out=result;*count=rows.size();return 0;
    }catch(const std::bad_alloc&){return 12;}catch(const fs::filesystem_error&e){return darwin_errno(e.code().value());}catch(...){return 5;}
}
int release(mine_login_item*items,uint64_t count){if(!items&&!count)return 0;std::lock_guard lock(ownersMutex);auto it=owners.find(items);if(it==owners.end()||it->second->count!=count)return 22;owners.erase(it);return 0;}

struct StateLock {
    int fd=-1,status=0;
    explicit StateLock(const char *home) {
        if(!home||home[0]!='/'||!g_utf8_validate(home,-1,nullptr)){status=22;return;}
        std::error_code ec;fs::create_directories(fs::path(home)/"autostart",ec);
        if(ec){status=darwin_errno(ec.value());return;}
        fs::create_directories(fs::path(home)/"mine",ec);
        if(ec){status=darwin_errno(ec.value());return;}
        fd=::open((fs::path(home)/"mine/login-items.lock").c_str(),O_RDWR|O_CREAT|O_CLOEXEC,0600);
        if(fd<0){status=darwin_errno(errno);return;}
        while(::flock(fd,LOCK_EX))if(errno!=EINTR){status=darwin_errno(errno);break;}
    }
    ~StateLock(){if(fd>=0)::close(fd);}
};
int syncDirectory(const fs::path &path) {
    int fd=::open(path.c_str(),O_RDONLY|O_DIRECTORY|O_CLOEXEC);
    if(fd<0)return darwin_errno(errno);
    int status=::fsync(fd)?darwin_errno(errno):0;::close(fd);return status;
}
int insertItem(const char *home,const char *dirs,const char *desktop,const char *path,
               const char *target,const char *display,int hidden,char **created) {
    if(!created)return 14;
    *created=nullptr;
    if(!home||!target||target[0]!='/'||(hidden!=0&&hidden!=1)||!display||
       !g_utf8_validate(target,-1,nullptr)||!g_utf8_validate(display,-1,nullptr))return 22;
    std::lock_guard guard(mutations);
    try {
        NamespacePath mappedTarget(target);
        if (mappedTarget.error()) return darwin_errno(mappedTarget.error());
        target = mappedTarget.get();
        bool macho=false,bundle=false;int status=targetKind(target,macho,bundle);
        if(status)return status;
        if(hidden&&!macho)return 45;
        if(macho&&!active_loader)return 45;
        StateLock lock(home);if(lock.status)return lock.status;
        std::vector<Row> rows;status=records(home,dirs,desktop,path,rows);if(status)return status;
        uint64_t order=1;for(const auto &row:rows){if(row.order==UINT64_MAX)return 84;order=std::max(order,row.order+1);}
        std::string launcher=macho?fs::canonical("/proc/self/exe").string():"";
        std::string runtime=macho?fs::canonical(active_loader->runtime).string():"";
        gchar *envRaw=hidden?g_find_program_in_path("env"):nullptr;
        std::string environment=envRaw?envRaw:"";g_free(envRaw);
        if(hidden&&environment.empty())return 2;
        gchar *idRaw=g_uuid_string_random();std::string id=idRaw;g_free(idRaw);
        fs::path file=fs::path(home)/"autostart"/("mine-login-"+id+".desktop");
        fs::path temporary=file;temporary+=".tmp";
        std::unique_ptr<GKeyFile,decltype(&g_key_file_unref)> key(g_key_file_new(),g_key_file_unref);
        auto set=[&](const char *name,const std::string &value){g_key_file_set_string(key.get(),"Desktop Entry",name,value.c_str());};
        set("Type","Application");set("Name",*display?display:fs::path(target).filename().string());
        set("Exec",execLine(target,macho,hidden,launcher,runtime,environment));
        set("TryExec",macho?launcher:target);set("X-Mine-LoginItem-Version","1");
        set("X-Mine-LoginItem-ID",id);set("X-Mine-LoginItem-Target",target);
        set("X-Mine-LoginItem-Launcher",launcher);set("X-Mine-LoginItem-Runtime",runtime);
        set("X-Mine-LoginItem-Environment",environment);
        g_key_file_set_boolean(key.get(),"Desktop Entry","Terminal",false);
        g_key_file_set_boolean(key.get(),"Desktop Entry","X-Mine-LoginItem-Hidden",hidden);
        g_key_file_set_boolean(key.get(),"Desktop Entry","X-Mine-LoginItem-MachO",macho);
        g_key_file_set_uint64(key.get(),"Desktop Entry","X-Mine-LoginItem-Order",order);
        gsize bytes=0;gchar *data=g_key_file_to_data(key.get(),&bytes,nullptr);
        int fd=::open(temporary.c_str(),O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,0600);
        if(fd<0){g_free(data);return darwin_errno(errno);}
        size_t done=0;
        while(done<bytes){ssize_t n=::write(fd,data+done,bytes-done);if(n<0&&errno==EINTR)continue;if(n<=0){status=darwin_errno(n<0?errno:EIO);break;}done+=size_t(n);}
        if(!status&&::fsync(fd))status=darwin_errno(errno);
        ::close(fd);g_free(data);
        if(!status&&::rename(temporary.c_str(),file.c_str()))status=darwin_errno(errno);
        if(status){::unlink(temporary.c_str());return status;}
        // The item is committed even if a later fsync reports an I/O error;
        // never report success unless the persistence barrier succeeds.
        status=syncDirectory(file.parent_path());if(status)return status;
        auto *result=static_cast<char*>(guest_malloc(file.string().size()+1));
        if(!result)return 12;
        std::memcpy(result,file.c_str(),file.string().size()+1);*created=result;return 0;
    }catch(const std::bad_alloc&){return 12;}catch(const std::invalid_argument&){return 22;}
     catch(const fs::filesystem_error&e){return darwin_errno(e.code().value());}catch(...){return 5;}
}
int removeItem(const char *home,const char *source,const char *expectedTarget) {
    if(!home||!source||!expectedTarget)return 22;
    std::lock_guard guard(mutations);
    try {
        if(fs::path(source).parent_path()!=fs::path(home)/"autostart")return 45;
        StateLock lock(home);if(lock.status)return lock.status;
        std::unique_ptr<GKeyFile,decltype(&g_key_file_unref)> key(g_key_file_new(),g_key_file_unref);GError *error=nullptr;
        if(!g_key_file_load_from_file(key.get(),source,G_KEY_FILE_NONE,&error)){int status=fileError(error);g_clear_error(&error);return status;}
        if(!ownedEntry(key.get(),source,home))return 45;
        if(string(key.get(),"X-Mine-LoginItem-Target")!=expectedTarget)return 35;
        if(::unlink(source))return darwin_errno(errno);
        return syncDirectory(fs::path(source).parent_path());
    }catch(const std::bad_alloc&){return 12;}catch(const fs::filesystem_error&e){return darwin_errno(e.code().value());}catch(...){return 5;}
}

uint64_t live(){std::lock_guard lock(ownersMutex);return owners.size();}
}
uintptr_t login_items_symbol(const std::string&name){
    if(name=="_mine_host_login_items_read")return reinterpret_cast<uintptr_t>(&read);
    if(name=="_mine_host_login_items_release")return reinterpret_cast<uintptr_t>(&release);
    if(name=="_mine_host_login_items_insert")return reinterpret_cast<uintptr_t>(&insertItem);
    if(name=="_mine_host_login_items_remove")return reinterpret_cast<uintptr_t>(&removeItem);
    if(name=="_mine_host_login_items_live")return reinterpret_cast<uintptr_t>(&live);
    return 0;
}
}
