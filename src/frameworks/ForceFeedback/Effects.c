/* SPDX-License-Identifier: MIT */
#include <ForceFeedback/ForceFeedback.h>
#include <mine/force_feedback.h>
#include <errno.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
struct MineFFDevice {struct MineFFDevice *next;struct MineFFEffect *effects;int fd;unsigned caps,slots;};
struct MineFFEffect {struct MineFFEffect *next;struct mine_ff_parameters state;unsigned gain;};
static struct MineFFDevice *devices;
static pthread_mutex_t mutex=PTHREAD_MUTEX_INITIALIZER;
static HRESULT error(int status) {
    if (!status)return FF_OK;
    if (status==-ENOSPC || status==-ENOMEM) return FFERR_DEVICEFULL;
    if (status==-EINVAL) return FFERR_INVALIDPARAM;
    if (status==-ENODEV) return FFERR_UNPLUGGED;
    return FFERR_UNSUPPORTED;
}
static struct MineFFDevice **deviceSlot(FFDeviceObjectReference id) {
    struct MineFFDevice **ptr=&devices;while (*ptr && *ptr!=id) ptr=&(*ptr)->next;return ptr;
}
static struct MineFFDevice *owner(FFEffectObjectReference id) {
    for (struct MineFFDevice *d=devices;d;d=d->next)
        for (struct MineFFEffect *e=d->effects;e;e=e->next) if(e==id)return d;
    return NULL;
}
HRESULT FFIsForceFeedback(io_service_t service) {
    unsigned caps,slots;int fd=mine_ff_open(service,&caps,&slots);if (fd<0)return FFERR_UNSUPPORTED;close(fd);return FF_OK;
}
HRESULT FFCreateDevice(io_service_t service,FFDeviceObjectReference *out) {
    if (!out)return FFERR_INVALIDPARAM;*out=NULL;
    struct MineFFDevice *d=calloc(1,sizeof(*d));if(!d)return FFERR_DEVICEFULL;
    d->fd=mine_ff_open(service,&d->caps,&d->slots);if(d->fd<0){int code=d->fd;free(d);return error(code);}
    pthread_mutex_lock(&mutex);d->next=devices;devices=d;*out=d;pthread_mutex_unlock(&mutex);return FF_OK;
}
HRESULT FFReleaseDevice(FFDeviceObjectReference d) {
    pthread_mutex_lock(&mutex);FFDeviceObjectReference *slot=deviceSlot(d);
    if (!*slot){pthread_mutex_unlock(&mutex);return FFERR_INVALIDPARAM;}
    *slot=d->next;close(d->fd);while(d->effects){struct MineFFEffect *e=d->effects;d->effects=e->next;free(e);}
    free(d);pthread_mutex_unlock(&mutex);return FF_OK;
}
HRESULT FFDeviceGetForceFeedbackCapabilities(FFDeviceObjectReference d,FFCAPABILITIES *out) {
    if(!out)return FFERR_INVALIDPARAM;pthread_mutex_lock(&mutex);
    if (!*deviceSlot(d)){pthread_mutex_unlock(&mutex);return FFERR_INVALIDPARAM;}
    *out=(FFCAPABILITIES){0};out->supportedEffects=d->caps&0x7f;
    if ((d->caps&(1u<<12)) && !(d->caps&1)) out->emulatedEffects=1;
    out->numFfAxes=out->supportedEffects?2:1;out->ffAxes[0]=FFJOFS_X;if (out->numFfAxes>1)out->ffAxes[1]=FFJOFS_Y;
    out->storageCapacity=out->playbackCapacity=d->slots;pthread_mutex_unlock(&mutex);return FF_OK;
}
static HRESULT update(FFEffectObjectReference e,const FFEFFECT *definition,unsigned flags) {
    if (!definition || definition->dwSize<sizeof(*definition)) return FFERR_INVALIDPARAM;
    struct mine_ff_parameters p=e->state;
    if (flags&FFEP_DURATION) p.duration=definition->dwDuration;
    if (flags&FFEP_STARTDELAY) p.delay=definition->dwStartDelay;
    if ((flags&FFEP_GAIN) && definition->dwGain>10000) return FFERR_INVALIDPARAM;
    if ((flags&FFEP_TRIGGERBUTTON) && definition->dwTriggerButton!=UINT32_MAX && definition->dwTriggerButton!=0) return FFERR_UNSUPPORTED;
    if ((flags&FFEP_TRIGGERREPEATINTERVAL) && definition->dwTriggerRepeatInterval) return FFERR_UNSUPPORTED;
    if ((flags&FFEP_AXES) && (definition->cAxes>2 || (definition->cAxes && !definition->rgdwAxes))) return FFERR_INVALIDPARAM;
    if ((flags&FFEP_DIRECTION) && definition->cAxes) {
        if (definition->cAxes>2 || !definition->rglDirection) return FFERR_INVALIDPARAM;
        const LONG *vector=definition->rglDirection;
        if (definition->dwFlags&(FFEFF_POLAR|FFEFF_SPHERICAL)) p.direction=(vector[0]%36000+36000)%36000;
        else {
            double angle=atan2((double)vector[0],definition->cAxes>1?-(double)vector[1]:0.)*18000./3.141592653589793;
            p.direction=((int)angle+36000)%36000;
        }
    }
    if (flags&FFEP_ENVELOPE) {
        FFENVELOPE *v=definition->lpEnvelope;
        if(v && v->dwSize<sizeof(*v))return FFERR_INVALIDPARAM;
        p.attack_level=v?v->dwAttackLevel:0;p.attack_time=v?v->dwAttackTime:0;
        p.fade_level=v?v->dwFadeLevel:0;p.fade_time=v?v->dwFadeTime:0;
    }
    if (flags&FFEP_TYPESPECIFICPARAMS) {
        if (!definition->lpvTypeSpecificParams) return FFERR_INVALIDPARAM;
        if (p.type==0 || p.type==7) {
            if(definition->cbTypeSpecificParams!=sizeof(FFCONSTANTFORCE))return FFERR_INVALIDPARAM;
            p.magnitude=((FFCONSTANTFORCE *)definition->lpvTypeSpecificParams)->lMagnitude;
        } else if (p.type==1) {
            if(definition->cbTypeSpecificParams!=sizeof(FFRAMPFORCE))return FFERR_INVALIDPARAM;
            FFRAMPFORCE *r=definition->lpvTypeSpecificParams;p.magnitude=r->lStart;p.end_magnitude=r->lEnd;
        } else {
            if(definition->cbTypeSpecificParams!=sizeof(FFPERIODIC))return FFERR_INVALIDPARAM;
            FFPERIODIC *v=definition->lpvTypeSpecificParams;p.magnitude=v->dwMagnitude;p.offset=v->lOffset;p.period=v->dwPeriod;p.phase=v->dwPhase;
        }
        if(p.magnitude < -10000 || p.magnitude>10000 || p.end_magnitude < -10000 || p.end_magnitude>10000 || p.offset < -10000 || p.offset>10000) return FFERR_INVALIDPARAM;
    }
    if (flags&FFEP_GAIN) e->gain=definition->dwGain;
    e->state=p;return FF_OK;
}
static HRESULT upload(FFDeviceObjectReference d,FFEffectObjectReference e) {
    struct mine_ff_parameters p=e->state;
    p.magnitude=(int64_t)p.magnitude*e->gain/10000;p.end_magnitude=(int64_t)p.end_magnitude*e->gain/10000;
    p.offset=(int64_t)p.offset*e->gain/10000;
    int status=mine_ff_upload(d->fd,&p);if (!status)e->state.slot=p.slot;return error(status);
}
HRESULT FFDeviceCreateEffect(FFDeviceObjectReference d,CFUUIDRef uuid,FFEFFECT *spec,FFEffectObjectReference *out) {
    if(!out || !uuid)return FFERR_INVALIDPARAM;*out=NULL;
    static const uint8_t base[]={0xe5,0x59,0xc4,0x60,0xc5,0xcd,0x11,0xd6,0x8a,0x1c,0,3,0x93,0x53,0xbd,0};
    CFUUIDBytes u=CFUUIDGetUUIDBytes(uuid);int type=(int)u.byte3-0x60;u.byte3=0x60;
    if(type<0 || type>6 || memcmp(&u,base,sizeof(base)))return FFERR_EFFECTTYPENOTSUPPORTED;
    pthread_mutex_lock(&mutex);HRESULT status=FFERR_INVALIDPARAM;
    if(*deviceSlot(d)) {
        if(!(d->caps&(1u<<type))) {if(type==0 && (d->caps&(1u<<12)))type=7;else {pthread_mutex_unlock(&mutex);return FFERR_EFFECTTYPENOTSUPPORTED;}}
        struct MineFFEffect *e=calloc(1,sizeof(*e));status=FFERR_DEVICEFULL;
        if(e){e->gain=10000;e->state.slot=-1;e->state.type=type;status=spec?update(e,spec,FFEP_ALLPARAMS):FF_OK;
            if (!status && spec) status=upload(d,e);
            if (!status){e->next=d->effects;d->effects=e;*out=e;}else free(e);}
    }
    pthread_mutex_unlock(&mutex);return status;
}
HRESULT FFDeviceReleaseEffect(FFDeviceObjectReference d,FFEffectObjectReference e) {
    pthread_mutex_lock(&mutex);if(!e || !d || owner(e)!=d){pthread_mutex_unlock(&mutex);return FFERR_INVALIDPARAM;}
    FFEffectObjectReference *slot=&d->effects;while(*slot!=e)slot=&(*slot)->next;
    HRESULT status=e->state.slot>=0?error(mine_ff_command(d->fd,e->state.slot,-1)):FF_OK;
    if (!status){*slot=e->next;free(e);}pthread_mutex_unlock(&mutex);return status;
}
HRESULT FFEffectSetParameters(FFEffectObjectReference e,FFEFFECT *spec,unsigned flags) {
    pthread_mutex_lock(&mutex);FFDeviceObjectReference d=owner(e);HRESULT status=FFERR_INVALIDPARAM;
    if(d){struct MineFFEffect copy=*e;status=update(&copy,spec,flags);
        if(!status && !(flags&FFEP_NODOWNLOAD))status=upload(d,&copy);
        if(!status){*e=copy;if((flags&FFEP_START) && !(flags&FFEP_NODOWNLOAD))status=error(mine_ff_command(d->fd,e->state.slot,1));}}
    pthread_mutex_unlock(&mutex);return status;
}
HRESULT FFEffectStart(FFEffectObjectReference e,unsigned times,unsigned flags) {
    if(!times)return FFERR_INVALIDPARAM;
    pthread_mutex_lock(&mutex);FFDeviceObjectReference d=owner(e);HRESULT status=FFERR_INVALIDPARAM;
    if(d){status=e->state.slot>=0?FF_OK:flags&FFES_NODOWNLOAD?FFERR_NOTDOWNLOADED:upload(d,e);
        if(!status && (flags&FFES_SOLO))for(struct MineFFEffect *other=d->effects;other;other=other->next)
            if(other!=e && other->state.slot>=0)mine_ff_command(d->fd,other->state.slot,0);
        if(!status)status=error(mine_ff_command(d->fd,e->state.slot,times>INT_MAX?INT_MAX:(int)times));}
    pthread_mutex_unlock(&mutex);return status;
}
HRESULT FFEffectStop(FFEffectObjectReference e) {
    pthread_mutex_lock(&mutex);FFDeviceObjectReference d=owner(e);
    HRESULT status=!d?FFERR_INVALIDPARAM:e->state.slot<0?FFERR_NOTDOWNLOADED:error(mine_ff_command(d->fd,e->state.slot,0));
    pthread_mutex_unlock(&mutex);return status;
}
