// SPDX-License-Identifier: MIT -- memory-only sound decoding with pinned LGPL FFmpeg.
#include "../../sdk/include/mine/sound_file_abi.h"
extern "C" {
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/channel_layout.h>
#include <libavutil/samplefmt.h>
#include <libavutil/mathematics.h>
#include <libswresample/swresample.h>
}
#include <algorithm>
#include <cerrno>
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <cmath>
#include <memory>
#include <new>
#include <string>
#include <vector>
namespace {
struct Input {const uint8_t *data;int64_t size,position;};
int readMemory(void *opaque,uint8_t *data,int size) {
    auto &in=*static_cast<Input *>(opaque);
    if(size<=0)return AVERROR(EINVAL);
    int amount=int(std::min<int64_t>(size,in.size-in.position));
    if(!amount)return AVERROR_EOF;
    std::memcpy(data,in.data+in.position,amount);in.position+=amount;return amount;
}
int64_t seekMemory(void *opaque,int64_t offset,int mode) {
    auto &in=*static_cast<Input *>(opaque);
    mode&=~AVSEEK_FORCE;
    if(mode==AVSEEK_SIZE)return in.size;
    int64_t base=mode==SEEK_SET?0:mode==SEEK_CUR?in.position:mode==SEEK_END?in.size:-1;
    if(base<0 || offset < -base || offset > in.size-base)return AVERROR(EINVAL);
    in.position=base+offset;return in.position;
}
bool allowedBuild() {
    const char *license=avcodec_license(),*configuration=avcodec_configuration();
    return license && configuration && std::strstr(license,"LGPL") &&
        !std::strstr(configuration,"--enable-gpl") && !std::strstr(configuration,"--enable-nonfree");
}
uint32_t speakerPosition(AVChannel channel) {
    switch(channel) {
    case AV_CHAN_FRONT_LEFT:return MINE_SOUND_POSITION_FRONT_LEFT;
    case AV_CHAN_FRONT_RIGHT:return MINE_SOUND_POSITION_FRONT_RIGHT;
    case AV_CHAN_FRONT_CENTER:return MINE_SOUND_POSITION_FRONT_CENTER;
    case AV_CHAN_LOW_FREQUENCY:return MINE_SOUND_POSITION_LFE;
    case AV_CHAN_BACK_LEFT:return MINE_SOUND_POSITION_REAR_LEFT;
    case AV_CHAN_BACK_RIGHT:return MINE_SOUND_POSITION_REAR_RIGHT;
    case AV_CHAN_FRONT_LEFT_OF_CENTER:return MINE_SOUND_POSITION_FRONT_LEFT_OF_CENTER;
    case AV_CHAN_FRONT_RIGHT_OF_CENTER:return MINE_SOUND_POSITION_FRONT_RIGHT_OF_CENTER;
    case AV_CHAN_BACK_CENTER:return MINE_SOUND_POSITION_REAR_CENTER;
    case AV_CHAN_SIDE_LEFT:return MINE_SOUND_POSITION_SIDE_LEFT;
    case AV_CHAN_SIDE_RIGHT:return MINE_SOUND_POSITION_SIDE_RIGHT;
    case AV_CHAN_TOP_CENTER:return MINE_SOUND_POSITION_TOP_CENTER;
    case AV_CHAN_TOP_FRONT_LEFT:return MINE_SOUND_POSITION_TOP_FRONT_LEFT;
    case AV_CHAN_TOP_FRONT_CENTER:return MINE_SOUND_POSITION_TOP_FRONT_CENTER;
    case AV_CHAN_TOP_FRONT_RIGHT:return MINE_SOUND_POSITION_TOP_FRONT_RIGHT;
    case AV_CHAN_TOP_BACK_LEFT:return MINE_SOUND_POSITION_TOP_REAR_LEFT;
    case AV_CHAN_TOP_BACK_CENTER:return MINE_SOUND_POSITION_TOP_REAR_CENTER;
    case AV_CHAN_TOP_BACK_RIGHT:return MINE_SOUND_POSITION_TOP_REAR_RIGHT;
    default:return UINT32_MAX;
    }
}
int decodedLayout(const AVChannelLayout &source,mine_sound_layout &output,bool explicitSpeakers) {
    output={sizeof(output),uint32_t(source.nb_channels),{}};
    if(source.nb_channels<1||source.nb_channels>MINE_SOUND_MAX_CHANNELS)
        return MINE_SOUND_FILE_UNSUPPORTED;
    if(!explicitSpeakers && source.nb_channels==1 && (source.order==AV_CHANNEL_ORDER_UNSPEC ||
        (source.order==AV_CHANNEL_ORDER_NATIVE &&
         av_channel_layout_channel_from_index(&source,0)==AV_CHAN_FRONT_CENTER))) {
        output.positions[0]=MINE_SOUND_POSITION_MONO;return MINE_SOUND_FILE_OK;
    }
    if(source.order==AV_CHANNEL_ORDER_UNSPEC) {
        if(explicitSpeakers||!mine_sound_default_layout(uint32_t(source.nb_channels),&output))
            return MINE_SOUND_FILE_UNSUPPORTED;
        return MINE_SOUND_FILE_OK;
    }
    if(source.order!=AV_CHANNEL_ORDER_NATIVE && source.order!=AV_CHANNEL_ORDER_CUSTOM)
        return MINE_SOUND_FILE_UNSUPPORTED;
    uint32_t mask=0;
    for(unsigned i=0;i<unsigned(source.nb_channels);++i) {
        uint32_t position=speakerPosition(av_channel_layout_channel_from_index(&source,i));
        if(position==UINT32_MAX||(mask&position))return MINE_SOUND_FILE_UNSUPPORTED;
        mask|=position;output.positions[i]=position;
    }
    return MINE_SOUND_FILE_OK;
}
// The public Extensible mask carries speaker intent. Its PCM GUID also
// disambiguates valid24/container32 integer samples from legacy CoolEdit F24.
struct WaveMetadata {
    bool explicitSpeakers=false,integer24in32=false;
    uint32_t channels=0,rate=0;
};
WaveMetadata waveMetadata(const uint8_t *data,uint64_t bytes) {
    if(bytes<12||std::memcmp(data+8,"WAVE",4))return {};
    bool little=!std::memcmp(data,"RIFF",4)||!std::memcmp(data,"RF64",4)||!std::memcmp(data,"BW64",4);
    if(!little&&std::memcmp(data,"RIFX",4))return {};
    auto word=[little](const uint8_t *p){return little?uint32_t(p[0])|(uint32_t(p[1])<<8)|(uint32_t(p[2])<<16)|(uint32_t(p[3])<<24):uint32_t(p[3])|(uint32_t(p[2])<<8)|(uint32_t(p[1])<<16)|(uint32_t(p[0])<<24);};
    auto half=[little](const uint8_t *p){return little?uint16_t(p[0]|p[1]<<8):uint16_t(p[0]<<8|p[1]);};
    uint32_t declared=word(data+4);uint64_t end=declared==UINT32_MAX?bytes:std::min<uint64_t>(bytes,uint64_t(declared)+8);
    for(uint64_t at=12;at<=end&&end-at>=8;) {
        uint32_t length=word(data+at+4);uint64_t start=at+8;if(length>end-start)return {};
        if(!std::memcmp(data+at,"fmt ",4)&&length>=40) {
            WaveMetadata result;
            if(half(data+start)!=0xfffe)return result;
            result.explicitSpeakers=word(data+start+20)!=0;
            static const uint8_t pcmGUID[16]={1,0,0,0,0,0,16,0,128,0,0,170,0,56,155,113};
            uint32_t channels=half(data+start+2),rate=word(data+start+4),block=half(data+start+12),extra=half(data+start+16);
            if(little&&extra>=22&&extra<=length-18&&half(data+start+14)==32&&half(data+start+18)==24&&
               !std::memcmp(data+start+24,pcmGUID,16)&&channels&&channels<=MINE_SOUND_MAX_CHANNELS&&rate&&
               block==channels*4&&uint64_t(rate)*block==word(data+start+8)) {
                result.integer24in32=true;result.channels=channels;result.rate=rate;
            }
            return result;
        }
        uint64_t next=start+length;if(length&1){if(next==end)return {};++next;}at=next;
    }
    return {};
}
// CAF's public chan chunk distinguishes standard Mono (tag100, label42)
// from a single positioned Center (bitmap4, label3). FFmpeg canonicalizes
// those to the same layout, so retain this intent before decoding. Speaker
// positions and PCM still come from the validated decoder, not this reader.
bool declaredCAFSpeakers(const uint8_t *data,uint64_t bytes) {
    if(bytes<8||std::memcmp(data,"caff",4))return false;
    auto word=[](const uint8_t *p){return uint32_t(p[0])<<24|uint32_t(p[1])<<16|uint32_t(p[2])<<8|p[3];};
    bool positioned=false;
    for(uint64_t at=8;at<=bytes&&bytes-at>=12;) {
        uint64_t length=uint64_t(word(data+at+4))<<32|word(data+at+8),start=at+12;
        // Only a terminal audio-data chunk may extend through EOF.
        if(length==UINT64_MAX&&!std::memcmp(data+at,"data",4))break;
        if(length>INT64_MAX||length>bytes-start)return false;
        if(!std::memcmp(data+at,"chan",4)) {
            if(length<12)return false;
            uint32_t tag=word(data+start),bitmap=word(data+start+4),count=word(data+start+8);
            if(uint64_t(count)*20>length-12)return false;
            if(tag==0) {
                positioned=false;
                for(uint32_t i=0;i<count;i++)if(word(data+start+12+uint64_t(i)*20)!=42)positioned=true;
            }else if(tag==uint32_t(1)<<16)positioned=bitmap!=0;
            else positioned=tag!=((100u<<16)|1u);
        }
        at=start+length;
    }
    return positioned;
}
// Public AIFF/CAF PCM timing must survive the decoder's integral sample-rate
// field. Sample frames are per channel, not the number of scalar samples.
struct SourceTiming {
    double rate=0;uint64_t frames=0;bool pcm=false,invalid=false,explicitSpeakers=false;
};
SourceTiming sourceTiming(const uint8_t *p,uint64_t bytes) {
    SourceTiming out;
    auto word=[](const uint8_t *b){return uint32_t(b[0])<<24|uint32_t(b[1])<<16|uint32_t(b[2])<<8|b[3];};
    auto wide=[&](const uint8_t *b){return uint64_t(word(b))<<32|word(b+4);};
    if(bytes>=12&&!std::memcmp(p,"FORM",4)&&(!std::memcmp(p+8,"AIFF",4)||!std::memcmp(p+8,"AIFC",4))) {
        bool aifc=!std::memcmp(p+8,"AIFC",4);uint64_t end=uint64_t(word(p+4))+8;
        if(end>bytes||end<12){out.invalid=true;return out;}
        for(uint64_t at=12;at<end;) {
            if(end-at<8){out.invalid=true;return out;}
            uint64_t n=word(p+at+4),start=at+8;if(n>end-start){out.invalid=true;return out;}
            if(!std::memcmp(p+at,"COMM",4)) {
                if(n<(aifc?22u:18u)||out.rate){out.invalid=true;return out;}
                uint16_t exponent=uint16_t(p[start+8])<<8|p[start+9];uint64_t mantissa=wide(p+start+10);
                out.rate=std::ldexp(double(mantissa),int(exponent)-16383-63);out.frames=word(p+start+2);
                out.pcm=!aifc||!std::memcmp(p+start+18,"NONE",4)||!std::memcmp(p+start+18,"twos",4)||
                    !std::memcmp(p+start+18,"sowt",4)||!std::memcmp(p+start+18,"fl32",4)||!std::memcmp(p+start+18,"FL32",4)||
                    !std::memcmp(p+start+18,"fl64",4)||!std::memcmp(p+start+18,"FL64",4);
                if(exponent&0x8000||!(mantissa>>63)||!std::isfinite(out.rate)||out.rate<1||out.rate>INT_MAX)out.invalid=true;
            }
            if(!std::memcmp(p+at,"CHAN",4)) {
                if(n<12||uint64_t(word(p+start+8))*20>n-12){out.invalid=true;return out;}
                uint32_t tag=word(p+start),bitmap=word(p+start+4),count=word(p+start+8);
                if(tag==0){out.explicitSpeakers=false;for(uint32_t i=0;i<count;i++)if(word(p+start+12+uint64_t(i)*20)!=42)out.explicitSpeakers=true;}
                else if(tag==uint32_t(1)<<16)out.explicitSpeakers=bitmap!=0;
                else out.explicitSpeakers=tag!=((100u<<16)|1u);
            }
            uint64_t next=start+n+(n&1);if(next>end){out.invalid=true;return out;}at=next;
        }
    }else if(bytes>=8&&!std::memcmp(p,"caff",4)) {
        uint32_t packetBytes=0;uint64_t dataBytes=0;bool hasData=false,hasDesc=false;
        for(uint64_t at=8;at<bytes;) {
            if(bytes-at<12){out.invalid=true;return out;}uint64_t n=wide(p+at+4),start=at+12;
            if(n==UINT64_MAX&&!std::memcmp(p+at,"data",4))n=bytes-start;
            if(n>bytes-start){out.invalid=true;return out;}
            if(!std::memcmp(p+at,"desc",4)) {
                if(n<32||hasDesc){out.invalid=true;return out;}hasDesc=true;uint64_t bits=wide(p+start);std::memcpy(&out.rate,&bits,8);
                out.pcm=!std::memcmp(p+start+8,"lpcm",4)&&word(p+start+20)==1;packetBytes=word(p+start+16);
                if(!std::isfinite(out.rate)||out.rate<1||out.rate>INT_MAX)out.invalid=true;
            }else if(!std::memcmp(p+at,"data",4)) {
                if(hasData||n<4){out.invalid=true;return out;}hasData=true;dataBytes=n-4;
            }
            at=start+n;
        }
        if(out.pcm){if(!packetBytes||!hasData||dataBytes%packetBytes)out.invalid=true;else out.frames=dataBytes/packetBytes;}
    }
    return out;
}
struct PCM {
    std::vector<float> samples;uint32_t rate=0,channels=0;
    mine_sound_layout layout{sizeof(layout),0,{}};
    int layoutStatus=MINE_SOUND_FILE_UNSUPPORTED;
    double sourceRate=0;uint64_t sourceFrames=0;
};
struct Decode {
    AVFormatContext *format=nullptr;AVIOContext *io=nullptr;
    AVCodecContext *codec=nullptr;AVFrame *frame=av_frame_alloc();
    AVPacket *packet=av_packet_alloc();SwrContext *resampler=nullptr;
    AVChannelLayout layout{};int sampleFormat=-1,rate=0;bool explicitSpeakers=false;SourceTiming timing;
    ~Decode() {
        swr_free(&resampler);av_channel_layout_uninit(&layout);
        av_packet_free(&packet);av_frame_free(&frame);avcodec_free_context(&codec);
        avformat_close_input(&format);
        if(io){av_freep(&io->buffer);avio_context_free(&io);}
    }
    int convert(PCM &out,bool drain=false) {
        if(!drain) {
            if(std::getenv("MINE_TRACE_SOUND_FILE"))std::fprintf(stderr,"sound-frame samples=%d pts=%lld duration=%lld frame_tb=%d/%d pkt_tb=%d/%d rate=%d\n",frame->nb_samples,(long long)frame->pts,(long long)frame->duration,frame->time_base.num,frame->time_base.den,codec->pkt_timebase.num,codec->pkt_timebase.den,frame->sample_rate);
            int channels=frame->ch_layout.nb_channels,frequency=frame->sample_rate;
            if(channels<1 || channels>32 || frequency<=0 || frame->nb_samples<0)
                return MINE_SOUND_FILE_UNSUPPORTED;
            if(!resampler) {
                if(av_channel_layout_copy(&layout,&frame->ch_layout)<0)return MINE_SOUND_FILE_NOMEM;
                rate=frequency;sampleFormat=frame->format;out.channels=channels;
                out.sourceRate=timing.pcm?timing.rate:double(frequency);
                // Integral label for the 40-byte ABI only. Do not resample onto
                // it: playback keeps sourceRate, and Pulse rounds only its format.
                out.rate=uint32_t(std::floor(out.sourceRate+0.5));
                if(!out.rate)return MINE_SOUND_FILE_UNSUPPORTED;
                int inputRate=rate,outputRate=rate;
                out.layoutStatus=decodedLayout(layout,out.layout,explicitSpeakers);
                if(swr_alloc_set_opts2(&resampler,&layout,AV_SAMPLE_FMT_FLT,outputRate,
                       &layout,AVSampleFormat(sampleFormat),inputRate,0,nullptr)<0 || swr_init(resampler)<0)
                    return MINE_SOUND_FILE_FAILED;
            } else if(frequency!=rate || sampleFormat!=frame->format ||
                      av_channel_layout_compare(&layout,&frame->ch_layout)!=0) {
                // This immutable PCM representation has one rate/layout.
                // A midstream change must not be silently played at the wrong rate.
                return MINE_SOUND_FILE_UNSUPPORTED;
            }
        }
        if(!resampler)return MINE_SOUND_FILE_OK;
        int inputFrames=drain?0:frame->nb_samples;
        // A container may end within the codec's final fixed-size frame.
        // Preserve its public decoded-frame duration instead of publishing
        // padded AAC samples as additional audible time. Skip unknown timing.
        if(!drain && !timing.pcm && frame->duration>0 && codec->pkt_timebase.num>0 && codec->pkt_timebase.den>0) {
            int64_t valid=av_rescale_q(frame->duration,codec->pkt_timebase,AVRational{1,rate});
            if(valid>=0 && valid<inputFrames)inputFrames=int(valid);
        }
        if(!drain&&timing.pcm)inputFrames=int(std::min<uint64_t>(inputFrames,
            timing.frames>out.sourceFrames?timing.frames-out.sourceFrames:0));
        if(!drain)out.sourceFrames+=inputFrames;
        int capacity=swr_get_out_samples(resampler,inputFrames);
        if(capacity<0)return MINE_SOUND_FILE_FAILED;
        if(!capacity)return MINE_SOUND_FILE_OK;
        size_t old=out.samples.size();
        if(size_t(capacity)>(out.samples.max_size()-old)/out.channels)return MINE_SOUND_FILE_NOMEM;
        out.samples.resize(old+size_t(capacity)*out.channels);
        uint8_t *destination=reinterpret_cast<uint8_t *>(out.samples.data()+old);
        std::vector<const uint8_t *> planes;
        if(!drain) {
            int count=av_sample_fmt_is_planar(AVSampleFormat(frame->format))?out.channels:1;
            for(int i=0;i<count;i++)planes.push_back(frame->extended_data[i]);
        }
        int converted=swr_convert(resampler,&destination,capacity,
                                  drain?nullptr:planes.data(),inputFrames);
        if(converted<0){out.samples.resize(old);return MINE_SOUND_FILE_FAILED;}
        out.samples.resize(old+size_t(converted)*out.channels);return MINE_SOUND_FILE_OK;
    }
    int receive(PCM &out) {
        for(;;) {
            int result=avcodec_receive_frame(codec,frame);
            if(result==AVERROR(EAGAIN) || result==AVERROR_EOF)return MINE_SOUND_FILE_OK;
            if(result<0)return MINE_SOUND_FILE_FAILED;
            int status=convert(out);av_frame_unref(frame);if(status)return status;
        }
    }
};
}
extern "C" int mine_sound_file_decode(const uint8_t *data,uint64_t bytes,mine_sound_pcm *out) {
    if(!out || out->struct_size!=sizeof(*out))return MINE_SOUND_FILE_INVALID;
    *out={sizeof(*out),0,0,0,0,nullptr,0};
    if(!data || !bytes || bytes>INT64_MAX)return MINE_SOUND_FILE_INVALID;
    if(!allowedBuild())return MINE_SOUND_FILE_UNSUPPORTED;
    try {
        Input input{data,int64_t(bytes),0};Decode d;auto pcm=std::make_unique<PCM>();
        d.timing=sourceTiming(data,bytes);
        if(d.timing.invalid)return MINE_SOUND_FILE_INVALID;
        WaveMetadata wave=waveMetadata(data,bytes);
        d.explicitSpeakers=wave.explicitSpeakers||declaredCAFSpeakers(data,bytes)||d.timing.explicitSpeakers;
        if(!d.frame || !d.packet)return MINE_SOUND_FILE_NOMEM;
        d.format=avformat_alloc_context();uint8_t *buffer=static_cast<uint8_t *>(av_malloc(32768));
        if(!d.format || !buffer){av_free(buffer);return MINE_SOUND_FILE_NOMEM;}
        d.io=avio_alloc_context(buffer,32768,0,&input,readMemory,nullptr,seekMemory);
        if(!d.io){av_free(buffer);return MINE_SOUND_FILE_NOMEM;}
        d.format->pb=d.io;d.format->flags|=AVFMT_FLAG_CUSTOM_IO;
        if(avformat_open_input(&d.format,nullptr,nullptr,nullptr)<0)return MINE_SOUND_FILE_INVALID;
        if(wave.integer24in32)for(unsigned i=0;i<d.format->nb_streams;i++) {
            auto *par=d.format->streams[i]->codecpar;
            if(par->codec_type==AVMEDIA_TYPE_AUDIO&&par->ch_layout.nb_channels==int(wave.channels)&&
               par->sample_rate==int(wave.rate)&&par->block_align==int(wave.channels*4)&&
               (par->codec_id==AV_CODEC_ID_PCM_F24LE||par->codec_id==AV_CODEC_ID_PCM_S24LE||par->codec_id==AV_CODEC_ID_PCM_S32LE)) {
                // Extensible PCM integers are high aligned in their container.
                // Decode signed32 directly; no gain or post-scaling heuristic.
                par->codec_id=AV_CODEC_ID_PCM_S32LE;
                par->bits_per_coded_sample=32;par->bits_per_raw_sample=24;
            }
        }
        // This API produces sound only. Do not decode known video tracks while
        // probing an audio-bearing movie just to discard their pictures.
        for(unsigned i=0;i<d.format->nb_streams;i++)
            if(d.format->streams[i]->codecpar->codec_type==AVMEDIA_TYPE_VIDEO)
                d.format->streams[i]->discard=AVDISCARD_ALL;
        if(avformat_find_stream_info(d.format,nullptr)<0)return MINE_SOUND_FILE_INVALID;
        const AVCodec *codec=nullptr;
        int stream=av_find_best_stream(d.format,AVMEDIA_TYPE_AUDIO,-1,-1,&codec,0);
        if(stream<0 || !codec)return MINE_SOUND_FILE_UNSUPPORTED;
        d.codec=avcodec_alloc_context3(codec);if(!d.codec)return MINE_SOUND_FILE_NOMEM;
        d.codec->pkt_timebase=d.format->streams[stream]->time_base;
        if(avcodec_parameters_to_context(d.codec,d.format->streams[stream]->codecpar)<0 ||
           avcodec_open2(d.codec,codec,nullptr)<0)return MINE_SOUND_FILE_UNSUPPORTED;
        int read;
        while((read=av_read_frame(d.format,d.packet))>=0) {
            int result=0;
            if(d.packet->stream_index==stream) {
                result=avcodec_send_packet(d.codec,d.packet);
                if(result==AVERROR(EAGAIN)) {
                    int status=d.receive(*pcm);if(status)return status;
                    result=avcodec_send_packet(d.codec,d.packet);
                }
                if(result>=0)result=d.receive(*pcm);
            }
            av_packet_unref(d.packet);
            if(result)return result>0?result:MINE_SOUND_FILE_FAILED;
        }
        if(read!=AVERROR_EOF)return MINE_SOUND_FILE_FAILED;
        if(avcodec_send_packet(d.codec,nullptr)<0)return MINE_SOUND_FILE_FAILED;
        int status=d.receive(*pcm);if(status)return status;
        size_t before;
        do{before=pcm->samples.size();status=d.convert(*pcm,true);if(status)return status;}while(pcm->samples.size()!=before);
        if(d.timing.pcm&&pcm->sourceFrames!=d.timing.frames)return MINE_SOUND_FILE_INVALID;
        if(!pcm->channels || pcm->samples.empty())return MINE_SOUND_FILE_INVALID;
        out->sample_rate=pcm->rate;out->channels=pcm->channels;
        out->frame_count=pcm->samples.size()/pcm->channels;out->samples=pcm->samples.data();
        out->owner=reinterpret_cast<uintptr_t>(pcm.release());return MINE_SOUND_FILE_OK;
    } catch(const std::bad_alloc &) {return MINE_SOUND_FILE_NOMEM;}
}
extern "C" int mine_sound_file_layout(uintptr_t owner,mine_sound_layout *output) {
    if(!owner||!output||output->struct_size!=sizeof(*output))return MINE_SOUND_FILE_INVALID;
    auto &pcm=*reinterpret_cast<const PCM *>(owner);
    if(pcm.layoutStatus)return pcm.layoutStatus;
    *output=pcm.layout;return MINE_SOUND_FILE_OK;
}
extern "C" int mine_sound_file_timing(uintptr_t owner,mine_sound_timing *output) {
    if(!owner||!output||output->struct_size!=sizeof(*output))return MINE_SOUND_FILE_INVALID;
    const auto &pcm=*reinterpret_cast<const PCM *>(owner);
    *output={sizeof(*output),0,pcm.sourceRate,pcm.sourceFrames};return MINE_SOUND_FILE_OK;
}
extern "C" void mine_sound_file_release(uintptr_t owner) {delete reinterpret_cast<PCM *>(owner);}
namespace mine {
uintptr_t sound_file_symbol(const std::string &name) {
    if(name=="_mine_host_sound_file_decode")return reinterpret_cast<uintptr_t>(&mine_sound_file_decode);
    if(name=="_mine_host_sound_file_layout")return reinterpret_cast<uintptr_t>(&mine_sound_file_layout);
    if(name=="_mine_host_sound_file_timing")return reinterpret_cast<uintptr_t>(&mine_sound_file_timing);
    if(name=="_mine_host_sound_file_release")return reinterpret_cast<uintptr_t>(&mine_sound_file_release);
    return 0;
}
}
