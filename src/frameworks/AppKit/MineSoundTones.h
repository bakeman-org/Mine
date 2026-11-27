/* SPDX-License-Identifier: MIT -- authored alert-tone synthesis for the named
 * system sounds. Every tone is generated PCM written for Mine, never a
 * recording of any platform's sound assets. Output is a canonical mono
 * 16-bit 48 kHz WAVE container that NSSound decodes through its own reader. */
#pragma once
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

enum { MINE_TONE_RATE = 48000 };

/* One synthesized voice on a tone's timeline. carrier glides linearly to
 * endCarrier across the note; attack is a linear ramp-in, decay an
 * exponential tail; depth modulates loudness at tremolo Hz; noise blends
 * filtered white noise; detune mixes a beating partial; harmonics add 1/n
 * partials for brightness. */
typedef struct {
    double start,duration,carrier,endCarrier;
    double attack,decay,gain,tremolo,depth,noise,detune;
    unsigned harmonics;
} MineToneNote;

typedef struct {
    const char *name;
    double seconds;
    const MineToneNote *notes;
    uint32_t noteCount;
} MineTone;

/* The standard alert names, each with a distinct authored character. */
static const MineToneNote mineToneBasso[]={{0.00,0.26,110.0,104.0,0.012,0.11,0.72,0,0,0,0.06,5},
                                           {0.28,0.32,87.3,82.4,0.012,0.13,0.76,0,0,0,0.06,5}};
static const MineToneNote mineToneBlow[]={{0.00,0.30,330.0,210.0,0.012,0.10,0.45,0,0,0.70,0,0},
                                          {0.03,0.26,660.0,420.0,0.010,0.07,0.18,0,0,0.90,0,0}};
static const MineToneNote mineToneBottle[]={{0.00,0.34,430.0,255.0,0.004,0.14,0.74,9.0,0.45,0,0,3}};
static const MineToneNote mineToneFrog[]={{0.00,0.34,152.0,128.0,0.008,0.18,0.80,24.0,0.70,0.06,0,3}};
static const MineToneNote mineToneFunk[]={{0.00,0.36,82.4,73.4,0.006,0.16,0.75,6.5,0.22,0,0,4}};
static const MineToneNote mineToneGlass[]={{0.00,0.92,2093.0,2093.0,0.0015,0.28,0.50,0,0,0,0.30,0},
                                           {0.00,0.55,2794.0,2794.0,0.0015,0.11,0.22,0,0,0,0.30,0}};
static const MineToneNote mineToneHero[]={{0.00,0.12,523.25,523.25,0.004,0.10,0.60,0,0,0,0,3},
                                          {0.12,0.12,659.25,659.25,0.004,0.10,0.60,0,0,0,0,3},
                                          {0.24,0.12,783.99,783.99,0.004,0.10,0.60,0,0,0,0,3},
                                          {0.36,0.36,1046.5,1046.5,0.004,0.14,0.70,0,0,0,0,3}};
static const MineToneNote mineToneMorse[]={{0.00,0.07,622.25,622.25,0.004,0.50,0.55,0,0,0,0,2},
                                           {0.14,0.07,622.25,622.25,0.004,0.50,0.55,0,0,0,0,2},
                                           {0.28,0.07,622.25,622.25,0.004,0.50,0.55,0,0,0,0,2},
                                           {0.42,0.21,622.25,622.25,0.004,0.50,0.55,0,0,0,0,2}};
static const MineToneNote mineTonePing[]={{0.00,0.48,1568.0,1568.0,0.0015,0.17,0.55,0,0,0,0.18,0}};
static const MineToneNote mineTonePop[]={{0.00,0.13,520.0,130.0,0.002,0.045,0.90,0,0,0,0,0}};
static const MineToneNote mineTonePurr[]={{0.00,0.90,96.0,96.0,0.09,0.85,0.80,26.0,0.60,0.04,0,2}};
static const MineToneNote mineToneSosumi[]={{0.00,0.30,880.0,880.0,0.002,0.085,0.65,0,0,0,0.12,0},
                                            {0.15,0.42,659.25,659.25,0.002,0.11,0.70,0,0,0,0.12,0}};
static const MineToneNote mineToneSubmarine[]={{0.00,0.22,880.0,880.0,0.004,0.10,0.75,0,0,0,0,0},
                                               {0.45,0.22,880.0,880.0,0.004,0.11,0.22,0,0,0,0,0}};
static const MineToneNote mineToneTink[]={{0.00,0.22,2637.0,2637.0,0.001,0.055,0.55,0,0,0,0.35,0}};

/* clang-format off: one row per named alert */
static const MineTone mineTones[]={
    {"Basso",0.62,mineToneBasso,2},
    {"Blow",0.48,mineToneBlow,2},
    {"Bottle",0.42,mineToneBottle,1},
    {"Frog",0.40,mineToneFrog,1},
    {"Funk",0.50,mineToneFunk,1},
    {"Glass",1.00,mineToneGlass,2},
    {"Hero",0.78,mineToneHero,4},
    {"Morse",0.90,mineToneMorse,4},
    {"Ping",0.55,mineTonePing,1},
    {"Pop",0.18,mineTonePop,1},
    {"Purr",0.95,mineTonePurr,1},
    {"Sosumi",0.72,mineToneSosumi,2},
    {"Submarine",1.25,mineToneSubmarine,2},
    {"Tink",0.28,mineToneTink,1},
};
/* clang-format on */

