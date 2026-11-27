/* SPDX-License-Identifier: MIT -- Standard MIDI file tracks and event lifetimes. */
#include <AudioToolbox/MusicPlayer.h>
#include <AudioToolbox/AudioFile.h>
#include <CoreFoundation/CFStream.h>
#include <limits.h>
#include <math.h>
#include <stddef.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    MusicTimeStamp time;
    size_t order;
    MusicEventType type;
    UInt32 length;
    union { MIDINoteMessage note; MIDIChannelMessage channel; ExtendedTempoEvent tempo; void *blob; } data;
} Event;
struct OpaqueMusicTrack {
    _Atomic unsigned refs;
    Event *events;
    size_t count, capacity;
    MusicTimeStamp length;
    int16_t resolution;
    Boolean tempo;
};
struct OpaqueMusicSequence { MusicTrack tempo; MusicTrack *tracks; size_t count, capacity; };
struct OpaqueMusicEventIterator { MusicTrack track; size_t index; };

static MusicTrack makeTrack(int16_t resolution,Boolean tempo) {
    MusicTrack track=calloc(1,sizeof(*track));
    if (track) {atomic_init(&track->refs,1);track->resolution=resolution;track->tempo=tempo;}
    return track;
}
static void releaseTrack(MusicTrack track) {
    if (!track || atomic_fetch_sub_explicit(&track->refs,1,memory_order_acq_rel)!=1)return;
    for (size_t i=0;i<track->count;++i)
        if (track->events[i].type==kMusicEventType_Meta || track->events[i].type==kMusicEventType_MIDIRawData)
            free(track->events[i].data.blob);
    free(track->events);free(track);
}
static void releaseTracks(MusicSequence sequence) {
    for (size_t i=0;i<sequence->count;++i)releaseTrack(sequence->tracks[i]);
    free(sequence->tracks);releaseTrack(sequence->tempo);
}
OSStatus NewMusicSequence(MusicSequence *out) {
    if (!out)return -50;
    *out=NULL;
    MusicSequence seq=calloc(1,sizeof(*seq));
    if (!seq)return -108;
    seq->tempo=makeTrack(480,1);
    if (!seq->tempo) {free(seq);return -108;}
    *out=seq;return 0;
}
OSStatus DisposeMusicSequence(MusicSequence sequence) {
    if (!sequence)return kAudioToolboxErr_NoSequence;
    releaseTracks(sequence);free(sequence);return 0;
}
static int addTrack(MusicSequence sequence,MusicTrack track) {
    if (sequence->count==sequence->capacity) {
        size_t capacity=sequence->capacity?sequence->capacity*2:8;
        if (capacity<sequence->capacity || capacity>SIZE_MAX/sizeof(track))return 0;
        void *data=realloc(sequence->tracks,capacity*sizeof(track));
        if (!data)return 0;
        sequence->tracks=data;sequence->capacity=capacity;
    }
    sequence->tracks[sequence->count++]=track;return 1;
}
static size_t newEvent(MusicTrack track,MusicTimeStamp at,MusicEventType type,UInt32 length,size_t order) {
    if (track->count==track->capacity) {
        size_t capacity=track->capacity?track->capacity*2:64;
        if (capacity<track->capacity || capacity>SIZE_MAX/sizeof(Event))return SIZE_MAX;
        void *data=realloc(track->events,capacity*sizeof(Event));
        if (!data)return SIZE_MAX;
        track->events=data;track->capacity=capacity;
    }
    size_t index=track->count++;
    track->events[index]=(Event){.time=at,.type=type,.length=length,.order=order};
    if (track->length<at)track->length=at;
    return index;
}

typedef struct { const uint8_t *p,*end; } Cursor;
static uint32_t unsignedWord(const uint8_t *p,int little) {
    uint32_t value;memcpy(&value,p,4);return little?value:__builtin_bswap32(value);
}
static uint16_t unsignedHalf(const uint8_t *p) {return (uint16_t)p[0]<<8 | p[1];}
static int takeVarInt(Cursor *input,uint32_t *out) {
    uint32_t value=0;
    for (unsigned i=0;i<4 && input->p<input->end;++i) {
        uint8_t port=*input->p++;
        value=(value<<7)|(port&127);
        if (!(port&128)) {*out=value;return 1;}
    }
    return 0;
}
static int nextChunk(Cursor *input,uint32_t *id,int riff,Cursor *payload) {
    if (input->end-input->p<8)return 0;
    *id=unsignedWord(input->p,0);
    uint32_t length=unsignedWord(input->p+4,riff);
    input->p+=8;
    uint64_t consumed=(uint64_t)length+(riff?(length&1):0);
    if (consumed>(uint64_t)(input->end-input->p))return 0;
    *payload=(Cursor){input->p,input->p+length};input->p+=consumed;return 1;
}
static int unwrapRMID(Cursor *input) {
    if (input->end-input->p<12 || memcmp(input->p,"RIFF",4) || memcmp(input->p+8,"RMID",4))return 0;
    const uint32_t length=unsignedWord(input->p+4,1);
    if (length<4 || length>(uint64_t)(input->end-input->p-8))return 0;
    Cursor chunks={input->p+12,input->p+8+length};
    while (chunks.p<chunks.end) {
        uint32_t id;Cursor payload;
        if (!nextChunk(&chunks,&id,1,&payload))return 0;
        if (id=='data') {*input=payload;return 1;}
    }
    return 0;
}

