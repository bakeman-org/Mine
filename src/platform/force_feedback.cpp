// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/iokit_abi.h"
#include "../../sdk/include/mine/force_feedback.h"
#include <algorithm>
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <linux/input.h>
#include <string>
#include <sys/ioctl.h>
#include <unistd.h>
namespace mine {
uintptr_t iokit_symbol(const std::string &);
int darwin_errno(int);
namespace {
int openDevice(unsigned service,unsigned *caps,unsigned *slots) {
    if (!caps || !slots) return -EINVAL;
    *caps=*slots=0;
    auto info=reinterpret_cast<int (*)(unsigned,struct mine_iokit_info *)>(iokit_symbol("_mine_host_iokit_info"));
    struct mine_iokit_info entry{};
    if (!info || info(service,&entry) || strcmp(entry.class_name,"IOHIDDevice") || strncmp(entry.bsd_name,"event",5) ||
        !entry.bsd_name[5] || strspn(entry.bsd_name+5,"0123456789")!=strlen(entry.bsd_name+5)) return -ENODEV;
    int fd=open((std::string("/dev/input/")+entry.bsd_name).c_str(),O_RDWR|O_CLOEXEC|O_NONBLOCK);
    if (fd<0) return -darwin_errno(errno);
    unsigned long flags[FF_MAX/(8*sizeof(unsigned long))+1]={};
    auto has=[&](unsigned bit){return (flags[bit/(8*sizeof(long))]>>(bit%(8*sizeof(long))))&1;};
    int count=0;
    if (ioctl(fd,EVIOCGBIT(EV_FF,sizeof(flags)),flags)<0 || ioctl(fd,EVIOCGEFFECTS,&count)<0 || count<=0) {close(fd);return -ENODEV;}
    const unsigned types[]={FF_CONSTANT,FF_RAMP,FF_SQUARE,FF_SINE,FF_TRIANGLE,FF_SAW_UP,FF_SAW_DOWN};
    for(unsigned i=0;i<sizeof(types)/sizeof(*types);i++) if(has(types[i])) *caps|=1u<<i;
    if (has(FF_RUMBLE)) *caps|=(1u<<12); // Can emulate constant amplitude on dual-motor controllers.
    if (!*caps) {close(fd);return -ENODEV;}
    *slots=count;return fd;
}
uint16_t milliseconds(uint32_t us) {return uint16_t(std::min<uint64_t>(65535,(uint64_t(us)+999)/1000));}
int16_t signedForce(int value) {return int16_t(std::clamp(value,-10000,10000)*32767/10000);}
uint16_t level(unsigned value) {return uint16_t(std::min(value,10000u)*32767u/10000u);}
int upload(int fd,mine_ff_parameters *p) {
    if (!p || p->type<0 || p->type>7) return -EINVAL;
    ff_effect effect{};effect.id=int16_t(p->slot);effect.direction=uint16_t((uint64_t(p->direction%36000)*65536)/36000);
    effect.replay.length=p->duration==UINT32_MAX ? 0 : milliseconds(p->duration);
    effect.replay.delay=milliseconds(p->delay);ff_envelope *envelope=nullptr;
    switch (p->type) {
    case 0:effect.type=FF_CONSTANT;effect.u.constant.level=signedForce(p->magnitude);envelope=&effect.u.constant.envelope;break;
    case 1:effect.type=FF_RAMP;effect.u.ramp.start_level=signedForce(p->magnitude);effect.u.ramp.end_level=signedForce(p->end_magnitude);envelope=&effect.u.ramp.envelope;break;
    case 7:effect.type=FF_RUMBLE;effect.u.rumble.strong_magnitude=effect.u.rumble.weak_magnitude=uint16_t(level(abs(p->magnitude))*2);break;
    default: {
        constexpr unsigned waveforms[]={FF_SQUARE,FF_SINE,FF_TRIANGLE,FF_SAW_UP,FF_SAW_DOWN};
        effect.type=FF_PERIODIC;effect.u.periodic.waveform=waveforms[p->type-2];
        effect.u.periodic.period=milliseconds(p->period);effect.u.periodic.magnitude=signedForce(p->magnitude);
        effect.u.periodic.offset=signedForce(p->offset);effect.u.periodic.phase=(uint64_t(p->phase%36000)*65536)/36000;
        envelope=&effect.u.periodic.envelope;break;
    }}
    if (envelope) {envelope->attack_length=milliseconds(p->attack_time);envelope->attack_level=level(p->attack_level);
                   envelope->fade_length=milliseconds(p->fade_time);envelope->fade_level=level(p->fade_level);}
    if (ioctl(fd,EVIOCSFF,&effect)<0) return -darwin_errno(errno);
    p->slot=effect.id;return 0;
}
int command(int fd,int slot,int count) {
    if (slot<0 || slot>0x7fff) return -EINVAL;
    if (count<0) return ioctl(fd,EVIOCRMFF,slot)<0?-darwin_errno(errno):0;
    input_event event{};event.type=EV_FF;event.code=(unsigned short)slot;event.value=count;
    return write(fd,&event,sizeof(event))==sizeof(event) ? 0 : -darwin_errno(errno);
}
}
uintptr_t force_feedback_symbol(const std::string &name) {
    if(name=="_mine_host_ff_open")return reinterpret_cast<uintptr_t>(&openDevice);
    if(name=="_mine_host_ff_upload")return reinterpret_cast<uintptr_t>(&upload);
    if(name=="_mine_host_ff_command")return reinterpret_cast<uintptr_t>(&command);
    return 0;
}
}
