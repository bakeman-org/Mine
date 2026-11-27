/* SPDX-License-Identifier: MIT -- independently authored RIFF/AIFF PCM reader.
 * No platform decoder or third-party source is included. Output is owned,
 * interleaved native float32; this reader supports mono/stereo PCM only. */
#pragma once
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
typedef struct { float *samples; uint64_t frames; uint32_t rate,channels; } MineSoundPCM;
static uint16_t ms16(const unsigned char *p,int le){return le?(uint16_t)(p[0]|p[1]<<8):(uint16_t)(p[0]<<8|p[1]);}
static uint32_t ms32(const unsigned char *p,int le){return le?(uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24:(uint32_t)p[0]<<24|(uint32_t)p[1]<<16|(uint32_t)p[2]<<8|p[3];}
static uint64_t ms64(const unsigned char*p,int le){return le?(uint64_t)ms32(p,1)|((uint64_t)ms32(p+4,1)<<32):((uint64_t)ms32(p,0)<<32)|ms32(p+4,0);}
static int ms_rate(double d,uint32_t *out){if(!isfinite(d)||d<1||d>UINT32_MAX||d!=(uint32_t)d)return 0;*out=(uint32_t)d;return 1;}
/* Result: 1 decoded, 0 unsupported container/codec, -1 malformed PCM. */
static int mineSoundDecodePCM(const void *input,size_t length,MineSoundPCM *out){
    memset(out,0,sizeof(*out));if(!input||length<12)return 0;
    const unsigned char *p=input,*audio=NULL;size_t bytes=0;uint32_t rate=0,channels=0,bits=0;uint64_t frames=0;int little=1,floating=0,unsigned8=0,foundFormat=0,backendNeeded=0;
    unsigned lowPaddingBits = 0;
    if(!memcmp(p,"RIFF",4)&&!memcmp(p+8,"WAVE",4)){
        uint32_t size=ms32(p+4,1);if(size<4||(uint64_t)size+8>length)return -1;size_t end=(size_t)size+8;
        for(size_t at=12;at<end;){
            if(end-at<8)return -1;uint32_t n=ms32(p+at+4,1);size_t data=at+8;if(n>end-data)return -1;
            if(!memcmp(p+at,"fmt ",4)){
                if(foundFormat||n<16)return -1;foundFormat=1;uint16_t kind=ms16(p+data,1);channels=ms16(p+data+2,1);rate=ms32(p+data+4,1);bits=ms16(p+data+14,1);
                if(kind==0xfffe){
                    static const unsigned char guidTail[12]={0,0,0x10,0,0x80,0,0,0xaa,0,0x38,0x9b,0x71};
                    if(n<40||ms16(p+data+16,1)<22||ms16(p+data+16,1)>n-18||ms16(p+data+26,1)!=0||memcmp(p+data+28,guidTail,12))return -1;
                    kind=ms16(p+data+24,1);
                    uint32_t valid=ms16(p+data+18,1),mask=ms32(p+data+20,1);
                    if(kind==1){
                        if(!valid||valid>bits)return -1;
                        // Valid integer precision can be smaller than its
                        // container. Let the backend handle that representation.
                        if(valid!=bits)backendNeeded=1;
                    }else if(kind==3&&valid!=bits)return -1;
                    if(mask && !(channels==2&&mask==3))backendNeeded=1;
                }
                if(kind!=1&&kind!=3)return 0;floating=kind==3;unsigned8=kind==1&&bits==8;
                uint32_t block=channels*(bits/8);if(!channels||bits%8||block!=ms16(p+data+12,1)||(uint64_t)rate*block!=ms32(p+data+8,1))return -1;
            }else if(!memcmp(p+at,"data",4)){if(audio)return -1;audio=p+data;bytes=n;}
            size_t next=data+n;if(n&1){if(next==end)return -1;++next;}at=next;
        }
        if(!foundFormat||!audio||!channels||!bits)return -1;
        if(bytes%(channels*(bits/8)))return -1;frames=bytes/(channels*(bits/8));
    }else if(!memcmp(p,"FORM",4)&&(!memcmp(p+8,"AIFF",4)||!memcmp(p+8,"AIFC",4))){
        int aifc=!memcmp(p+8,"AIFC",4);uint32_t size=ms32(p+4,0);if(size<4||(uint64_t)size+8>length)return -1;size_t end=(size_t)size+8;little=0;
        for(size_t at=12;at<end;){
            if(end-at<8)return -1;uint32_t n=ms32(p+at+4,0);size_t data=at+8;if(n>end-data)return -1;
            if(!memcmp(p+at,"COMM",4)){
                if(foundFormat||n<(aifc?22u:18u))return -1;foundFormat=1;channels=ms16(p+data,0);frames=ms32(p+data+2,0);bits=ms16(p+data+6,0);
                unsigned exp=ms16(p+data+8,0);uint64_t fraction=ms64(p+data+10,0);double exactRate=ldexp((double)fraction,(int)exp-16383-63);
                if((exp&0x8000)||!(fraction>>63)||!isfinite(exactRate)||exactRate<1||exactRate>UINT32_MAX)return -1;
                if(!ms_rate(exactRate,&rate)){backendNeeded=1;rate=(uint32_t)exactRate;}
                if(aifc){const unsigned char *kind=p+data+18;
                    if(!memcmp(kind,"sowt",4))little=1;
                    else if(!memcmp(kind,"fl32",4)||!memcmp(kind,"FL32",4)){floating=1;if(bits!=32)return -1;}
                    else if(!memcmp(kind,"fl64",4)||!memcmp(kind,"FL64",4)){floating=1;if(bits!=64)return -1;}
                    else if(memcmp(kind,"NONE",4)&&memcmp(kind,"twos",4))return 0;
                }
            }else if(!memcmp(p+at,"CHAN",4)){
                if(n<12||(uint64_t)ms32(p+data+8,0)*20>n-12)return -1;
                // CHAN carries speaker intent even for one/two channels. The
                // existing decoder preserves order; do not assume mono/stereo.
                backendNeeded=1;
            }else if(!memcmp(p+at,"SSND",4)){
                if(audio||n<8)return -1;
                // blockSize describes disk alignment. offset already includes
                // all padding before the first sample frame.
                uint32_t offset=ms32(p+data,0);if(offset>n-8)return -1;audio=p+data+8+offset;bytes=n-8-offset;
            }
            size_t next=data+n;if(n&1){if(next==end)return -1;++next;}at=next;
        }
        if(!foundFormat||!audio||!channels||!bits||(!floating && bits>32))return -1;
        if (!floating) {
            lowPaddingBits = (8 - (bits % 8)) % 8;
            bits += lowPaddingBits;
        }
        if(frames>bytes/(channels*(bits/8)))return -1;
    }else return 0;
    if(channels<1||!ms_rate(rate,&rate)||!frames)return -1;
    if(backendNeeded||channels>2)return 0; /* Preserve precision and speaker metadata. */
    if(floating?(bits!=32&&bits!=64):(bits!=8&&bits!=16&&bits!=24&&bits!=32))return -1;
    if(frames>SIZE_MAX/channels/sizeof(float))return -1;size_t count=(size_t)frames*channels;
    float *samples=malloc(count*sizeof(float));if(!samples)return -1;
    unsigned step=bits/8;
    for(size_t i=0;i<count;++i){const unsigned char *s=audio+i*step;double value;
        if(floating){if(bits==32){uint32_t u=ms32(s,little);float f;memcpy(&f,&u,4);value=f;}else{uint64_t u=ms64(s,little);memcpy(&value,&u,8);}if(!isfinite(value)){free(samples);return -1;}}
        else if(lowPaddingBits) {
            uint32_t word = 0;
            for (unsigned byte = 0; byte < step; ++byte)
                word = (word << 8) | s[little ? step - 1 - byte : byte];
            unsigned precision = bits - lowPaddingBits;
            uint32_t magnitude = word >> lowPaddingBits;
            int64_t sample = magnitude;
            if (magnitude & (UINT32_C(1) << (precision - 1)))
                sample -= INT64_C(1) << precision;
            value = (double)sample / (double)(UINT32_C(1) << (precision - 1));
        }
        else if(bits==8)value=unsigned8?((int)s[0]-128)/128.0:(int8_t)s[0]/128.0;
        else if(bits==16)value=(int16_t)ms16(s,little)/32768.0;
        else if(bits==24){uint32_t u=little?(uint32_t)s[0]|(uint32_t)s[1]<<8|(uint32_t)s[2]<<16:(uint32_t)s[0]<<16|(uint32_t)s[1]<<8|s[2];int32_t v=u&0x800000?(int32_t)u-0x1000000:(int32_t)u;value=v/8388608.0;}
        else value=(int32_t)ms32(s,little)/2147483648.0;
        samples[i]=(float)value;if(!isfinite(samples[i])){free(samples);return -1;}
    }
    out->samples=samples;out->frames=frames;out->rate=rate;out->channels=channels;return 1;
}
