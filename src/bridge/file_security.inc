// SPDX-License-Identifier: MIT -- hold one inode across ownership, ACL and mode updates.
class SecurityFile {
    int fd=-1;
  public:
    struct stat status{};
    std::string reference;
    ~SecurityFile(){if(fd>=0)::close(fd);}
    int open(const char *path,unsigned nofollow) {
        if(!path || nofollow>1)return fail(EINVAL);
        NamespacePath name(path,AT_FDCWD,!nofollow);
        if(name.error())return fail(name.error());
        fd=::open(name.get(),O_PATH|O_CLOEXEC|(nofollow?O_NOFOLLOW:0));
        if(fd<0 || ::fstat(fd,&status)<0)return fail();
        reference="/proc/self/fd/"+std::to_string(fd);
        return 0;
    }
    int snapshot(mine_file_security &info,void *bytes,size_t size) const {
        info={MINE_SEC_OWNER|MINE_SEC_GROUP|MINE_SEC_MODE,status.st_uid,status.st_gid,
              uint32_t(status.st_mode&07777),0};
        if(S_ISLNK(status.st_mode))return 0;
        auto n=::getxattr(reference.c_str(),"system.posix_acl_access",bytes,size);
        if(n<0 && (errno==ENOTSUP || errno==EOPNOTSUPP))return 0;
        if(n<0 && errno!=ENODATA)return fail();
        info.fields|=MINE_SEC_ACL;
        if(n>0)info.acl_size=static_cast<uint32_t>(n);
        return 0;
    }
    int owner(uid_t uid,gid_t gid) const {
        if(S_ISLNK(status.st_mode))return ::fchownat(fd,"",uid,gid,AT_EMPTY_PATH|AT_SYMLINK_NOFOLLOW);
        return ::chown(reference.c_str(),uid,gid);
    }
    int acl(const void *bytes,size_t size) const {
        if(size)return ::setxattr(reference.c_str(),"system.posix_acl_access",bytes,size,0);
        if(::removexattr(reference.c_str(),"system.posix_acl_access")<0 && errno!=ENODATA)return -1;
        return 0;
    }
};
int host_file_security_read(const char *path,mine_file_security *out,void *bytes,size_t cap,unsigned nofollow) {
    if(!out || (cap&&!bytes))return fail(EINVAL);
    SecurityFile file;
    return file.open(path,nofollow)<0?-1:file.snapshot(*out,bytes,cap);
}
int host_file_security_write(const char *path,const mine_file_security *value,const void *bytes,unsigned nofollow) {
    if(!value || (value->fields&~(MINE_SEC_OWNER|MINE_SEC_GROUP|MINE_SEC_MODE|MINE_SEC_ACL)) ||
       value->acl_size>MINE_SEC_ACL_MAX || (value->acl_size&&!bytes) ||
       ((value->fields&MINE_SEC_MODE) && value->mode>07777))return fail(EINVAL);
    SecurityFile file;
    if(file.open(path,nofollow)<0)return -1;
    bool withACL=value->fields&MINE_SEC_ACL,withMode=value->fields&MINE_SEC_MODE;
    uint32_t previous=file.status.st_mode&07777;
    bool changeMode=withMode && previous!=value->mode;
    bool changeOwner=(value->fields&MINE_SEC_OWNER) && value->owner!=file.status.st_uid;
    bool changeGroup=(value->fields&MINE_SEC_GROUP) && value->group!=file.status.st_gid;
    if((changeOwner&&value->owner==UINT32_MAX)||(changeGroup&&value->group==UINT32_MAX))return fail(EINVAL);
    if(S_ISLNK(file.status.st_mode) && (changeMode || (withACL&&value->acl_size)))return fail(ENOTSUP);
    std::vector<unsigned char> previousACL;
    mine_file_security saved{};
    if(withACL && !S_ISLNK(file.status.st_mode)){
        previousACL.resize(MINE_SEC_ACL_MAX);
        if(file.snapshot(saved,previousACL.data(),previousACL.size()))return -1;
        if(!(saved.fields&MINE_SEC_ACL) && value->acl_size)return fail(ENOTSUP);
        withACL=saved.acl_size!=value->acl_size ||
            (saved.acl_size && std::memcmp(previousACL.data(),bytes,saved.acl_size));
    } else withACL=false;
    // Change the ACL before chmod so mode's group bits govern the POSIX ACL mask.
    if(withACL && file.acl(bytes,value->acl_size)<0)return fail();
    bool appliedMode=!S_ISLNK(file.status.st_mode) && withMode && (changeMode||withACL);
    int error=0;
    if(appliedMode && ::chmod(file.reference.c_str(),value->mode)<0)error=errno;
    if(!error && (changeOwner||changeGroup) && file.owner(changeOwner?value->owner:uid_t(-1),
        changeGroup?value->group:gid_t(-1))<0)error=errno;
    if(error){
        if(withACL)file.acl(previousACL.data(),saved.acl_size);
        if(appliedMode||withACL)::chmod(file.reference.c_str(),previous);
        return fail(error);
    }
    // chown may clear set-ID bits. Honor an explicit mode request after the ownership change.
    if((changeOwner||changeGroup) && withMode && (value->mode&06000) &&
       ::chmod(file.reference.c_str(),value->mode)<0)return fail();
    return 0;
}
