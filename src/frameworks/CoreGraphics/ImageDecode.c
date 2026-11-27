/* SPDX-License-Identifier: MIT. Codec attribution is in third_party/licenses/stb.txt. */
#include "ImageDecode.h"
#include <limits.h>
#define STB_IMAGE_IMPLEMENTATION
#define STB_IMAGE_STATIC
#define STBI_NO_STDIO
#define STBI_NO_SIMD
#define STBI_NO_HDR
#define STBI_NO_LINEAR
#define STBI_MAX_DIMENSIONS 16384
#include "../../../third_party/stb-image/stb_image.h"

static uint32_t big32(const unsigned char *p) {
    return (uint32_t)p[0]<<24 | (uint32_t)p[1]<<16 | (uint32_t)p[2]<<8 | p[3];
}
static uint32_t *premultiply(unsigned char *rgba,int w,int h) {
    uint32_t *pixels=(uint32_t *)rgba;
    for(int i=0;i<w*h;++i){
        unsigned r=rgba[i*4],g=rgba[i*4+1],b=rgba[i*4+2],a=rgba[i*4+3];
        pixels[i]=(a<<24)|(((r*a+127)/255)<<16)|(((g*a+127)/255)<<8)|((b*a+127)/255);
    }
    return pixels;
}
static uint32_t *iconFamily(const unsigned char *data,size_t length,int *width,int *height) {
    if(length<8 || big32(data+4)!=length)return NULL;
    const unsigned char *best=NULL,*legacy=NULL,*mask=NULL;
    size_t bestLength=0,legacyLength=0,maskLength=0;int bestW=0,bestH=0,legacySide=0;
    // Read container boundaries before decoding. PNG/JPEG payloads reuse stb;
    // classic RGB planes use ICNS byte runs and a separate eight-bit mask.
    for(size_t at=8;at<length;){
        if(length-at<8)return NULL;
        size_t n=big32(data+at+4);if(n<8 || n>length-at)return NULL;
        const unsigned char *payload=data+at+8;size_t bytes=n-8;int w,h,channels;
        if(bytes<=INT_MAX && stbi_info_from_memory(payload,(int)bytes,&w,&h,&channels) &&
           w>0 && h>0 && (int64_t)w*h<=32*1024*1024 && (int64_t)w*h>(int64_t)bestW*bestH){
            best=payload;bestLength=bytes;bestW=w;bestH=h;
        }
        int side=!memcmp(data+at,"is32",4) ? 16 : !memcmp(data+at,"il32",4) ? 32 :
            !memcmp(data+at,"ih32",4) ? 48 : !memcmp(data+at,"it32",4) ? 128 : 0;
        if(side>legacySide){legacySide=side;legacy=payload;legacyLength=bytes;}
        at+=n;
    }
    if(best && (int64_t)bestW*bestH>=(int64_t)legacySide*legacySide){
        unsigned char *rgba=stbi_load_from_memory(best,(int)bestLength,&bestW,&bestH,NULL,4);
        if(!rgba)return NULL;*width=bestW;*height=bestH;return premultiply(rgba,bestW,bestH);
    }
    if(!legacy)return NULL;
    const char *maskType=legacySide==16 ? "s8mk" : legacySide==32 ? "l8mk" : legacySide==48 ? "h8mk" : "t8mk";
    for(size_t at=8;at<length;at+=big32(data+at+4))if(!memcmp(data+at,maskType,4)){mask=data+at+8;maskLength=big32(data+at+4)-8;break;}
    size_t count=(size_t)legacySide*legacySide;
    if(!mask || maskLength!=count)return NULL;
    unsigned char *rgba=malloc(count*4);if(!rgba)return NULL;
    const unsigned char *cursor=legacy,*end=legacy+legacyLength;
    if(legacySide==128){if(end-cursor<4 || big32(cursor)!=0){free(rgba);return NULL;}cursor+=4;}
    if((size_t)(end-cursor)==count*4){
        for(size_t i=0;i<count;++i)for(unsigned c=0;c<3;++c)rgba[i*4+c]=cursor[i*4+c+1];
    }else{
        for(unsigned channel=0;channel<3;++channel){
            size_t done=0;
            while(done<count){
                if(cursor==end){free(rgba);return NULL;}
                unsigned control=*cursor++;size_t run=control<128 ? control+1 : control-125;
                if(run>count-done || (size_t)(end-cursor)<(control<128 ? run : 1)){free(rgba);return NULL;}
                for(size_t i=0;i<run;++i)rgba[(done+i)*4+channel]=cursor[control<128 ? i : 0];
                cursor+=control<128 ? run : 1;done+=run;
            }
        }
        if(cursor!=end){free(rgba);return NULL;}
    }
    for(size_t i=0;i<count;++i)rgba[i*4+3]=mask[i];
    *width=*height=legacySide;return premultiply(rgba,legacySide,legacySide);
}

/* First-page, strip-based TIFF with uncompressed 8-bit gray/RGB samples.
 * This is an original format reader, not a libtiff or Apple implementation.
 * Other compression, tiled/planar data and sample formats remain unsupported. */
