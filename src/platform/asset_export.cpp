// SPDX-License-Identifier: MIT -- packet-preserving remux through the locked LGPL FFmpeg.
#include "../../sdk/include/mine/asset_export_abi.h"
#include "../../sdk/include/mine/encode_abi.h"
#include "decode_encode.hpp"
#include "hdr10.hpp"
#include "../../sdk/include/mine/prores_abi.h"
#include "prores_encode.hpp"
extern "C" {
#include <libswscale/swscale.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/mathematics.h>
#include <libavutil/intreadwrite.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
}
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <algorithm>
#include <cerrno>
#include <climits>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <string>
#include <vector>

namespace mine {
namespace {
bool licensedExporter() {
    const char *license=avcodec_license(),*config=avcodec_configuration();
    return license && config && std::strstr(license,"LGPL") &&
        !std::strstr(config,"--enable-gpl") && !std::strstr(config,"--enable-nonfree");
}
const char *formatName(uint32_t type) {
    switch(type) {
    case MINE_EXPORT_MOV:return "mov";
    case MINE_EXPORT_MP4:return "mp4";
    case MINE_EXPORT_M4A:return "ipod";
    case MINE_EXPORT_WAVE:return "wav";
    default:return nullptr;
    }
}
int openPacketSpoolIn(const char *directory) {
    int fd = ::open(directory, O_TMPFILE | O_RDWR | O_CLOEXEC, 0600);
    if (fd >= 0) return fd;

    char path[PATH_MAX];
    const int length = std::snprintf(path, sizeof(path), "%s/mine-movie-packets-XXXXXX", directory);
    if (length < 0 || static_cast<size_t>(length) >= sizeof(path)) {
        errno = ENAMETOOLONG;
        return -1;
    }
    fd = ::mkostemp(path, O_CLOEXEC);
    if (fd >= 0 && ::unlink(path) != 0) {
        const int error = errno;
        ::close(fd);
        errno = error;
        return -1;
    }
    return fd;
}
FILE *openPacketSpool() {
    // A guest may have a writable temporary directory while the host /tmp is read-only.
    const char *directory = std::getenv("TMPDIR");
    int fd = directory && *directory ? openPacketSpoolIn(directory) : -1;
    if (fd < 0) fd = openPacketSpoolIn(P_tmpdir);
    if (fd < 0) return nullptr;
    FILE *file = ::fdopen(fd, "w+b");
    if (!file) {
        const int error = errno;
        ::close(fd);
        errno = error;
    }
    return file;
}
struct ExportFile {
    int fd=-1;
    int64_t position=0;
    AVIOContext *io=nullptr;
    // The MOV delay_moov option makes the first AVIO write part of the
    // initial fragment. Set the regular duration before another packet can
    // cut a fragment, even when one interleaver call drains many packets.
    void *fragmentOptions=nullptr;
    int64_t nextFragmentDuration=0;
    ~ExportFile() {
        if(io){av_freep(&io->buffer);avio_context_free(&io);}
        if(fd>=0)::close(fd);
    }
    static int read(void *opaque,uint8_t *bytes,int length) {
        auto &file=*static_cast<ExportFile *>(opaque);
        ssize_t result;
        do {result=pread(file.fd,bytes,length,file.position);}while(result<0 && errno==EINTR);
        if(result<0)return AVERROR(errno);
        if(!result)return AVERROR_EOF;
        file.position+=result;return static_cast<int>(result);
    }
    static int write(void *opaque,const uint8_t *bytes,int length) {
        auto &file=*static_cast<ExportFile *>(opaque);int done=0;
        while(done<length) {
            ssize_t result=pwrite(file.fd,bytes+done,length-done,file.position);
            if(result<0 && errno==EINTR)continue;
            if(result<=0)return AVERROR(result<0?errno:EIO);
            file.position+=result;done+=static_cast<int>(result);
        }
        if(file.nextFragmentDuration) {
            const int result=av_opt_set_int(file.fragmentOptions,"frag_duration",file.nextFragmentDuration,0);
            if(result<0)return result;
            file.nextFragmentDuration=0;
        }
        return done;
    }
    static int64_t seek(void *opaque,int64_t offset,int whence) {
        auto &file=*static_cast<ExportFile *>(opaque);struct stat st{};
        if(fstat(file.fd,&st))return AVERROR(errno);
        whence&=~AVSEEK_FORCE;
        if(whence==AVSEEK_SIZE)return st.st_size;
        int64_t base=whence==SEEK_SET?0:whence==SEEK_CUR?file.position:whence==SEEK_END?st.st_size:-1;
        int64_t destination;
        if(base<0 || __builtin_add_overflow(base,offset,&destination) || destination<0)return AVERROR(EINVAL);
        file.position=destination;return destination;
    }
    int32_t open(int source,bool writing) {
        struct stat st{};
        if(fstat(source,&st) || !S_ISREG(st.st_mode) || (!writing && st.st_size<=0))return MINE_EXPORT_IO;
        fd=fcntl(source,F_DUPFD_CLOEXEC,0);if(fd<0)return MINE_EXPORT_IO;
        auto *buffer=static_cast<uint8_t *>(av_malloc(65536));if(!buffer)return MINE_EXPORT_MEMORY;
        io=avio_alloc_context(buffer,65536,writing,this,writing?nullptr:read,writing?write:nullptr,seek);
        if(!io){av_free(buffer);return MINE_EXPORT_MEMORY;}
        return MINE_EXPORT_OK;
    }
};
struct ExportInput {
    ExportFile file;
    AVFormatContext *format=nullptr;
    ~ExportInput(){if(format)avformat_close_input(&format);}
    int32_t open(int fd) {
        if(!licensedExporter())return MINE_EXPORT_UNSUPPORTED;
        int32_t status=file.open(fd,false);if(status)return status;
        format=avformat_alloc_context();if(!format)return MINE_EXPORT_MEMORY;
        format->pb=file.io;format->flags|=AVFMT_FLAG_CUSTOM_IO;
        if(avformat_open_input(&format,nullptr,nullptr,nullptr)<0 || avformat_find_stream_info(format,nullptr)<0)return MINE_EXPORT_IO;
        return MINE_EXPORT_OK;
    }
};
bool exportable(const AVFormatContext *input,uint32_t type) {
    const char *name=formatName(type);if(!name)return false;
    const AVOutputFormat *muxer=av_guess_format(name,nullptr,nullptr);if(!muxer)return false;
    unsigned tracks=0;
    for(unsigned i=0;i<input->nb_streams;++i) {
        const AVCodecParameters *p=input->streams[i]->codecpar;
        if(p->codec_type!=AVMEDIA_TYPE_AUDIO && p->codec_type!=AVMEDIA_TYPE_VIDEO && p->codec_type!=AVMEDIA_TYPE_SUBTITLE)continue;
        if((type==MINE_EXPORT_M4A || type==MINE_EXPORT_WAVE) && p->codec_type!=AVMEDIA_TYPE_AUDIO)return false;
        if(avformat_query_codec(muxer,p->codec_id,FF_COMPLIANCE_NORMAL)<=0)return false;
        ++tracks;
    }
    return tracks && (type!=MINE_EXPORT_WAVE || tracks==1);
}
uint32_t supportedTypes(int32_t fd) {
    ExportInput input;if(input.open(fd))return 0;
    uint32_t mask=0;
    for(uint32_t type:{MINE_EXPORT_MOV,MINE_EXPORT_MP4,MINE_EXPORT_M4A,MINE_EXPORT_WAVE})
        if(exportable(input.format,type))mask|=type;
    return mask;
}
struct Exporter {
    ExportInput input;
    ExportFile file;
    AVFormatContext *output=nullptr;
    AVPacket *packet=nullptr;
    std::vector<int> mapping;
    bool complete=false;
    float progress=0;
    ~Exporter() {
        av_packet_free(&packet);
        if(output){output->pb=nullptr;avformat_free_context(output);}
    }
    int32_t open(int source,int destination,uint32_t type,uint32_t flags) {
        if(flags&~MINE_EXPORT_OPTIMIZE_NETWORK)return MINE_EXPORT_INVALID;
        int32_t status=input.open(source);if(status)return status;
        if(!exportable(input.format,type))return MINE_EXPORT_UNSUPPORTED;
        struct stat sourceInfo{},targetInfo{};
        if(fstat(source,&sourceInfo) || fstat(destination,&targetInfo) ||
           (sourceInfo.st_dev==targetInfo.st_dev && sourceInfo.st_ino==targetInfo.st_ino))return MINE_EXPORT_INVALID;
        status=file.open(destination,true);if(status)return status;
        // FFmpeg's optional fast-start relocation reopens this same file for
        // reading. The custom AVIO still owns all writes and random access.
        char descriptorPath[64];std::snprintf(descriptorPath,sizeof(descriptorPath),"/proc/self/fd/%d",file.fd);
        if(avformat_alloc_output_context2(&output,nullptr,formatName(type),descriptorPath)<0 || !output)return MINE_EXPORT_MEMORY;
        output->pb=file.io;output->flags|=AVFMT_FLAG_CUSTOM_IO;
        mapping.assign(input.format->nb_streams,-1);
        for(unsigned i=0;i<input.format->nb_streams;++i) {
            AVStream *in=input.format->streams[i];
            auto media=in->codecpar->codec_type;
            if(media!=AVMEDIA_TYPE_AUDIO && media!=AVMEDIA_TYPE_VIDEO && media!=AVMEDIA_TYPE_SUBTITLE)continue;
            AVStream *out=avformat_new_stream(output,nullptr);if(!out)return MINE_EXPORT_MEMORY;
            if(avcodec_parameters_copy(out->codecpar,in->codecpar)<0)return MINE_EXPORT_MEMORY;
            out->codecpar->codec_tag=0;out->time_base=in->time_base;
            out->avg_frame_rate=in->avg_frame_rate;out->sample_aspect_ratio=in->sample_aspect_ratio;
            out->disposition=in->disposition;
            if(av_dict_copy(&out->metadata,in->metadata,0)<0)return MINE_EXPORT_MEMORY;
            mapping[i]=out->index;
        }
        if(av_dict_copy(&output->metadata,input.format->metadata,0)<0)return MINE_EXPORT_MEMORY;
        AVDictionary *options=nullptr;
        if((flags&MINE_EXPORT_OPTIMIZE_NETWORK) && type!=MINE_EXPORT_WAVE)av_dict_set(&options,"movflags","+faststart",0);
        int result=avformat_write_header(output,&options);av_dict_free(&options);
        if(result<0 || file.io->error<0)return MINE_EXPORT_IO;
        packet=av_packet_alloc();return packet?MINE_EXPORT_OK:MINE_EXPORT_MEMORY;
    }
    int32_t step(float *fraction) {
        if(complete){*fraction=1;return MINE_EXPORT_END;}
        // Batches bound cancellation latency without a guest/host transition
        // for every compressed sample. AVPacket storage remains in FFmpeg.
        for(unsigned n=0;n<64;++n) {
            int result=av_read_frame(input.format,packet);
            if(result==AVERROR_EOF) {
                if(av_write_trailer(output)<0)return MINE_EXPORT_IO;
                avio_flush(file.io);if(file.io->error<0)return MINE_EXPORT_IO;
                complete=true;*fraction=progress=1;return MINE_EXPORT_END;
            }
            if(result<0)return MINE_EXPORT_IO;
            int index=packet->stream_index;
            if(index<0 || static_cast<size_t>(index)>=mapping.size()){av_packet_unref(packet);return MINE_EXPORT_IO;}
            if(mapping[index]<0){av_packet_unref(packet);continue;}
            AVStream *in=input.format->streams[index],*out=output->streams[mapping[index]];
            int64_t timestamp=packet->pts!=AV_NOPTS_VALUE?packet->pts:packet->dts;
            if(timestamp!=AV_NOPTS_VALUE && input.format->duration>0) {
                double seconds=timestamp*av_q2d(in->time_base);
                if(input.format->start_time!=AV_NOPTS_VALUE)seconds-=input.format->start_time/(double)AV_TIME_BASE;
                progress=std::max(progress,static_cast<float>(std::clamp(seconds/(input.format->duration/(double)AV_TIME_BASE),0.,.999)));
            }
            av_packet_rescale_ts(packet,in->time_base,out->time_base);
            packet->stream_index=out->index;packet->pos=-1;
            result=av_interleaved_write_frame(output,packet);av_packet_unref(packet);
            if(result<0 || file.io->error<0)return MINE_EXPORT_IO;
        }
        *fraction=progress;return MINE_EXPORT_OK;
    }
};
uint32_t types(int32_t fd) {try{return supportedTypes(fd);}catch(const std::bad_alloc &){return 0;}}
int32_t open(int32_t source,int32_t destination,uint32_t type,uint32_t flags,void **owner) {
    if(!owner)return MINE_EXPORT_INVALID;
    *owner=nullptr;
    try {
        auto exporter=std::make_unique<Exporter>();int32_t status=exporter->open(source,destination,type,flags);
        if(status)return status;
        *owner=exporter.release();return MINE_EXPORT_OK;
    }catch(const std::bad_alloc &){return MINE_EXPORT_MEMORY;}
}
int32_t step(void *owner,float *progress) {
    if(!owner || !progress)return MINE_EXPORT_INVALID;
    try{return static_cast<Exporter *>(owner)->step(progress);}catch(const std::bad_alloc &){return MINE_EXPORT_MEMORY;}
}
void close(void *owner){delete static_cast<Exporter *>(owner);}

bool hasAAC() { return licensedExporter() && avcodec_find_encoder_by_name("aac") && av_guess_format("ipod",nullptr,nullptr); }

struct AACTrack {
    AVCodecContext *codec=nullptr;
    AVFrame *frame=nullptr;
    AVPacket *packet=nullptr;
    AVStream *stream=nullptr;
    int filled=0;
    int64_t framePTS=AV_NOPTS_VALUE;
    ~AACTrack(){av_packet_free(&packet);av_frame_free(&frame);avcodec_free_context(&codec);}
    int32_t open(AVFormatContext *movie,uint32_t rate,uint32_t channels,uint32_t bitrate) {
        if(!hasAAC() || channels<1 || channels>2 || rate<7350 || rate>96000 || bitrate<8000 || bitrate>512000)
            return MINE_EXPORT_UNSUPPORTED;
        const AVCodec *implementation=avcodec_find_encoder_by_name("aac");
        codec=avcodec_alloc_context3(implementation);frame=av_frame_alloc();packet=av_packet_alloc();
        if(!codec || !frame || !packet)return MINE_EXPORT_MEMORY;
        codec->sample_rate=static_cast<int>(rate);codec->sample_fmt=AV_SAMPLE_FMT_FLTP;codec->bit_rate=bitrate;
        codec->time_base={1,codec->sample_rate};codec->profile=AV_PROFILE_AAC_LOW;
        av_channel_layout_default(&codec->ch_layout,static_cast<int>(channels));
        if(movie->oformat->flags&AVFMT_GLOBALHEADER)codec->flags|=AV_CODEC_FLAG_GLOBAL_HEADER;
        if(avcodec_open2(codec,implementation,nullptr)<0 || codec->frame_size<=0)return MINE_EXPORT_UNSUPPORTED;
        frame->format=codec->sample_fmt;frame->sample_rate=codec->sample_rate;frame->nb_samples=codec->frame_size;
        if(av_channel_layout_copy(&frame->ch_layout,&codec->ch_layout)<0 || av_frame_get_buffer(frame,0)<0)return MINE_EXPORT_MEMORY;
        stream=avformat_new_stream(movie,nullptr);if(!stream)return MINE_EXPORT_MEMORY;
        stream->time_base=codec->time_base;
        return avcodec_parameters_from_context(stream->codecpar,codec)<0?MINE_EXPORT_MEMORY:MINE_EXPORT_OK;
    }
    int32_t drain(AVFormatContext *movie) {
        for(;;) {
            int result=avcodec_receive_packet(codec,packet);
            if(result==AVERROR(EAGAIN) || result==AVERROR_EOF)return MINE_EXPORT_OK;
            if(result<0)return MINE_EXPORT_IO;
            av_packet_rescale_ts(packet,codec->time_base,stream->time_base);
            packet->stream_index=stream->index;packet->pos=-1;
            result=av_interleaved_write_frame(movie,packet);av_packet_unref(packet);
            if(result<0 || movie->pb->error<0)return MINE_EXPORT_IO;
        }
    }
    int32_t submit(AVFormatContext *movie) {
        frame->pts=framePTS;frame->nb_samples=filled;frame->duration=filled;
        if(avcodec_send_frame(codec,frame)<0)return MINE_EXPORT_IO;
        framePTS+=filled;filled=0;
        return drain(movie);
    }
    int32_t consume(AVFormatContext *movie,const uint8_t *pcm,int64_t frames,uint32_t format) {
        int channels=codec->ch_layout.nb_channels;
        const unsigned sampleBytes=format==MINE_EXPORT_PCM_F32LE?4:2;
        while(frames>0) {
            if(!filled){
                frame->nb_samples=codec->frame_size;
                if(av_frame_make_writable(frame)<0)return MINE_EXPORT_MEMORY;
            }
            int take=static_cast<int>(std::min<int64_t>(frames,codec->frame_size-filled));
            for(int channel=0;channel<channels;++channel) {
                float *out=reinterpret_cast<float *>(frame->extended_data[channel])+filled;
                if(!pcm){std::fill_n(out,take,0.f);continue;}
                if(format==MINE_EXPORT_PCM_F32LE) {
                    for(int i=0;i<take;++i) {
                        float value;
                        std::memcpy(&value,pcm+4*(i*channels+channel),sizeof(value));
                        out[i]=std::isfinite(value)?std::clamp(value,-1.f,1.f):0.f;
                    }
                } else {
                    for(int i=0;i<take;++i) {
                        const uint8_t *p=pcm+2*(i*channels+channel);
                        int16_t value=static_cast<int16_t>(p[0]|(static_cast<uint16_t>(p[1])<<8));out[i]=value*(1.f/32768.f);
                    }
                }
            }
            filled+=take;frames-=take;if(pcm)pcm+=sampleBytes*take*channels;
            if(filled==codec->frame_size){int32_t status=submit(movie);if(status)return status;}
        }
        return MINE_EXPORT_OK;
    }
    int32_t append(AVFormatContext *movie,const uint8_t *pcm,uint32_t count,int64_t start,uint32_t format) {
        if(framePTS==AV_NOPTS_VALUE)framePTS=start;
        int64_t next=framePTS+filled;if(start<next)return MINE_EXPORT_INVALID;
        int32_t status=consume(movie,nullptr,start-next,format);
        return status?status:consume(movie,pcm,count,format);
    }
    int32_t finish(AVFormatContext *movie) {
        if(filled){int32_t status=submit(movie);if(status)return status;}
        if(avcodec_send_frame(codec,nullptr)<0)return MINE_EXPORT_IO;
        return drain(movie);
    }
};

struct PacketWriter {
    std::unique_ptr<AACTrack> aac;
    std::unique_ptr<ProResEncoder> proresEncoder;
    int inputAudioBytes=0;
    ExportFile file;
    AVFormatContext *output=nullptr;
    AVStream *stream=nullptr, *audioStream=nullptr, *textStream=nullptr, *metadataStream=nullptr;
    uint32_t flags=0, container=0;
    int64_t fragmentDuration=0, initialFragmentDuration=0;
    bool headerWritten=false,videoColorTagged=false;
    int64_t lastAudioStart=AV_NOPTS_VALUE;
    int64_t lastAudioEnd=AV_NOPTS_VALUE;
    struct EarlyAudioRecord { int64_t start;uint32_t frames,format; };
    static_assert(sizeof(EarlyAudioRecord)==16);
    static constexpr size_t earlyAudioMemoryLimit=64*1024;
    std::unique_ptr<uint8_t[]> earlyAudioMemory;
    size_t earlyAudioLength=0;
    FILE *earlyAudio=nullptr;
    FILE *earlyText=nullptr;
    bool complete=false;
    int64_t lastDTS=AV_NOPTS_VALUE;
    int64_t lastTextEnd=AV_NOPTS_VALUE;
    int64_t lastMetadataEnd=AV_NOPTS_VALUE;
    ~PacketWriter(){
        if(earlyAudio)std::fclose(earlyAudio);
        if(earlyText)std::fclose(earlyText);
        if(output){output->pb=nullptr;avformat_free_context(output);}
    }
    int32_t open(int fd,uint32_t type,uint32_t options) {
        if(!licensedExporter() || (type!=MINE_EXPORT_MOV && type!=MINE_EXPORT_MP4 && type!=MINE_EXPORT_M4A))return MINE_EXPORT_UNSUPPORTED;
        if(options&~(MINE_EXPORT_OPTIMIZE_NETWORK|MINE_EXPORT_REALTIME_AUDIO_LEADIN))return MINE_EXPORT_INVALID;
        flags=options;container=type;int32_t status=file.open(fd,true);if(status)return status;
        char name[64];std::snprintf(name,sizeof(name),"/proc/self/fd/%d",file.fd);
        if(avformat_alloc_output_context2(&output,nullptr,formatName(type),name)<0 || !output)return MINE_EXPORT_MEMORY;
        output->pb=file.io;output->flags|=AVFMT_FLAG_CUSTOM_IO;return MINE_EXPORT_OK;
    }
    int32_t configureFragments(int64_t interval,int64_t initial) {
        if(headerWritten || complete || output->nb_streams || interval<0 || interval>INT_MAX ||
           initial<0 || initial>INT_MAX || (!interval && initial))return MINE_EXPORT_INVALID;
        if(interval && (container!=MINE_EXPORT_MOV || (flags&MINE_EXPORT_OPTIMIZE_NETWORK)))
            return MINE_EXPORT_UNSUPPORTED;
        fragmentDuration=interval;
        initialFragmentDuration=initial ? initial : interval;
        return MINE_EXPORT_OK;
    }
    int32_t textMetadata(const char *key,const char *value) {
        if(headerWritten || complete || !key || !*key || !value)return MINE_EXPORT_INVALID;
        return av_dict_set(&output->metadata,key,value,AV_DICT_MATCH_CASE|AV_DICT_MULTIKEY)<0
            ? MINE_EXPORT_MEMORY : MINE_EXPORT_OK;
    }
    int32_t video(const mine_asset_writer_video &video,uint32_t codecType,uint32_t color,const mine_hdr10_metadata *hdr,
                  bool alpha=false) {
        const bool hevc=codecType==MINE_ENCODE_HVC1;
        const int prores=mine_prores_profile(codecType);
        if(!hevc && prores<0 && codecType!=MINE_ENCODE_AVC1)return MINE_EXPORT_UNSUPPORTED;
        if(prores>=0 && container!=MINE_EXPORT_MOV)return MINE_EXPORT_UNSUPPORTED;
        if(container==MINE_EXPORT_M4A || stream || headerWritten || complete ||
           !video.width || !video.height || video.width>16384 || video.height>16384 || video.time_scale>INT_MAX ||
           video.frame_rate_numerator>INT_MAX || video.frame_rate_denominator>INT_MAX)return MINE_EXPORT_INVALID;
        if(prores>=0 ? video.avcc_size!=0 : !video.avcc || video.avcc_size<(hevc?23u:7u) ||
           video.avcc_size>INT_MAX-AV_INPUT_BUFFER_PADDING_SIZE || video.avcc[0]!=1)return MINE_EXPORT_INVALID;
        for(double v:video.transform)if(!std::isfinite(v) || v<INT32_MIN/65536. || v>INT32_MAX/65536.)return MINE_EXPORT_UNSUPPORTED;
        if(video.transform[0]*video.transform[3]-video.transform[1]*video.transform[2]==0)return MINE_EXPORT_INVALID;
        stream=avformat_new_stream(output,nullptr);if(!stream)return MINE_EXPORT_MEMORY;
        auto *codec=stream->codecpar;codec->codec_type=AVMEDIA_TYPE_VIDEO;codec->codec_id=hevc?AV_CODEC_ID_HEVC:AV_CODEC_ID_H264;
        codec->width=video.width;codec->height=video.height;codec->codec_tag=hevc?MKTAG('h','v','c','1'):0;
        if(prores>=0) {
            codec->codec_id=AV_CODEC_ID_PRORES;
            codec->codec_tag=av_bswap32(codecType);
            codec->profile=prores;
            if(alpha)codec->bits_per_coded_sample=32;
        }
        if(color) {
            codec->color_primaries=static_cast<AVColorPrimaries>(color&255);
            codec->color_trc=static_cast<AVColorTransferCharacteristic>((color>>8)&255);
            codec->color_space=static_cast<AVColorSpace>((color>>16)&255);
            codec->color_range=static_cast<AVColorRange>(color>>24);
            videoColorTagged=true;
        }
        if(video.avcc_size) {
            codec->extradata=static_cast<uint8_t *>(av_mallocz(video.avcc_size+AV_INPUT_BUFFER_PADDING_SIZE));
            if(!codec->extradata)return MINE_EXPORT_MEMORY;
            codec->extradata_size=video.avcc_size;std::memcpy(codec->extradata,video.avcc,video.avcc_size);
        }
        if(hdr && (hdr->flags&MINE_HDR10_MASTERING)) {
            auto *side=av_packet_side_data_new(&codec->coded_side_data,&codec->nb_coded_side_data,
                AV_PKT_DATA_MASTERING_DISPLAY_METADATA,sizeof(AVMasteringDisplayMetadata),0);
            if(!side)return MINE_EXPORT_MEMORY;
            *reinterpret_cast<AVMasteringDisplayMetadata *>(side->data)=hdr10::mastering(*hdr);
        }
        if(hdr && (hdr->flags&MINE_HDR10_CONTENT_LIGHT)) {
            auto *side=av_packet_side_data_new(&codec->coded_side_data,&codec->nb_coded_side_data,
                AV_PKT_DATA_CONTENT_LIGHT_LEVEL,sizeof(AVContentLightMetadata),0);
            if(!side)return MINE_EXPORT_MEMORY;
            *reinterpret_cast<AVContentLightMetadata *>(side->data)=hdr10::light(*hdr);
        }
        stream->time_base={1,video.time_scale?static_cast<int>(video.time_scale):1000000};
        if(video.frame_rate_numerator && video.frame_rate_denominator)
            stream->avg_frame_rate={static_cast<int>(video.frame_rate_numerator),static_cast<int>(video.frame_rate_denominator)};
        auto *side=av_packet_side_data_new(&codec->coded_side_data,&codec->nb_coded_side_data,AV_PKT_DATA_DISPLAYMATRIX,9*sizeof(int32_t),0);
        if(!side)return MINE_EXPORT_MEMORY;
        auto *matrix=reinterpret_cast<int32_t *>(side->data);std::memset(matrix,0,9*sizeof(int32_t));
        matrix[0]=static_cast<int32_t>(std::llround(video.transform[0]*65536));matrix[1]=static_cast<int32_t>(std::llround(video.transform[1]*65536));
        matrix[3]=static_cast<int32_t>(std::llround(video.transform[2]*65536));matrix[4]=static_cast<int32_t>(std::llround(video.transform[3]*65536));
        matrix[6]=static_cast<int32_t>(std::llround(video.transform[4]*65536));matrix[7]=static_cast<int32_t>(std::llround(video.transform[5]*65536));matrix[8]=1<<30;
        return startPackets();
    }
    int32_t audio(uint32_t rate,uint32_t channels,bool expectsVideo) {
        if(container!=MINE_EXPORT_MOV || headerWritten || audioStream || rate<1 || rate>192000 || !channels || channels>8)
            return MINE_EXPORT_UNSUPPORTED;
        audioStream=avformat_new_stream(output,nullptr);
        if(!audioStream)return MINE_EXPORT_MEMORY;
        auto *codec=audioStream->codecpar;
        codec->codec_type=AVMEDIA_TYPE_AUDIO; codec->codec_id=AV_CODEC_ID_PCM_S16LE;
        codec->format=AV_SAMPLE_FMT_S16; codec->sample_rate=rate;
        av_channel_layout_default(&codec->ch_layout,channels);
        codec->bits_per_coded_sample=codec->bits_per_raw_sample=16;
        codec->block_align=channels*2;inputAudioBytes=codec->block_align;codec->bit_rate=int64_t(rate)*codec->block_align*8;
        audioStream->time_base={1,static_cast<int>(rate)};
        return expectsVideo ? MINE_EXPORT_OK : startPackets();
    }
    int32_t configureAAC(uint32_t rate,uint32_t channels,uint32_t bitrate,bool expectsVideo) {
        if(headerWritten || audioStream || complete || (expectsVideo && container==MINE_EXPORT_M4A))return MINE_EXPORT_INVALID;
        aac=std::make_unique<AACTrack>();
        int32_t status=aac->open(output,rate,channels,bitrate);if(status)return status;
        audioStream=aac->stream;inputAudioBytes=2*static_cast<int>(channels);
        return expectsVideo?MINE_EXPORT_OK:startPackets();
    }
    int32_t textTrack(uint32_t scale,bool wait) {
        if(container==MINE_EXPORT_M4A || headerWritten || textStream || complete || !scale || scale>INT_MAX)
            return MINE_EXPORT_UNSUPPORTED;
        textStream=avformat_new_stream(output,nullptr);
        if(!textStream)return MINE_EXPORT_MEMORY;
        auto *codec=textStream->codecpar;
        codec->codec_type=AVMEDIA_TYPE_SUBTITLE;
        codec->codec_id=AV_CODEC_ID_MOV_TEXT;
        codec->codec_tag=MKTAG('t','x','3','g');
        textStream->time_base={1,static_cast<int>(scale)};
        /* Timed Text Sample Entry with a centred white default style. */
        static const uint8_t description[]={
            0,0,0,0, 1,0xff, 0,0,0,0, 0,0,0,0,0,0,0,0,
            0,0,0,0,0,1,0,18,255,255,255,255,
            0,0,0,18,'f','t','a','b',0,1,0,1,5,'A','r','i','a','l'
        };
        codec->extradata=static_cast<uint8_t *>(av_mallocz(sizeof(description)+AV_INPUT_BUFFER_PADDING_SIZE));
        if(!codec->extradata)return MINE_EXPORT_MEMORY;
        std::memcpy(codec->extradata,description,sizeof(description));
        codec->extradata_size=sizeof(description);
        return wait ? MINE_EXPORT_OK : startPackets();
    }
    int32_t metadataTrack(uint32_t scale,bool wait,const uint8_t *desc,uint32_t size) {
        if(container==MINE_EXPORT_M4A || headerWritten || metadataStream || complete ||
           !scale || scale>INT_MAX || !desc || size<8 || size>INT_MAX-AV_INPUT_BUFFER_PADDING_SIZE)
            return MINE_EXPORT_INVALID;
        metadataStream=avformat_new_stream(output,nullptr);
        if(!metadataStream)return MINE_EXPORT_MEMORY;
        auto *codec=metadataStream->codecpar;
        codec->codec_type=AVMEDIA_TYPE_DATA;
        codec->codec_id=AV_CODEC_ID_BIN_DATA;
        codec->codec_tag=MKTAG('m','e','b','x');
        metadataStream->time_base={1,static_cast<int>(scale)};
        codec->extradata=static_cast<uint8_t *>(av_mallocz(size+AV_INPUT_BUFFER_PADDING_SIZE));
        if(!codec->extradata)return MINE_EXPORT_MEMORY;
        std::memcpy(codec->extradata,desc,size);
        codec->extradata_size=static_cast<int>(size);
        return wait ? MINE_EXPORT_OK : startPackets();
    }
    int32_t timedPacket(AVStream *track,const uint8_t *data,uint32_t size,int64_t pts,int64_t duration) {
        AVPacket *packet=av_packet_alloc();
        if(!packet)return MINE_EXPORT_MEMORY;
        if(av_new_packet(packet,static_cast<int>(size))<0){av_packet_free(&packet);return MINE_EXPORT_MEMORY;}
        if(size)std::memcpy(packet->data,data,size);
        packet->stream_index=track->index;
        packet->pts=packet->dts=pts;
        packet->duration=duration;
        packet->flags=AV_PKT_FLAG_KEY;
        av_packet_rescale_ts(packet,{1,1000000},track->time_base);
        if(packet->duration<=0){av_packet_free(&packet);return MINE_EXPORT_INVALID;}
        int rc=av_interleaved_write_frame(output,packet);
        av_packet_free(&packet);
        return rc<0 || file.io->error<0 ? MINE_EXPORT_IO : MINE_EXPORT_OK;
    }
    int32_t timedSample(bool metadata,const uint8_t *data,uint32_t size,int64_t pts,int64_t duration) {
        AVStream *track=metadata ? metadataStream : textStream;
        int64_t &lastEnd=metadata ? lastMetadataEnd : lastTextEnd;
        if(!track || complete || (!data && size) || (!metadata && size<2) || size>INT_MAX || pts<0 || duration<=0 ||
           pts>INT64_MAX-duration || (lastEnd!=AV_NOPTS_VALUE && pts<lastEnd))return MINE_EXPORT_INVALID;
        if(headerWritten) {
            int32_t status=timedPacket(track,data,size,pts,duration);
            if(status)return status;
        } else {
            if(!earlyText)earlyText=openPacketSpool();
            int64_t fields[]={pts,duration,size,metadata};
            if(!earlyText || std::fwrite(fields,sizeof(fields),1,earlyText)!=1 || (size && std::fwrite(data,1,size,earlyText)!=size))
                return MINE_EXPORT_IO;
        }
        lastEnd=pts+duration;
        return MINE_EXPORT_OK;
    }
    int32_t audioPacket(const uint8_t *data,uint32_t frames,int64_t start,uint32_t format) {
        if(aac)return aac->append(output,data,frames,start,format);
        const auto *codec=audioStream->codecpar;
        AVPacket *packet=av_packet_alloc();if(!packet)return MINE_EXPORT_MEMORY;
        int size=static_cast<int>(frames)*codec->block_align;
        if(av_new_packet(packet,size)<0){av_packet_free(&packet);return MINE_EXPORT_MEMORY;}
        std::memcpy(packet->data,data,size);
        packet->stream_index=audioStream->index;packet->pts=packet->dts=start;packet->duration=frames;
        packet->flags|=AV_PKT_FLAG_KEY;
        av_packet_rescale_ts(packet,{1,codec->sample_rate},audioStream->time_base);
        int rc=av_interleaved_write_frame(output,packet);av_packet_free(&packet);
        return rc<0 || file.io->error<0 ? MINE_EXPORT_IO : MINE_EXPORT_OK;
    }
    int32_t stageAudio(const uint8_t *data,size_t bytes,EarlyAudioRecord record) {
        // Live video commonly supplies its codec header after a few PCM
        // packets. Retain short lead-ins in memory, spilling extended ones.
        if((flags&MINE_EXPORT_REALTIME_AUDIO_LEADIN) && !earlyAudio &&
           earlyAudioMemoryLimit-earlyAudioLength>=sizeof(record) &&
           bytes<=earlyAudioMemoryLimit-earlyAudioLength-sizeof(record)) {
            if(!earlyAudioMemory)earlyAudioMemory.reset(new (std::nothrow) uint8_t[earlyAudioMemoryLimit]);
            if(earlyAudioMemory) {
                auto *next=earlyAudioMemory.get()+earlyAudioLength;
                std::memcpy(next,&record,sizeof(record));
                std::memcpy(next+sizeof(record),data,bytes);
                earlyAudioLength+=sizeof(record)+bytes;
                return MINE_EXPORT_OK;
            }
        }
        if(!earlyAudio) {
            earlyAudio=openPacketSpool();
            if(!earlyAudio || (earlyAudioLength &&
               std::fwrite(earlyAudioMemory.get(),1,earlyAudioLength,earlyAudio)!=earlyAudioLength))
                return MINE_EXPORT_IO;
            earlyAudioMemory.reset();earlyAudioLength=0;
        }
        return std::fwrite(&record,sizeof(record),1,earlyAudio)==1 &&
            std::fwrite(data,1,bytes,earlyAudio)==bytes ? MINE_EXPORT_OK : MINE_EXPORT_IO;
    }
    size_t stagedAudioBytes(EarlyAudioRecord record) const {
        const int frameBytes=record.format==MINE_EXPORT_PCM_F32LE?2*inputAudioBytes:inputAudioBytes;
        return static_cast<size_t>(record.frames)*frameBytes;
    }
    int32_t replayEarlyAudio() {
        if(earlyAudioMemory) {
            const auto *data=earlyAudioMemory.get(),*end=data+earlyAudioLength;
            while(data!=end) {
                EarlyAudioRecord record;
                std::memcpy(&record,data,sizeof(record));
                data+=sizeof(record);
                int32_t status=audioPacket(data,record.frames,record.start,record.format);
                if(status)return status;
                data+=stagedAudioBytes(record);
            }
            earlyAudioMemory.reset();earlyAudioLength=0;
        }
        if(earlyAudio) {
            if(std::fflush(earlyAudio) || std::fseek(earlyAudio,0,SEEK_SET))return MINE_EXPORT_IO;
            std::vector<uint8_t> bytes;
            EarlyAudioRecord record;
            while(std::fread(&record,sizeof(record),1,earlyAudio)==1) {
                bytes.resize(stagedAudioBytes(record));
                if(std::fread(bytes.data(),1,bytes.size(),earlyAudio)!=bytes.size())return MINE_EXPORT_IO;
                int32_t status=audioPacket(bytes.data(),record.frames,record.start,record.format);
                if(status)return status;
            }
            if(std::ferror(earlyAudio))return MINE_EXPORT_IO;
            std::fclose(earlyAudio);earlyAudio=nullptr;
        }
        return MINE_EXPORT_OK;
    }
    int32_t pcm(const uint8_t *data,uint32_t frames,int64_t start,uint32_t format) {
        if(format!=MINE_EXPORT_PCM_S16LE && !(aac && format==MINE_EXPORT_PCM_F32LE))return MINE_EXPORT_UNSUPPORTED;
        const int frameBytes=format==MINE_EXPORT_PCM_F32LE?2*inputAudioBytes:inputAudioBytes;
        if(!audioStream || complete || !data || !frames || frames>INT_MAX/frameBytes || start<0 ||
           (lastAudioStart!=AV_NOPTS_VALUE && start<=lastAudioStart))return MINE_EXPORT_INVALID;
        if(lastAudioEnd!=AV_NOPTS_VALUE && start<lastAudioEnd) {
            // Timestamp conversion through a microsecond time base can round
            // an otherwise contiguous packet one sample down. Keep every
            // sample and preserve actual gaps and non-increasing timestamps.
            if(lastAudioEnd-start!=1 || start<=lastAudioStart+1)return MINE_EXPORT_INVALID;
            start=lastAudioEnd;
        }
        if(start>INT64_MAX-frames)return MINE_EXPORT_INVALID;
        int32_t status=headerWritten ? audioPacket(data,frames,start,format)
            : stageAudio(data,static_cast<size_t>(frames)*frameBytes,{start,frames,format});
        if(!status){lastAudioStart=start;lastAudioEnd=start+frames;}
        return status;
    }
    int32_t startPackets() {
        AVDictionary *options=nullptr;
        if(output->metadata || (flags&MINE_EXPORT_OPTIMIZE_NETWORK)) {
            const char *flagsValue=(flags&MINE_EXPORT_OPTIMIZE_NETWORK)
                ? (output->metadata ? "+faststart+use_metadata_tags" : "+faststart") : "+use_metadata_tags";
            if(av_dict_set(&options,"movflags",flagsValue,0)<0)return MINE_EXPORT_MEMORY;
        }
        if(videoColorTagged && av_dict_set(&options,"movflags","+write_colr",AV_DICT_APPEND)<0) {
            av_dict_free(&options);
            return MINE_EXPORT_MEMORY;
        }
        if(fragmentDuration &&
           (av_dict_set(&options,"movflags","+delay_moov+default_base_moof",AV_DICT_APPEND)<0 ||
            av_dict_set_int(&options,"frag_duration",initialFragmentDuration,0)<0)) {
            av_dict_free(&options);
            return MINE_EXPORT_MEMORY;
        }
        int rc=avformat_write_header(output,&options);av_dict_free(&options);
        if(rc<0 || file.io->error<0)return MINE_EXPORT_IO;
        headerWritten=true;
        if(initialFragmentDuration!=fragmentDuration) {
            file.fragmentOptions=output->priv_data;
            file.nextFragmentDuration=fragmentDuration;
        }
        if(int32_t status=replayEarlyAudio())return status;
        if(earlyText) {
            if(std::fflush(earlyText) || std::fseek(earlyText,0,SEEK_SET))return MINE_EXPORT_IO;
            std::vector<uint8_t> bytes;
            int64_t fields[4];
            while(std::fread(fields,sizeof(fields),1,earlyText)==1) {
                bytes.resize(static_cast<size_t>(fields[2]));
                if(std::fread(bytes.data(),1,bytes.size(),earlyText)!=bytes.size())return MINE_EXPORT_IO;
                int32_t status=timedPacket(fields[3] ? metadataStream : textStream,
                                           bytes.data(),static_cast<uint32_t>(bytes.size()),fields[0],fields[1]);
                if(status)return status;
            }
            if(std::ferror(earlyText))return MINE_EXPORT_IO;
            std::fclose(earlyText);earlyText=nullptr;
        }
        return MINE_EXPORT_OK;
    }
    int32_t muxVideoPacket(AVPacket *packet,int64_t pts,int64_t dts,int64_t duration,uint32_t flags) {
        packet->stream_index=stream->index;packet->pts=pts;packet->dts=dts;packet->duration=duration;
        if(flags&1)packet->flags|=AV_PKT_FLAG_KEY;
        av_packet_rescale_ts(packet,{1,1000000},stream->time_base);
        int result=av_interleaved_write_frame(output,packet);
        if(result<0 || file.io->error<0)return MINE_EXPORT_IO;
        lastDTS=dts;return MINE_EXPORT_OK;
    }
    int32_t append(const uint8_t *data,uint64_t length,int64_t pts,int64_t dts,int64_t duration,uint32_t flags) {
        if(!stream || complete || !data || !length || length>INT_MAX || pts==AV_NOPTS_VALUE || duration<0 || flags&~1u)return MINE_EXPORT_INVALID;
        auto *codec=stream->codecpar;
        if(codec->codec_id==AV_CODEC_ID_PRORES) {
            if(length<28 || AV_RB32(data)!=length || std::memcmp(data+4,"icpf",4) ||
               AV_RB16(data+8)<20 || AV_RB16(data+8)>length-8 ||
               AV_RB16(data+16)!=codec->width || AV_RB16(data+18)!=codec->height)
                return MINE_EXPORT_INVALID;
        }
        if(dts==AV_NOPTS_VALUE)dts=pts;
        if(lastDTS!=AV_NOPTS_VALUE && dts<=lastDTS)return MINE_EXPORT_INVALID;
        AVPacket *packet=av_packet_alloc();if(!packet)return MINE_EXPORT_MEMORY;
        if(av_new_packet(packet,static_cast<int>(length))<0){av_packet_free(&packet);return MINE_EXPORT_MEMORY;}
        std::memcpy(packet->data,data,length);
        // The MOV sample entry is finalized in the trailer. A copied 4444
        // stream can have alpha even when the format hint only specifies ap4h/ap4x.
        if(codec->codec_id==AV_CODEC_ID_PRORES && codec->profile>=4 &&
           ((data[25]&15)==1 || (data[25]&15)==2))
            codec->bits_per_coded_sample=32;
        int32_t status=muxVideoPacket(packet,pts,dts,duration,flags);av_packet_free(&packet);
        return status;
    }
    int32_t encodeProRes(const mine_asset_writer_prores_frame &frame,uint32_t format) {
        if(!proresEncoder || !stream || complete || !frame.luma ||
           frame.width!=static_cast<uint32_t>(stream->codecpar->width) ||
           frame.height!=static_cast<uint32_t>(stream->codecpar->height) ||
           frame.pts==AV_NOPTS_VALUE || frame.duration<0 || (lastDTS!=AV_NOPTS_VALUE && frame.pts<=lastDTS))
            return MINE_EXPORT_INVALID;
        AVPacket *packet=av_packet_alloc();if(!packet)return MINE_EXPORT_MEMORY;
        int32_t status=proresEncoder->encode(frame.luma,frame.luma_stride,frame.chroma,frame.chroma_stride,format,packet);
        if(!status)status=muxVideoPacket(packet,frame.pts,frame.pts,frame.duration,1);
        av_packet_free(&packet);return status;
    }
    int32_t finish() {
        if(!headerWritten || complete || (stream && lastDTS==AV_NOPTS_VALUE) ||
           (audioStream && lastAudioEnd==AV_NOPTS_VALUE))return MINE_EXPORT_INVALID;
        if(aac){int32_t status=aac->finish(output);if(status)return status;}
        if(av_write_trailer(output)<0)return MINE_EXPORT_IO;
        avio_flush(file.io);if(file.io->error<0)return MINE_EXPORT_IO;
        complete=true;return MINE_EXPORT_OK;
    }
};
int32_t writerOpen(int32_t fd,uint32_t type,uint32_t flags,void **owner) {
    if(!owner)return MINE_EXPORT_INVALID;
    *owner=nullptr;
    try {auto writer=std::make_unique<PacketWriter>();int32_t status=writer->open(fd,type,flags);if(status)return status;*owner=writer.release();return MINE_EXPORT_OK;}
    catch(const std::bad_alloc &){return MINE_EXPORT_MEMORY;}
}
int32_t writerFragment(void *owner,int64_t interval,int64_t initial) {
    return owner ? static_cast<PacketWriter *>(owner)->configureFragments(interval,initial) : MINE_EXPORT_INVALID;
}
int32_t writerTextMetadata(void *owner,const char *key,const char *value) {
    return owner ? static_cast<PacketWriter *>(owner)->textMetadata(key,value) : MINE_EXPORT_INVALID;
}
int32_t writerVideoHDR10(void *owner,const mine_asset_writer_video *video,uint32_t codec,uint32_t color,
                        const mine_hdr10_metadata *hdr) {
    if(!owner || !video)return MINE_EXPORT_INVALID;
    if(hdr && (!mine_hdr10_valid(hdr) || (hdr->flags && codec!=MINE_ENCODE_HVC1)))return MINE_EXPORT_INVALID;
    if(color && ((color>>24)>=AVCOL_RANGE_NB || !av_color_primaries_name(static_cast<AVColorPrimaries>(color&255)) ||
                 !av_color_transfer_name(static_cast<AVColorTransferCharacteristic>((color>>8)&255)) ||
                 !av_color_space_name(static_cast<AVColorSpace>((color>>16)&255))))return MINE_EXPORT_INVALID;
    try{return static_cast<PacketWriter *>(owner)->video(*video,codec,color,hdr);}catch(const std::bad_alloc &){return MINE_EXPORT_MEMORY;}
}
int32_t writerVideoColor(void *owner,const mine_asset_writer_video *video,uint32_t codec,uint32_t color) {
    return writerVideoHDR10(owner,video,codec,color,nullptr);
}
int32_t writerProRes(void *owner,const mine_asset_writer_video *video,uint32_t codec,uint32_t color) {
    if(!owner || !video || video->avcc_size)return MINE_EXPORT_INVALID;
    auto *writer=static_cast<PacketWriter *>(owner);
    const int profile=mine_prores_profile(codec);
    if(profile<0 || writer->container!=MINE_EXPORT_MOV)return MINE_EXPORT_UNSUPPORTED;
    if(writer->stream || writer->complete)return MINE_EXPORT_INVALID;
    try {
        auto encoder=std::make_unique<ProResEncoder>();
        int32_t status=encoder->open(*video,profile,color);
        if(!status)status=writer->video(*video,codec,color,nullptr,profile>=4);
        if(!status)writer->proresEncoder=std::move(encoder);
        return status;
    } catch(const std::bad_alloc &) { return MINE_EXPORT_MEMORY; }
}
int32_t writerProResFrameForFormat(void *owner,const mine_asset_writer_prores_frame *frame,uint32_t format) {
    return owner&&frame?static_cast<PacketWriter *>(owner)->encodeProRes(*frame,format):MINE_EXPORT_INVALID;
}
int32_t writerProResFrame(void *owner,const mine_asset_writer_prores_frame *frame) {
    return writerProResFrameForFormat(owner,frame,MINE_VIDEO_P210_VIDEO_RANGE);
}
int32_t writerVideoCodec(void *owner,const mine_asset_writer_video *video,uint32_t codec) {
    return writerVideoColor(owner,video,codec,0);
}
int32_t writerVideo(void *owner,const mine_asset_writer_video *video) {
    return writerVideoCodec(owner,video,MINE_ENCODE_AVC1);
}
int32_t writerAudio(void *owner,uint32_t rate,uint32_t channels,uint32_t expectsVideo) {
    return owner && expectsVideo<=1 ? static_cast<PacketWriter *>(owner)->audio(rate,channels,expectsVideo!=0) : MINE_EXPORT_INVALID;
}
int32_t bgraNV12(const uint8_t *bgra,uint32_t inputStride,uint8_t *y,uint32_t yStride,uint8_t *uv,uint32_t uvStride,uint32_t w,uint32_t h) {
    if(!bgra || !y || !uv || w<2 || h<2 || w>16384 || h>16384 || ((w|h)&1) ||
       inputStride<4*w || yStride<w || uvStride<w || inputStride>INT_MAX || yStride>INT_MAX || uvStride>INT_MAX)return MINE_EXPORT_INVALID;
    thread_local std::unique_ptr<SwsContext,decltype(&sws_freeContext)> scale(nullptr,sws_freeContext);
    scale.reset(sws_getCachedContext(scale.release(),w,h,AV_PIX_FMT_BGRA,w,h,AV_PIX_FMT_NV12,SWS_BILINEAR,nullptr,nullptr,nullptr));
    if(!scale)return MINE_EXPORT_MEMORY;
    const uint8_t *src[4]={bgra};uint8_t *dst[4]={y,uv};
    int ins[4]={int(inputStride)},outs[4]={int(yStride),int(uvStride)};
    return sws_scale(scale.get(),src,ins,0,h,dst,outs)==int(h)?MINE_EXPORT_OK:MINE_EXPORT_IO;
}
uint32_t aacAvailable(){return hasAAC()?1u:0u;}
int32_t writerAAC(void *owner,uint32_t rate,uint32_t channels,uint32_t bitrate,uint32_t expectsVideo) {
    if(!owner || expectsVideo>1)return MINE_EXPORT_INVALID;
    try{return static_cast<PacketWriter *>(owner)->configureAAC(rate,channels,bitrate,expectsVideo!=0);}
    catch(const std::bad_alloc &){return MINE_EXPORT_MEMORY;}
}
int32_t writerPCM(void *owner,const uint8_t *data,uint32_t frames,int64_t start) {
    return owner ? static_cast<PacketWriter *>(owner)->pcm(data,frames,start,MINE_EXPORT_PCM_S16LE) : MINE_EXPORT_INVALID;
}
int32_t writerPCMInterleaved(void *owner,const uint8_t *data,uint32_t frames,int64_t start,uint32_t format) {
    return owner ? static_cast<PacketWriter *>(owner)->pcm(data,frames,start,format) : MINE_EXPORT_INVALID;
}
int32_t writerTextTrack(void *owner,uint32_t scale,uint32_t wait) {
    return owner && wait<=1 ? static_cast<PacketWriter *>(owner)->textTrack(scale,wait!=0) : MINE_EXPORT_INVALID;
}
int32_t writerTextSample(void *owner,const uint8_t *data,uint32_t size,int64_t pts,int64_t duration) {
    return owner ? static_cast<PacketWriter *>(owner)->timedSample(false,data,size,pts,duration) : MINE_EXPORT_INVALID;
}
int32_t writerMetadataTrack(void *owner,uint32_t scale,uint32_t wait,const uint8_t *description,uint32_t size) {
    return owner && wait<=1 ? static_cast<PacketWriter *>(owner)->metadataTrack(scale,wait!=0,description,size) : MINE_EXPORT_INVALID;
}
int32_t writerMetadataSample(void *owner,const uint8_t *data,uint32_t size,int64_t pts,int64_t duration) {
    return owner ? static_cast<PacketWriter *>(owner)->timedSample(true,data,size,pts,duration) : MINE_EXPORT_INVALID;
}
int32_t writerAppend(void *owner,const uint8_t *data,uint64_t length,int64_t pts,int64_t dts,int64_t duration,uint32_t flags) {
    return owner?static_cast<PacketWriter *>(owner)->append(data,length,pts,dts,duration,flags):MINE_EXPORT_INVALID;
}
int32_t writerFinish(void *owner){return owner?static_cast<PacketWriter *>(owner)->finish():MINE_EXPORT_INVALID;}
void writerClose(void *owner){delete static_cast<PacketWriter *>(owner);}
}
uintptr_t asset_export_symbol(const std::string &name) {
    if(name=="_mine_host_asset_export_gpu_region")return reinterpret_cast<uintptr_t>(&decode_composite_region);
    if(name=="_mine_host_asset_export_gpu_close")return reinterpret_cast<uintptr_t>(&decode_composite_close);
    if(name=="_mine_host_asset_export_gpu_direct_frames")return reinterpret_cast<uintptr_t>(&decode_composite_direct);
    if(name=="_mine_host_asset_export_gpu_frames")return reinterpret_cast<uintptr_t>(&decode_composite_count);
    if(name=="_mine_host_asset_export_bgra_nv12")return reinterpret_cast<uintptr_t>(&bgraNV12);
    if(name=="_mine_host_asset_export_types")return reinterpret_cast<uintptr_t>(&types);
    if(name=="_mine_host_asset_export_open")return reinterpret_cast<uintptr_t>(&open);
    if(name=="_mine_host_asset_export_step")return reinterpret_cast<uintptr_t>(&step);
    if(name=="_mine_host_asset_export_close")return reinterpret_cast<uintptr_t>(&close);
    if(name=="_mine_host_asset_export_writer_open")return reinterpret_cast<uintptr_t>(&writerOpen);
    if(name=="_mine_host_asset_export_writer_fragment")return reinterpret_cast<uintptr_t>(&writerFragment);
    if(name=="_mine_host_asset_export_writer_text_metadata")return reinterpret_cast<uintptr_t>(&writerTextMetadata);
    if(name=="_mine_host_asset_export_writer_video")return reinterpret_cast<uintptr_t>(&writerVideo);
    if(name=="_mine_host_asset_export_writer_video_codec")return reinterpret_cast<uintptr_t>(&writerVideoCodec);
    if(name=="_mine_host_asset_export_writer_video_color")return reinterpret_cast<uintptr_t>(&writerVideoColor);
    if(name=="_mine_host_asset_export_writer_video_hdr10")return reinterpret_cast<uintptr_t>(&writerVideoHDR10);
    if(name=="_mine_host_asset_export_writer_prores")return reinterpret_cast<uintptr_t>(&writerProRes);
    if(name=="_mine_host_asset_export_writer_prores_frame")return reinterpret_cast<uintptr_t>(&writerProResFrame);
    if(name=="_mine_host_asset_export_writer_prores_frame_for_format")return reinterpret_cast<uintptr_t>(&writerProResFrameForFormat);
    if(name=="_mine_host_asset_export_writer_audio")return reinterpret_cast<uintptr_t>(&writerAudio);
    if(name=="_mine_host_asset_export_aac_available")return reinterpret_cast<uintptr_t>(&aacAvailable);
    if(name=="_mine_host_asset_export_writer_aac")return reinterpret_cast<uintptr_t>(&writerAAC);
    if(name=="_mine_host_asset_export_writer_pcm")return reinterpret_cast<uintptr_t>(&writerPCM);
    if(name=="_mine_host_asset_export_writer_pcm_interleaved")return reinterpret_cast<uintptr_t>(&writerPCMInterleaved);
    if(name=="_mine_host_asset_export_writer_text_track")return reinterpret_cast<uintptr_t>(&writerTextTrack);
    if(name=="_mine_host_asset_export_writer_text_sample")return reinterpret_cast<uintptr_t>(&writerTextSample);
    if(name=="_mine_host_asset_export_writer_metadata_track")return reinterpret_cast<uintptr_t>(&writerMetadataTrack);
    if(name=="_mine_host_asset_export_writer_metadata_sample")return reinterpret_cast<uintptr_t>(&writerMetadataSample);
    if(name=="_mine_host_asset_export_writer_append")return reinterpret_cast<uintptr_t>(&writerAppend);
    if(name=="_mine_host_asset_export_writer_finish")return reinterpret_cast<uintptr_t>(&writerFinish);
    if(name=="_mine_host_asset_export_writer_close")return reinterpret_cast<uintptr_t>(&writerClose);
    return 0;
}
}