typedef struct {
    MusicTrack tempo, channel[16], general;
    double ticksPerUnit;
    int16_t resolution;
    int split, smpte;
    size_t order;
} Parser;
typedef struct { MusicTrack track; size_t event,next; } PendingNote;
typedef struct {
    size_t head,tail;
    Boolean used;
} NoteQueue;
static MusicTrack trackFor(Parser *parser,MusicTrack original,int channel) {
    if (!parser->split)return original;
    MusicTrack *slot=channel<0?&parser->general:parser->channel+channel;
    if (!*slot)*slot=makeTrack(parser->resolution,0);
    return *slot;
}

static OSStatus appendMeta(Parser *parser,MusicTrack track,MusicTimeStamp time,unsigned type,
                           const uint8_t *bytes,UInt32 length) {
    if (type==0x51 && !parser->smpte) {
        if (length!=3)return kAudioFileInvalidFileError;
        uint32_t microseconds=(uint32_t)bytes[0]<<16|(uint32_t)bytes[1]<<8|bytes[2];
        if (!microseconds)return kAudioFileInvalidFileError;
        size_t index=newEvent(parser->tempo,time,kMusicEventType_ExtendedTempo,sizeof(ExtendedTempoEvent),parser->order++);
        if (index==SIZE_MAX)return -108;
        parser->tempo->events[index].data.tempo.bpm=60000000.0/microseconds;
        return 0;
    }
    size_t size=offsetof(MIDIMetaEvent,data)+length;
    MIDIMetaEvent *message=calloc(1,size>sizeof(*message)?size:sizeof(*message));
    if (!message)return -108;
    message->metaEventType=(UInt8)type;message->dataLength=length;
    if (length)memcpy(message->data,bytes,length);
    size_t index=newEvent(track,time,kMusicEventType_Meta,(UInt32)size,parser->order++);
    if (index==SIZE_MAX) {free(message);return -108;}
    track->events[index].data.blob=message;return 0;
}
static OSStatus appendRaw(Parser *parser,MusicTrack track,MusicTimeStamp time,unsigned status,
                          const uint8_t *bytes,UInt32 length) {
    UInt32 messageLength=length+(status==0xf0);
    size_t size=offsetof(MIDIRawData,data)+messageLength;
    MIDIRawData *message=calloc(1,size>sizeof(*message)?size:sizeof(*message));
    if (!message)return -108;
    message->length=messageLength;
    if (status==0xf0)message->data[0]=0xf0;
    if (length)memcpy(message->data+(status==0xf0),bytes,length);
    size_t index=newEvent(track,time,kMusicEventType_MIDIRawData,(UInt32)size,parser->order++);
    if (index==SIZE_MAX) {free(message);return -108;}
    track->events[index].data.blob=message;return 0;
}