struct Tiff { const unsigned char *data;size_t length;int little; };
static uint16_t tiff16(struct Tiff t,const unsigned char *p) {
    return t.little ? (uint16_t)p[0]|(uint16_t)p[1]<<8 : (uint16_t)p[0]<<8|p[1];
}
static uint32_t tiff32(struct Tiff t,const unsigned char *p) {
    return t.little ? (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24 : big32(p);
}
static int tiffValue(struct Tiff t,const unsigned char *field,uint32_t index,uint32_t *out) {
    if(!field)return 0;
    unsigned type=tiff16(t,field+2),unit=type==3 ? 2 : type==4 ? 4 : 0;
    uint32_t count=tiff32(t,field+4);if(!unit || index>=count)return 0;
    uint64_t bytes=(uint64_t)unit*count;
    size_t at=bytes<=4 ? (size_t)(field+8-t.data) : tiff32(t,field+8);
    if(at>t.length || bytes>t.length-at)return 0;
    const unsigned char *p=t.data+at+(size_t)index*unit;
    *out=unit==2 ? tiff16(t,p) : tiff32(t,p);return 1;
}
static int tiffScalar(struct Tiff t,const unsigned char *field,uint32_t fallback,uint32_t *out) {
    if(!field){*out=fallback;return 1;}
    return tiff32(t,field+4)==1 && tiffValue(t,field,0,out);
}
static uint32_t *tiffBitmap(const unsigned char *data,size_t length,int *width,int *height) {
    if(length<8)return NULL;
    struct Tiff t={data,length,data[0]=='I'};
    if(tiff16(t,data+2)!=42)return NULL;
    size_t directory=tiff32(t,data+4);
    if(directory>length || length-directory<2)return NULL;
    unsigned fields=tiff16(t,data+directory);
    if((uint64_t)fields*12+6>length-directory)return NULL;
    const unsigned char *tags[340]={0};
    for(unsigned i=0;i<fields;++i) {
        const unsigned char *entry=data+directory+2+i*12;unsigned tag=tiff16(t,entry);
        if(tag<340)tags[tag]=entry;
    }
    uint32_t w,h,compression,photo,orientation,samples,rows,planar,fill,predictor;
    if(!tiffScalar(t,tags[256],0,&w) || !tiffScalar(t,tags[257],0,&h) || !w || !h ||
       w>16384 || h>16384 || (uint64_t)w*h>32*1024*1024 ||
       !tiffScalar(t,tags[259],1,&compression) || compression!=1 ||
       !tiffScalar(t,tags[262],UINT32_MAX,&photo) || photo>2 ||
       !tiffScalar(t,tags[274],1,&orientation) || orientation<1 || orientation>8 ||
       !tiffScalar(t,tags[277],1,&samples) ||
       !tiffScalar(t,tags[278],UINT32_MAX,&rows) || !rows ||
       !tiffScalar(t,tags[284],1,&planar) || planar!=1 ||
       !tiffScalar(t,tags[266],1,&fill) || fill!=1 ||
       !tiffScalar(t,tags[317],1,&predictor) || predictor!=1)return NULL;
    unsigned base=photo==2 ? 3 : 1,alpha=0;
    if(samples!=base && samples!=base+1)return NULL;
    if(samples==base+1) {
        uint32_t extra;
        if(!tags[338] || !tiffScalar(t,tags[338],0,&extra) || (extra!=1 && extra!=2))return NULL;
        alpha=extra;
    } else if(tags[338])return NULL;
    if(!tags[258])return NULL;
    uint32_t bits=tiff32(t,tags[258]+4);
    if(bits!=1 && bits!=samples)return NULL;
    for(unsigned i=0;i<samples;++i) {
        uint32_t value;
        if(!tiffValue(t,tags[258],bits==1 ? 0 : i,&value) || value!=8)return NULL;
        if(tags[339] && (!tiffValue(t,tags[339],tiff32(t,tags[339]+4)==1 ? 0 : i,&value) || value!=1))return NULL;
    }
    uint32_t strips=(uint32_t)(((uint64_t)h+rows-1)/rows);
    if(!tags[273] || !tags[279] || tiff32(t,tags[273]+4)!=strips || tiff32(t,tags[279]+4)!=strips)return NULL;
    uint32_t *pixels=malloc((size_t)w*h*4);if(!pixels)return NULL;
    for(uint32_t strip=0,y=0;strip<strips;++strip) {
        uint32_t offset,bytes,lines=rows<h-y ? rows : h-y;
        size_t needed=(size_t)w*lines*samples;
        if(!tiffValue(t,tags[273],strip,&offset) || !tiffValue(t,tags[279],strip,&bytes) ||
           offset>length || bytes>length-offset || bytes<needed){free(pixels);return NULL;}
        const unsigned char *source=data+offset;
        for(size_t i=0;i<(size_t)w*lines;++i) {
            unsigned r=source[i*samples],g=base==1 ? r : source[i*samples+1],b=base==1 ? r : source[i*samples+2];
            unsigned a=alpha ? source[i*samples+base] : 255;
            if(photo==0)r=g=b=(alpha==1 ? a : 255)-r;
            if(alpha!=1){r=(r*a+127)/255;g=(g*a+127)/255;b=(b*a+127)/255;}
            if(r>a || g>a || b>a){free(pixels);return NULL;}
            pixels[(size_t)y*w+i]=(a<<24)|(r<<16)|(g<<8)|b;
        }
        y+=lines;
    }
    *width=(int)w;*height=(int)h;return pixels;
}

uint32_t *mineDecodeBitmap(const void *data, size_t length, int *width, int *height) {
    if(length>=6 && (!memcmp(data,"GIF87a",6) || !memcmp(data,"GIF89a",6))) {
        MineGIFDecoder *decoder=mineGIFCreate(data,length,width,height);
        uint32_t *pixels=NULL;
        if(decoder)mineGIFNext(decoder,&pixels);
        mineGIFClose(decoder);return pixels;
    }
    if(length>=4 && !memcmp(data,"icns",4))return iconFamily(data,length,width,height);
    if(length>=4 && (!memcmp(data,"II\052\000",4) || !memcmp(data,"MM\000\052",4)))
        return tiffBitmap(data,length,width,height);
    int w, h, channels;
    if (!length || length > INT_MAX ||
        !stbi_info_from_memory(data, (int)length, &w, &h, &channels) || w < 1 || h < 1 ||
        (int64_t)w * h > 32 * 1024 * 1024)
        return NULL;
    unsigned char *rgba = stbi_load_from_memory(data, (int)length, &w, &h, &channels, 4);
    if (!rgba)
        return NULL;
    *width = w;
    *height = h;
    return premultiply(rgba,w,h);
}

struct MineGIFDecoder {
    stbi__context input;
    stbi__gif gif;
    unsigned char background[3];
    int backgroundIndex,hasBackground,frames;
};
MineGIFDecoder *mineGIFCreate(const void *bytes,size_t length,int *width,int *height) {
    const unsigned char *p=bytes;
    if(!p || length<13 || length>INT_MAX ||
       (memcmp(p,"GIF87a",6) && memcmp(p,"GIF89a",6)))return NULL;
    int w=p[6]|p[7]<<8,h=p[8]|p[9]<<8;
    if(w<1 || h<1 || w>STBI_MAX_DIMENSIONS || h>STBI_MAX_DIMENSIONS || (int64_t)w*h>32*1024*1024)return NULL;
    size_t colors=(size_t)2<<(p[10]&7);
    if((p[10]&128) && (length<13+3*colors || p[11]>=colors))return NULL;
    MineGIFDecoder *d=calloc(1,sizeof(*d));if(!d)return NULL;
    stbi__start_mem(&d->input,p,(int)length);
    d->backgroundIndex=p[11];d->hasBackground=(p[10]&128)!=0;
    if(d->hasBackground)memcpy(d->background,p+13+3*d->backgroundIndex,3);
    *width=w;*height=h;return d;
}
static void gifBackground(MineGIFDecoder *d,unsigned char color[4]) {
    memcpy(color,d->background,3);
    color[3]=d->hasBackground && !((d->gif.eflags&1) && d->gif.transparent==d->backgroundIndex)?255:0;
    if(!color[3])memset(color,0,3);
}
int mineGIFNext(MineGIFDecoder *d,uint32_t **snapshot) {
    if(snapshot)*snapshot=NULL;
    if(!d)return -1;
    stbi__gif *g=&d->gif;
    if(g->out) {
        unsigned disposal=(g->eflags>>2)&7;
        unsigned char background[4];gifBackground(d,background);
        size_t count=(size_t)g->w*g->h;
        /* Keep the existing LZW/palette/interlace decoder. Disposal uses the
         * saved pre-frame canvas, not stb's multi-frame out-2*stride pointer.
         * Restoring background and restoring previous are distinct operations. */
        for(size_t i=0;i<count;++i)if(g->history[i]) {
            if(disposal==2)memcpy(g->out+i*4,background,4);
            else if(disposal==3)memcpy(g->out+i*4,g->background+i*4,4);
        }
        if(g->transparent>=0)g->pal[g->transparent][3]=255;
        g->eflags=0;g->transparent=-1;g->delay=0;
    }
    int components=0;
    unsigned char *frame=stbi__gif_load_next(&d->input,g,&components,4,NULL);
    if(frame==(unsigned char *)&d->input)return 0;
    if(!frame)return -1;
    size_t count=(size_t)g->w*g->h,bytes=count*4;
    if(!d->frames) {
        unsigned char background[4];gifBackground(d,background);
        for(size_t i=0;i<count;++i) {
            memcpy(g->background+i*4,background,4);
            if(!g->history[i])memcpy(g->out+i*4,background,4);
        }
    }
    ++d->frames;
    if(snapshot) {
        unsigned char *copy=malloc(bytes);if(!copy)return -1;
        memcpy(copy,frame,bytes);*snapshot=premultiply(copy,g->w,g->h);
    }
    return 1;
}
void mineGIFClose(MineGIFDecoder *d) {
    if(!d)return;
    STBI_FREE(d->gif.out);STBI_FREE(d->gif.background);STBI_FREE(d->gif.history);free(d);
}
