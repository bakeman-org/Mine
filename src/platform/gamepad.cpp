// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/gamepad.h"
#include <algorithm>
#include <array>
#include <cerrno>
#include <charconv>
#include <cmath>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <linux/input.h>
#include <string>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>
namespace mine { namespace {
struct FD {int value;~FD(){if(value>=0)close(value);} };
struct Directory {DIR *value;~Directory(){if(value)closedir(value);} };
using KeyBits=std::array<unsigned long,(KEY_MAX+8*sizeof(unsigned long))/(8*sizeof(unsigned long))>;
bool bit(const KeyBits &keys,unsigned k){return (keys[k/(8*sizeof(unsigned long))]>>(k%(8*sizeof(unsigned long))))&1ul;}
int list(mine_gamepad_info *out,unsigned maximum){
    Directory dir{opendir("/dev/input")};if(!dir.value)return errno==ENOENT?0:-errno;
    unsigned count=0;
    while(auto *entry=readdir(dir.value)) {
        const char *name=entry->d_name;if(strncmp(name,"event",5))continue;
        unsigned index=0;const char *end=name+strlen(name);auto parsed=std::from_chars(name+5,end,index);
        if(parsed.ec!=std::errc{} || parsed.ptr!=end)continue;
        FD fd{openat(dirfd(dir.value),name,O_RDONLY|O_CLOEXEC|O_NONBLOCK|O_NOFOLLOW)};if(fd.value<0)continue;
        struct stat st{};KeyBits keys{};
        if(fstat(fd.value,&st) || !S_ISCHR(st.st_mode) || ioctl(fd.value,EVIOCGBIT(EV_KEY,sizeof(keys)),keys.data())<0 ||
           (!bit(keys,BTN_SOUTH) && !bit(keys,BTN_TRIGGER)))continue;
        if(out && count<maximum){
            auto &value=out[count];value={};value.event=index;value.device=st.st_rdev;value.inode=st.st_ino;
            ioctl(fd.value,EVIOCGNAME(sizeof(value.name)-1),value.name);
        }
        ++count;
    }
    return count;
}
float axis(int fd,int code,bool trigger=false) {
    input_absinfo a{};
    if(ioctl(fd,EVIOCGABS(code),&a)<0 || a.maximum<=a.minimum)return 0;
    double v=std::clamp((double(a.value)-a.minimum)/(double(a.maximum)-a.minimum),0.0,1.0);
    return trigger?v:2*v-1;
}
int state(const mine_gamepad_info *info,mine_gamepad_state *out){
    if(!info || !out)return -EINVAL;
    auto path="/dev/input/event"+std::to_string(info->event);FD fd{open(path.c_str(),O_RDONLY|O_CLOEXEC|O_NONBLOCK|O_NOFOLLOW)};
    if(fd.value<0)return -errno;
    struct stat st{};if(fstat(fd.value,&st) || uint64_t(st.st_rdev)!=info->device || uint64_t(st.st_ino)!=info->inode)return -ENODEV;
    KeyBits pressed{};if(ioctl(fd.value,EVIOCGKEY(sizeof(pressed)),pressed.data())<0)return -errno;
    *out={};constexpr unsigned codes[]={BTN_SOUTH,BTN_EAST,BTN_WEST,BTN_NORTH,BTN_TL,BTN_TR,BTN_SELECT,BTN_START,BTN_MODE,
                                     BTN_THUMBL,BTN_THUMBR,BTN_DPAD_UP,BTN_DPAD_DOWN,BTN_DPAD_LEFT,BTN_DPAD_RIGHT,BTN_TL2,BTN_TR2};
    for(unsigned i=0;i<std::size(codes);++i)if(bit(pressed,codes[i]))out->buttons|=1u<<i;
    float dx=axis(fd.value,ABS_HAT0X),dy=axis(fd.value,ABS_HAT0Y);
    if(dx<0)out->buttons|=1u<<13;if(dx>0)out->buttons|=1u<<14;
    if(dy<0)out->buttons|=1u<<11;if(dy>0)out->buttons|=1u<<12;
    out->axis[0]=axis(fd.value,ABS_X);out->axis[1]=-axis(fd.value,ABS_Y);
    out->axis[2]=axis(fd.value,ABS_RX);out->axis[3]=-axis(fd.value,ABS_RY);
    out->axis[4]=std::max(axis(fd.value,ABS_Z,true),float(bit(pressed,BTN_TL2)));
    out->axis[5]=std::max(axis(fd.value,ABS_RZ,true),float(bit(pressed,BTN_TR2)));
    return 0;
}
}
uintptr_t gamepad_symbol(const std::string &n) {
    if(n=="_mine_host_gamepads")return reinterpret_cast<uintptr_t>(&list);
    if(n=="_mine_host_gamepad_state_read")return reinterpret_cast<uintptr_t>(&state);
    return 0;
}
}