static OSStatus parseTrack(Parser *parser,MusicTrack original,Cursor input) {
    uint64_t tick=0;
    MusicTimeStamp time=0;
    uint8_t running=0;
    NoteQueue pending[16][128]={0};
    PendingNote local[64],*notes=local;
    size_t noteCount=0,noteCapacity=sizeof(local)/sizeof(*local);
    OSStatus status=0;
    while (input.p<input.end) {
        uint32_t delta;
        if (!takeVarInt(&input,&delta) || input.p==input.end || __builtin_add_overflow(tick,delta,&tick)) {
            status=kAudioFileInvalidFileError;break;
        }
        time=tick/parser->ticksPerUnit;
        unsigned byte=*input.p;
        if (byte&0x80) {
            ++input.p;
            if (byte<0xf0)running=(uint8_t)byte;
            else running=0;
        } else if (running)byte=running;
        else {status=kAudioFileInvalidFileError;break;}
        if (byte==0xff || byte==0xf0 || byte==0xf7) {
            unsigned meta=0;
            UInt32 length;
            if (byte==0xff) {
                if (input.p==input.end) {status=kAudioFileInvalidFileError;break;}
                meta=*input.p++;
            }
            if (!takeVarInt(&input,&length) || length>(uint64_t)(input.end-input.p)) {
                status=kAudioFileInvalidFileError;break;
            }
            if (byte==0xff && meta==0x2f) {
                if (length)status=kAudioFileInvalidFileError;
                break;
            }
            MusicTrack target=(byte==0xff && meta==0x51 && !parser->smpte)?parser->tempo:trackFor(parser,original,-1);
            if (!target) {status=-108;break;}
            status=byte==0xff?appendMeta(parser,target,time,meta,input.p,length):
                appendRaw(parser,target,time,byte,input.p,length);
            if (status)break;
            input.p+=length;continue;
        }
        unsigned kind=byte&0xf0,channel=byte&15;
        unsigned operands=kind==0xc0 || kind==0xd0?1:2;
        if (byte>=0xf0 || (size_t)(input.end-input.p)<operands || input.p[0]&128 ||
            (operands==2 && input.p[1]&128)) {status=kAudioFileInvalidFileError;break;}
        UInt8 note=input.p[0],value=operands==2?input.p[1]:0;
        input.p+=operands;
        MusicTrack target=trackFor(parser,original,channel);
        if (!target) {status=-108;break;}
        if (target->length<time)target->length=time;
        NoteQueue *queue=&pending[channel][note];
        if (kind==0x80 || (kind==0x90 && !value)) {
            if (queue->used) {
                PendingNote first=notes[queue->head];
                Event *event=first.track->events+first.event;
                event->data.note.duration=(float)(time-event->time);event->data.note.releaseVelocity=value;
                if (first.next==SIZE_MAX)queue->used=0;else queue->head=first.next;
            }
        } else if (kind==0x90) {
            if (noteCount==noteCapacity) {
                size_t newCapacity=noteCapacity*2;
                if (newCapacity<noteCapacity || newCapacity>SIZE_MAX/sizeof(*notes)) {status=-108;break;}
                PendingNote *next=malloc(newCapacity*sizeof(*next));
                if (!next) {status=-108;break;}
                memcpy(next,notes,noteCount*sizeof(*next));if (notes!=local)free(notes);
                notes=next;noteCapacity=newCapacity;
            }
            size_t index=newEvent(target,time,kMusicEventType_MIDINoteMessage,sizeof(MIDINoteMessage),parser->order++);
            if (index==SIZE_MAX) {status=-108;break;}
            target->events[index].data.note=(MIDINoteMessage){channel,note,value,0,0};
            notes[noteCount]=(PendingNote){target,index,SIZE_MAX};
            if (queue->used)notes[queue->tail].next=noteCount;else queue->head=noteCount;
            queue->used=1;queue->tail=noteCount++;
        } else {
            size_t index=newEvent(target,time,kMusicEventType_MIDIChannelMessage,sizeof(MIDIChannelMessage),parser->order++);
            if (index==SIZE_MAX) {status=-108;break;}
            target->events[index].data.channel=(MIDIChannelMessage){byte,note,value,0};
        }
    }
    if (!status) {
        if (original && original->length<time) original->length=time;
        for (unsigned channel=0;channel<16;++channel)for (unsigned note=0;note<128;++note) {
            NoteQueue queue=pending[channel][note];
            if (!queue.used)continue;
            for (size_t i=queue.head;i!=SIZE_MAX;i=notes[i].next) {
                MusicTrack target=notes[i].track;
                Event *event=target->events+notes[i].event;
                event->data.note.duration=(float)(time-event->time);
                if (target->length<time)target->length=time;
            }
        }
        if (parser->tempo->length<time)parser->tempo->length=time;
    }
    if (notes!=local)free(notes);
    return status;
}

