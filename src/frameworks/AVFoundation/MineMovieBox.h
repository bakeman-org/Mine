/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <errno.h>
#include <stdint.h>
#include <unistd.h>

typedef struct { uint64_t begin, end; uint32_t kind; } MovieBox;
typedef struct { size_t start,payload,end;uint32_t type; } MovieAtom;
#define FOURCC(a,b,c,d) (((uint32_t)(a)<<24)|((uint32_t)(b)<<16)|((uint32_t)(c)<<8)|(uint32_t)(d))
static inline uint32_t big32(const uint8_t *p) {
    return FOURCC(p[0],p[1],p[2],p[3]);
}
static inline uint64_t big64(const uint8_t *p) { return (uint64_t)big32(p)<<32 | big32(p+4); }

static inline bool movieAtomAt(const uint8_t *bytes,size_t start,size_t limit,MovieAtom *out) {
    if (start>limit || limit-start<8)return false;
    uint64_t size=big32(bytes+start);
    unsigned header=8;
    if (size==1) {
        if (limit-start<16)return false;
        size=big64(bytes+start+8);
        header=16;
    } else if (!size)size=limit-start;
    if (size<header || size>limit-start)return false;
    MovieAtom atom={start,start+header,start+(size_t)size,big32(bytes+start+4)};
    *out=atom;
    return true;
}

static inline bool readAt(int fd, uint64_t offset, void *value, size_t bytes) {
    uint8_t *p = (uint8_t *)value;
    while (bytes) {
        ssize_t readBytes = pread(fd,p,bytes,(off_t)offset);
        if (readBytes < 0 && errno == EINTR) continue;
        if (readBytes <= 0) return false;
        p += readBytes; offset += readBytes; bytes -= readBytes;
    }
    return true;
}

typedef enum { MovieBoxInvalid, MovieBoxComplete, MovieBoxIncomplete } MovieBoxStatus;

static inline MovieBoxStatus movieBoxStatus(int fd,uint64_t position,uint64_t limit,MovieBox *out) {
    uint8_t head[16];
    if (position>limit) return MovieBoxInvalid;
    if (limit-position<8 || !readAt(fd,position,head,8)) return MovieBoxIncomplete;
    uint64_t length=big32(head),header=8;
    uint32_t kind=big32(head+4);
    out->kind=kind;
    if (length==1) {
        if (limit-position<16 || !readAt(fd,position+8,head+8,8)) return MovieBoxIncomplete;
        header=16;length=big64(head+8);
    } else if (!length) length=limit-position;
    if (length<header) return MovieBoxInvalid;
    if (length>limit-position) return MovieBoxIncomplete;
    out->begin=position+header;
    out->end=position+length;
    return MovieBoxComplete;
}

static inline bool boxAt(int fd,uint64_t position,uint64_t limit,MovieBox *out) {
    return movieBoxStatus(fd,position,limit,out)==MovieBoxComplete;
}

static inline bool findBox(int fd, MovieBox parent, uint32_t kind, MovieBox *out) {
    uint64_t position = parent.begin;
    for (unsigned i=0; position<parent.end && i<4096; i++) {
        MovieBox box;
        if (!boxAt(fd,position,parent.end,&box)) return false;
        if (box.kind == kind) { *out = box; return true; }
        position = box.end;
    }
    return false;
}



/* A growable QuickTime/ISO BMFF file can end halfway through a new moof/mdat
 * pair. Readers use the last complete prefix so a partial packet at EOF
 * cannot invalidate samples in earlier fragments. Ordinary files keep their
 * original size and continue to reject malformed data in the regular parser. */
static inline uint64_t movieFragmentReadableEnd(int fd,uint64_t limit) {
    uint64_t pos=0,fragment=0,complete=0;
    bool fragmented=false,header=false;
    while (pos<limit) {
        MovieBox box={0,0,0};
        MovieBoxStatus status=movieBoxStatus(fd,pos,limit,&box);
        if (status==MovieBoxInvalid) return limit;
        if (status==MovieBoxIncomplete) {
            if (fragment && (box.kind==0 || box.kind==FOURCC('m','d','a','t'))) return fragment;
            if (complete && (box.kind==0 || box.kind==FOURCC('m','o','o','f') ||
                box.kind==FOURCC('m','f','r','a') || box.kind==FOURCC('s','i','d','x'))) return pos;
            return limit;
        }
        if (!header) {
            switch (box.kind) {
            case FOURCC('m','o','o','v'): {
                MovieBox entries;
                header=true;
                fragmented=findBox(fd,box,FOURCC('m','v','e','x'),&entries);
                if (!fragmented) return limit;
                break;
            }
            case FOURCC('f','t','y','p'):
            case FOURCC('m','d','a','t'):
            case FOURCC('f','r','e','e'):
            case FOURCC('w','i','d','e'):
            case FOURCC('s','k','i','p'):
                break;
            default:return limit;
            }
        } else if (box.kind==FOURCC('m','o','o','f')) {
            fragment=pos;
        } else if (fragment && box.kind==FOURCC('m','d','a','t')) {
            complete=box.end;
            fragment=0;
        }
        pos=box.end;
    }
    return fragment ? fragment : limit;
}