static int mineSoundToneExists(const char *name){
    if(!name)return 0;
    for(size_t i=0;i<sizeof(mineTones)/sizeof(mineTones[0]);++i)
        if(!strcmp(mineTones[i].name,name))return 1;
    return 0;
}

static void mineToneStore16(unsigned char *p,uint16_t v){p[0]=(unsigned char)v;p[1]=(unsigned char)(v>>8);}
static void mineToneStore32(unsigned char *p,uint32_t v){
    p[0]=(unsigned char)v;p[1]=(unsigned char)(v>>8);
    p[2]=(unsigned char)(v>>16);p[3]=(unsigned char)(v>>24);
}

/* On a hit, *outBytes receives one malloc'd WAVE file the caller owns. */
static int mineSoundToneForName(const char *name,unsigned char **outBytes,size_t *outLength){
    *outBytes=NULL;*outLength=0;
    if(!name)return 0;
    const MineTone *tone=NULL;
    for(size_t i=0;i<sizeof(mineTones)/sizeof(mineTones[0]);++i)
        if(!strcmp(mineTones[i].name,name)){tone=&mineTones[i];break;}
    if(!tone)return 0;
    uint64_t frames=(uint64_t)(tone->seconds*MINE_TONE_RATE+0.5);
    if(!frames||frames>(uint64_t)SIZE_MAX/2-44||frames>UINT32_MAX/2)return 0;
    float *mix=calloc((size_t)frames,sizeof(float));
    if(!mix)return 0;
    uint32_t random=0x9e3779b9u;
    for(uint32_t n=0;n<tone->noteCount;++n){
        const MineToneNote *note=&tone->notes[n];
        uint64_t first=(uint64_t)(note->start*MINE_TONE_RATE+0.5);
        uint64_t count=(uint64_t)(note->duration*MINE_TONE_RATE+0.5);
        if(first>=frames)continue;
        if(count>frames-first)count=frames-first;
        double phase=0;
        for(uint64_t i=0;i<count;++i){
            double t=(double)i/MINE_TONE_RATE;
            double progress=note->duration>0?t/note->duration:1;
            double frequency=note->carrier+(note->endCarrier-note->carrier)*progress;
            if(frequency<0)frequency=0;
            phase+=6.283185307179586*frequency/MINE_TONE_RATE;
            double envelope=(note->attack>0? fmin(1.,t/note->attack):1)*
                            (note->decay>0? exp(-t/note->decay):1);
            if(envelope<=0)continue;
            double value=sin(phase);
            for(unsigned harmonic=2;harmonic<=note->harmonics;++harmonic)
                value+=sin(harmonic*phase)/(double)harmonic;
            value+=note->detune*sin(phase*1.0034);
            if(note->depth>0)
                value*=1.-note->depth*0.5*(1.-cos(6.283185307179586*note->tremolo*t));
            if(note->noise>0){
                random^=random<<13;random^=random>>17;random^=random<<5;
                value+=note->noise*(((double)random/(double)UINT32_MAX)*2.-1.);
            }
            mix[first+i]+=(float)(value*envelope*note->gain);
        }
    }
    /* Peak-normalize so stacked partials never flat-top the 16-bit output. */
    double peak=0;
    for(uint64_t i=0;i<frames;++i){double m=fabs(mix[i]);if(m>peak)peak=m;}
    if(peak>0.95){double scale=0.95/peak;for(uint64_t i=0;i<frames;++i)mix[i]=(float)(mix[i]*scale);}
    size_t bytes=44+(size_t)frames*2;
    unsigned char *wave=malloc(bytes);
    if(!wave){free(mix);return 0;}
    memcpy(wave,"RIFF",4);memcpy(wave+8,"WAVEfmt ",8);
    mineToneStore32(wave+4,(uint32_t)(bytes-8));
    mineToneStore32(wave+16,16);mineToneStore16(wave+20,1);mineToneStore16(wave+22,1);
    mineToneStore32(wave+24,MINE_TONE_RATE);
    mineToneStore32(wave+28,MINE_TONE_RATE*2);mineToneStore16(wave+32,2);mineToneStore16(wave+34,16);
    memcpy(wave+36,"data",4);mineToneStore32(wave+40,(uint32_t)((size_t)frames*2));
    for(size_t i=0;i<frames;++i){
        double sample=mix[i];
        if(sample>1)sample=1;else if(sample<-1)sample=-1;
        mineToneStore16(wave+44+i*2,(uint16_t)(int16_t)(sample*32767.));
    }
    free(mix);
    *outBytes=wave;*outLength=bytes;
    return 1;
}