static int eventOrder(const void *ap,const void *bp) {
    const Event *a=ap,*b=bp;
    if (a->time!=b->time)return a->time<b->time?-1:1;
    return (a->order>b->order)-(a->order<b->order);
}
static OSStatus loadMIDI(MusicSequence sequence,const uint8_t *p,size_t size,MusicSequenceLoadFlags flags) {
    if (!p || size<14 || size>PTRDIFF_MAX)return kAudioFileInvalidFileError;
    Cursor input={p,p+size},header;
    if (!memcmp(p,"RIFF",4) && !unwrapRMID(&input))return kAudioFileInvalidFileError;
    uint32_t id;
    if (!nextChunk(&input,&id,0,&header) || id!='MThd' || header.end-header.p<6)return kAudioFileInvalidFileError;
    unsigned format=unsignedHalf(header.p),channels=unsignedHalf(header.p+2);
    int16_t division=(int16_t)unsignedHalf(header.p+4);
    if (format>2 || !channels || (format==0 && channels!=1) || !division)return kAudioToolboxErr_InvalidSequenceType;
    Parser parser={.ticksPerUnit=division,.resolution=division,.split=(flags&kMusicSequenceLoadSMF_ChannelsToTracks)!=0,
                   .smpte=division<0};
    if (parser.smpte) {
        const int fps=-(int8_t)header.p[4];
        if ((fps!=24 && fps!=25 && fps!=29 && fps!=30) || !header.p[5])return kAudioToolboxErr_InvalidSequenceType;
        parser.ticksPerUnit=header.p[5]*(fps==29?30000.0/1001:fps);
    }
    struct OpaqueMusicSequence stage={.tempo=makeTrack(division,1)};
    if (!stage.tempo)return -108;
    parser.tempo=stage.tempo;
    OSStatus status=0;
    unsigned read=0;
    while (read<channels && input.p<input.end) {
        Cursor trackData;
        if (!nextChunk(&input,&id,0,&trackData)) {status=kAudioFileInvalidFileError;break;}
        if (id!='MTrk')continue;
        MusicTrack track=NULL;
        if (!parser.split) {
            track=makeTrack(division,0);
            if (!track || !addTrack(&stage,track)) {releaseTrack(track);status=-108;break;}
        }
        status=parseTrack(&parser,track,trackData);
        if (status)break;
        ++read;
    }
    if (!status && read!=channels)status=kAudioFileInvalidFileError;
    if (!status) {
        if (stage.tempo->count>1)qsort(stage.tempo->events,stage.tempo->count,sizeof(Event),eventOrder);
        if (parser.split) {
            for (unsigned i=0;i<17;++i) {
                MusicTrack *slot=i<16?parser.channel+i:&parser.general;
                MusicTrack track=*slot;
                if (!track)continue;
                if (track->count>1)qsort(track->events,track->count,sizeof(Event),eventOrder);
                if (!addTrack(&stage,track)) {status=-108;break;}
                *slot=NULL;
            }
        }
    }
    for (unsigned i=0;i<16;++i)releaseTrack(parser.channel[i]);
    releaseTrack(parser.general);
    if (status)releaseTracks(&stage);
    else {releaseTracks(sequence);*sequence=stage;}
    return status;
}

OSStatus MusicSequenceFileLoadData(MusicSequence sequence,CFDataRef data,MusicSequenceFileTypeID type,
                                   MusicSequenceLoadFlags flags) {
    if (!sequence)return kAudioToolboxErr_NoSequence;
    if (!data || flags&~kMusicSequenceLoadSMF_ChannelsToTracks)return -50;
    if (type!=kMusicSequenceFile_MIDIType && type!=kMusicSequenceFile_AnyType)return kAudioFileUnsupportedFileTypeError;
    return loadMIDI(sequence,CFDataGetBytePtr(data),(size_t)CFDataGetLength(data),flags);
}
OSStatus MusicSequenceFileLoad(MusicSequence sequence,CFURLRef url,MusicSequenceFileTypeID type,
                               MusicSequenceLoadFlags flags) {
    if (!sequence)return kAudioToolboxErr_NoSequence;
    if (!url)return -50;
    CFReadStreamRef stream=CFReadStreamCreateWithFile(NULL,url);
    if (!stream || !CFReadStreamOpen(stream)) {CFRelease(stream);return kAudioFileFileNotFoundError;}
    CFMutableDataRef bytes=CFDataCreateMutable(NULL,0);
    OSStatus status=bytes?0:-108;
    UInt8 buffer[8192];
    while (!status) {
        CFIndex length=CFReadStreamRead(stream,buffer,sizeof(buffer));
        if (length<=0) {if(length<0)status=kAudioFileUnspecifiedError;break;}
        if (length>INT_MAX-CFDataGetLength(bytes)) {status=kAudioFileDoesNotAllow64BitDataSizeError;break;}
        CFDataAppendBytes(bytes,buffer,length);
    }
    CFReadStreamClose(stream);CFRelease(stream);
    if (!status)status=MusicSequenceFileLoadData(sequence,bytes,type,flags);
    CFRelease(bytes);return status;
}
OSStatus MusicSequenceGetTrackCount(MusicSequence sequence,UInt32 *count) {
    if (!sequence)return kAudioToolboxErr_NoSequence;
    if (!count)return -50;
    *count=(UInt32)sequence->count;return 0;
}
OSStatus MusicSequenceGetIndTrack(MusicSequence sequence,UInt32 index,MusicTrack *out) {
    if (!sequence)return kAudioToolboxErr_NoSequence;
    if (!out)return -50;
    *out=NULL;
    if (index>=sequence->count)return kAudioToolboxErr_TrackIndexError;
    *out=sequence->tracks[index];return 0;
}
OSStatus MusicSequenceGetTempoTrack(MusicSequence sequence,MusicTrack *out) {
    if (!sequence)return kAudioToolboxErr_NoSequence;
    if (!out)return -50;
    *out=sequence->tempo;return 0;
}
OSStatus MusicTrackGetProperty(MusicTrack track,UInt32 property,void *out,UInt32 *size) {
    if (!track)return kAudioToolboxErr_TrackNotFound;
    if (!size)return -50;
    const void *value=NULL;UInt32 needed=0;
    const MusicTrackLoopInfo loop={0};
    const MusicTimeStamp zero=0;
    const UInt32 automated=0;
    const Boolean flag=0;
    switch (property) {
    case kSequenceTrackProperty_LoopInfo:value=&loop;needed=sizeof(loop);break;
    case kSequenceTrackProperty_OffsetTime:value=&zero;needed=sizeof(zero);break;
    case kSequenceTrackProperty_MuteStatus:case kSequenceTrackProperty_SoloStatus:value=&flag;needed=sizeof(flag);break;
    case kSequenceTrackProperty_AutomatedParameters:value=&automated;needed=sizeof(automated);break;
    case kSequenceTrackProperty_TrackLength:value=&track->length;needed=sizeof(track->length);break;
    case kSequenceTrackProperty_TimeResolution:
        if (!track->tempo)return kAudioFileUnsupportedPropertyError;
        value=&track->resolution;needed=sizeof(track->resolution);break;
    default:return kAudioFileUnsupportedPropertyError;
    }
    UInt32 available=*size;*size=needed;
    if (available<needed)return kAudioFileBadPropertySizeError;
    if (!out)return -50;
    memcpy(out,value,needed);return 0;
}
OSStatus NewMusicEventIterator(MusicTrack track,MusicEventIterator *out) {
    if (!out)return -50;
    *out=NULL;
    if (!track)return kAudioToolboxErr_TrackNotFound;
    MusicEventIterator iterator=calloc(1,sizeof(*iterator));
    if (!iterator)return -108;
    atomic_fetch_add_explicit(&track->refs,1,memory_order_relaxed);
    iterator->track=track;*out=iterator;return 0;
}
OSStatus DisposeMusicEventIterator(MusicEventIterator iterator) {
    if (!iterator)return -50;
    releaseTrack(iterator->track);free(iterator);return 0;
}
OSStatus MusicEventIteratorSeek(MusicEventIterator iterator,MusicTimeStamp time) {
    if (!iterator || isnan(time))return -50;
    size_t start=0,end=iterator->track->count;
    while (start<end) {
        size_t middle=start+(end-start)/2;
        if (iterator->track->events[middle].time<time)start=middle+1;else end=middle;
    }
    iterator->index=start;return 0;
}
OSStatus MusicEventIteratorNextEvent(MusicEventIterator iterator) {
    if (!iterator)return -50;
    if (iterator->index>=iterator->track->count)return kAudioToolboxErr_EndOfTrack;
    ++iterator->index;return 0;
}
OSStatus MusicEventIteratorHasCurrentEvent(MusicEventIterator iterator,Boolean *out) {
    if (!iterator || !out)return -50;
    *out=iterator->index<iterator->track->count;return 0;
}
OSStatus MusicEventIteratorGetEventInfo(MusicEventIterator iterator,MusicTimeStamp *time,MusicEventType *type,
                                        const void **data,UInt32 *size) {
    if (!iterator)return -50;
    if (iterator->index>=iterator->track->count)return kAudioToolboxErr_EndOfTrack;
    const Event *event=iterator->track->events+iterator->index;
    if (time)*time=event->time;
    if (type)*type=event->type;
    if (data)*data=(event->type==kMusicEventType_Meta || event->type==kMusicEventType_MIDIRawData)?
        event->data.blob:&event->data;
    if (size)*size=event->length;
    return 0;
}
