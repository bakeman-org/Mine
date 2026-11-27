// SPDX-License-Identifier: MIT -- file-backed reader using the existing locked LGPL FFmpeg.
#include "../../sdk/include/mine/asset_reader_abi.h"
#include "../../sdk/include/mine/decode_abi.h"
#include "../../sdk/include/mine/prores_abi.h"
#include "../../sdk/include/mine/video_pixel_formats.h"
#include "../bridge/allocation.hpp"
#include "prores_pixel_buffer.hpp"
#include "../frameworks/AVFoundation/MineMovieBox.h"
extern "C" {
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/intreadwrite.h>
#include <libavutil/mastering_display_metadata.h>
#include <libavutil/mathematics.h>
#include <libswscale/swscale.h>
#include <libswresample/swresample.h>
#include <libavutil/opt.h>
#include <libavutil/samplefmt.h>
}
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <algorithm>
#include <cerrno>
#include <climits>
#include <cmath>
#include <cstring>
#include <memory>
#include <new>
#include <string>
#include <vector>

namespace mine {
namespace {
static_assert(sizeof(mine_reader_time)==16 && sizeof(mine_reader_range)==32);
static_assert(sizeof(mine_reader_frame)==40 && sizeof(mine_reader_plane)==24);
static_assert(sizeof(mine_reader_video_config)==40);
static_assert(sizeof(mine_reader_sample_table)==72 && offsetof(mine_reader_sample_table,color_range)==68);
static_assert(sizeof(mine_hdr10_metadata)==32);
constexpr uint32_t videoType = 0x76696465;
constexpr uint32_t audioType = 0x736f756e;
constexpr uint32_t subtitleType = 0x7362746c;
constexpr uint32_t metadataType = 0x6d657461;

bool licensedProvider() {
    const char *license = avcodec_license();
    const char *config = avcodec_configuration();
    return license && config && std::strstr(license, "LGPL") &&
        !std::strstr(config, "--enable-gpl") && !std::strstr(config, "--enable-nonfree");
}

struct FileInput {
    int fd = -1;
    int64_t size = 0;
    int64_t position = 0;
    AVIOContext *io = nullptr;
    AVFormatContext *format = nullptr;

    ~FileInput() {
        if (format) avformat_close_input(&format);
        if (io) {
            av_freep(&io->buffer);
            avio_context_free(&io);
        }
        if (fd >= 0) ::close(fd);
    }

    static int read(void *opaque, uint8_t *bytes, int count) {
        auto &input = *static_cast<FileInput *>(opaque);
        if (count <= 0) return AVERROR(EINVAL);
        if (input.position>=input.size) return AVERROR_EOF;
        count=static_cast<int>(std::min<int64_t>(count,input.size-input.position));
        ssize_t result;
        do {
            result = pread(input.fd, bytes, count, input.position);
        } while (result < 0 && errno == EINTR);
        if (result < 0) return AVERROR(errno);
        if (!result) return AVERROR_EOF;
        input.position += result;
        return static_cast<int>(result);
    }

    static int64_t seek(void *opaque, int64_t offset, int whence) {
        auto &input = *static_cast<FileInput *>(opaque);
        whence &= ~AVSEEK_FORCE;
        if (whence == AVSEEK_SIZE) return input.size;
        int64_t base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? input.position :
                       whence == SEEK_END ? input.size : -1;
        if (base < 0 || offset < -base || offset > input.size - base) return AVERROR(EINVAL);
        input.position = base + offset;
        return input.position;
    }

    int32_t open(int source, bool standalone = false) {
        if (!licensedProvider()) return MINE_READER_UNSUPPORTED;
        struct stat info{};
        if (fstat(source, &info) || !S_ISREG(info.st_mode) || info.st_size <= 0) return MINE_READER_IO;
        fd = fcntl(source, F_DUPFD_CLOEXEC, 0);
        if (fd < 0) return MINE_READER_IO;
        size = static_cast<int64_t>(movieFragmentReadableEnd(fd,static_cast<uint64_t>(info.st_size)));
        auto *buffer = static_cast<uint8_t *>(av_malloc(32768));
        if (!buffer) return MINE_READER_MEMORY;
        io = avio_alloc_context(buffer, 32768, 0, this, read, nullptr, seek);
        if (!io) {
            av_free(buffer);
            return MINE_READER_MEMORY;
        }
        format = avformat_alloc_context();
        if (!format) return MINE_READER_MEMORY;
        format->pb = io;
        format->flags |= AVFMT_FLAG_CUSTOM_IO;
        if (standalone)
            format->io_open = [](AVFormatContext *, AVIOContext **, const char *, int, AVDictionary **) {
                return AVERROR(EACCES);
            };
        if (avformat_open_input(&format, nullptr, nullptr, nullptr) < 0 ||
            avformat_find_stream_info(format, nullptr) < 0)
            return MINE_READER_IO;
        return MINE_READER_OK;
    }
};

mine_reader_time mediaTime(int64_t ticks, AVRational base) {
    if (ticks == AV_NOPTS_VALUE || base.num <= 0 || base.den <= 0) return {};
    __int128 value = static_cast<__int128>(ticks) * base.num;
    if (value < INT64_MIN || value > INT64_MAX) return {};
    return {static_cast<int64_t>(value), base.den, 1};
}

uint32_t mediaType(AVMediaType type) {
    switch (type) {
    case AVMEDIA_TYPE_VIDEO: return videoType;
    case AVMEDIA_TYPE_AUDIO: return audioType;
    case AVMEDIA_TYPE_SUBTITLE: return subtitleType;
    case AVMEDIA_TYPE_DATA: return metadataType;
    default: return 0;
    }
}

int32_t copyTags(const AVDictionary *metadata, void **output, uint64_t *length) {
    *output = nullptr;
    *length = 0;
    size_t size = 0;
    const AVDictionaryEntry *entry = nullptr;
    while ((entry = av_dict_iterate(metadata, entry))) {
        for (const auto *field : {entry->key, entry->value}) {
            size_t n = std::strlen(field) + 1;
            if (n > SIZE_MAX - size) return MINE_READER_MEMORY;
            size += n;
        }
    }
    if (!size) return MINE_READER_OK;
    auto *bytes = static_cast<char *>(guest_malloc(size));
    if (!bytes) return MINE_READER_MEMORY;
    auto *cursor = bytes;
    entry = nullptr;
    while ((entry = av_dict_iterate(metadata, entry))) {
        for (const auto *field : {entry->key, entry->value}) {
            size_t n = std::strlen(field) + 1;
            std::memcpy(cursor, field, n);
            cursor += n;
        }
    }
    *output = bytes;
    *length = size;
    return MINE_READER_OK;
}

int32_t tags(int32_t fd, int32_t stream, void **output, uint64_t *length) {
    if (!output || !length || stream < -1) return MINE_READER_INVALID;
    *output = nullptr;
    *length = 0;
    FileInput input;
    int32_t status = input.open(fd);
    if (status) return status;
    if (stream >= 0 && static_cast<unsigned>(stream) >= input.format->nb_streams)
        return MINE_READER_INVALID;
    const AVDictionary *metadata = stream < 0 ? input.format->metadata : input.format->streams[stream]->metadata;
    return copyTags(metadata, output, length);
}

mine_reader_track trackInfo(AVFormatContext *format, unsigned index) {
    AVStream *stream = format->streams[index];
    const AVCodecParameters &codec = *stream->codecpar;
    mine_reader_track track{};
    track.index = index;
    track.identifier = stream->id;
    track.media_type = mediaType(codec.codec_type);
    if (track.media_type == audioType && codec.sample_rate > 0 && codec.sample_rate <= 0xffffff)
        track.audio_format = (static_cast<uint32_t>(codec.sample_rate) << 8) |
                             static_cast<uint32_t>(std::clamp(codec.ch_layout.nb_channels, 0, 255));
    track.width = std::max(0, codec.width);
    track.height = std::max(0, codec.height);
    track.duration = mediaTime(stream->duration, stream->time_base);
    track.start = mediaTime(stream->start_time, stream->time_base);
    if (track.media_type == videoType) {
        AVRational rate = av_guess_frame_rate(format, stream, nullptr);
        if (rate.num > 0 && rate.den > 0) track.frame_rate = av_q2d(rate);
    }
    if (codec.bit_rate > 0) track.bit_rate = codec.bit_rate;
    return track;
}

int32_t probe(int32_t fd, mine_reader_track **output, uint32_t *count) {
    *output = nullptr;
    *count = 0;
    try {
        FileInput input;
        int32_t status = input.open(fd);
        if (status) return status;
        std::vector<mine_reader_track> tracks;
        for (unsigned i = 0; i < input.format->nb_streams; ++i) {
            auto track = trackInfo(input.format, i);
            if (track.media_type) tracks.push_back(track);
        }
        if (tracks.size() > UINT32_MAX || tracks.size() > SIZE_MAX / sizeof(mine_reader_track))
            return MINE_READER_MEMORY;
        if (tracks.empty()) return MINE_READER_OK;
        auto *copy = static_cast<mine_reader_track *>(guest_malloc(tracks.size() * sizeof(tracks[0])));
        if (!copy) return MINE_READER_MEMORY;
        std::memcpy(copy, tracks.data(), tracks.size() * sizeof(tracks[0]));
        *output = copy;
        *count = tracks.size();
        return MINE_READER_OK;
    } catch (const std::bad_alloc &) {
        return MINE_READER_MEMORY;
    }
}

const char *displayCodec(AVCodecID codec) {
    switch (codec) {
    case AV_CODEC_ID_H264: return "H.264";
    case AV_CODEC_ID_HEVC: return "HEVC";
    case AV_CODEC_ID_PRORES: return "Apple ProRes";
    case AV_CODEC_ID_AAC: return "AAC";
    case AV_CODEC_ID_ALAC: return "Apple Lossless";
    case AV_CODEC_ID_MP3: return "MP3";
    case AV_CODEC_ID_FLAC: return "FLAC";
    case AV_CODEC_ID_OPUS: return "Opus";
    case AV_CODEC_ID_AV1: return "AV1";
    case AV_CODEC_ID_VP9: return "VP9";
    case AV_CODEC_ID_VP8: return "VP8";
    default: return codec == AV_CODEC_ID_NONE ? "" : avcodec_get_name(codec);
    }
}

int32_t metadata(int32_t fd, mine_reader_metadata_track **output, uint32_t *count,
                 void **tagBytes, uint64_t *tagLength) {
    if (!output || !count || !tagBytes || !tagLength) return MINE_READER_INVALID;
    *output = nullptr;
    *count = 0;
    *tagBytes = nullptr;
    *tagLength = 0;
    FileInput input;
    int32_t status = input.open(fd, true);
    if (status) return status;
    const unsigned streamCount = input.format->nb_streams;
    if (streamCount > SIZE_MAX / sizeof(mine_reader_metadata_track)) return MINE_READER_MEMORY;
    auto *rows = streamCount ? static_cast<mine_reader_metadata_track *>(guest_malloc(streamCount * sizeof(mine_reader_metadata_track))) : nullptr;
    if (streamCount && !rows) return MINE_READER_MEMORY;
    status = copyTags(input.format->metadata, tagBytes, tagLength);
    if (status) {
        guest_free(rows);
        return status;
    }
    for (unsigned i = 0; i < streamCount; ++i) {
        auto track = trackInfo(input.format, i);
        if (!track.media_type) continue;
        auto &row = rows[(*count)++];
        row = {};
        row.track = track;
        const auto &parameters = *input.format->streams[i]->codecpar;
        int bits = parameters.bits_per_raw_sample > 0 ? parameters.bits_per_raw_sample : parameters.bits_per_coded_sample;
        if (bits <= 0 && track.media_type == audioType) bits = av_get_bits_per_sample(parameters.codec_id);
        row.bits_per_sample = std::max(0, bits);
        std::strncpy(row.codec, displayCodec(parameters.codec_id), sizeof(row.codec) - 1);
    }
    *output = rows;
    return MINE_READER_OK;
}

// Read compression packets in decode order and keep the file/extradata owner
// alive while the guest VideoToolbox session consumes each borrowed packet.
struct VideoPackets {
    FileInput input;
    AVPacket *packet = av_packet_alloc();
    AVStream *stream = nullptr;
    ~VideoPackets() { av_packet_free(&packet); }
};
constexpr uint32_t sampleTag(char a,char b,char c,char d) {
    return uint32_t(a)<<24 | uint32_t(b)<<16 | uint32_t(c)<<8 | uint32_t(d);
}

int32_t readerColorRange(AVColorRange range) {
    if (range==AVCOL_RANGE_MPEG) return MINE_READER_COLOR_RANGE_VIDEO;
    if (range==AVCOL_RANGE_JPEG) return MINE_READER_COLOR_RANGE_FULL;
    return MINE_READER_COLOR_RANGE_UNSPECIFIED;
}

constexpr uint32_t bothHDRFields=MINE_HDR10_MASTERING|MINE_HDR10_CONTENT_LIGHT;

void addHDR(mine_hdr10_metadata &destination,const mine_hdr10_metadata &source) {
    if (!mine_hdr10_valid(&source)) return;
    const uint32_t missing=source.flags & ~destination.flags;
    if (missing & MINE_HDR10_MASTERING)
        std::memcpy(destination.mastering,source.mastering,sizeof(source.mastering));
    if (missing & MINE_HDR10_CONTENT_LIGHT)
        std::memcpy(destination.light,source.light,sizeof(source.light));
    destination.flags|=missing;
}

bool scaleHDR(AVRational rational,int scale,uint32_t limit,uint32_t &result) {
    if (rational.num<0 || rational.den<=0) return false;
    const int64_t value=av_rescale_rnd(rational.num,scale,rational.den,AV_ROUND_NEAR_INF);
    if (value<0 || value>limit) return false;
    result=static_cast<uint32_t>(value);
    return true;
}

void readStreamHDR(const AVCodecParameters &codec,mine_hdr10_metadata &hdr) {
    const auto *side=av_packet_side_data_get(codec.coded_side_data,codec.nb_coded_side_data,
                                            AV_PKT_DATA_MASTERING_DISPLAY_METADATA);
    if (side && side->size>=sizeof(AVMasteringDisplayMetadata)) {
        const auto &display=*reinterpret_cast<const AVMasteringDisplayMetadata *>(side->data);
        const AVRational coordinates[]={
            display.display_primaries[1][0],display.display_primaries[1][1],
            display.display_primaries[2][0],display.display_primaries[2][1],
            display.display_primaries[0][0],display.display_primaries[0][1],
            display.white_point[0],display.white_point[1]};
        mine_hdr10_metadata candidate{};
        uint32_t maximum=0,minimum=0;
        bool valid=display.has_primaries && display.has_luminance &&
            scaleHDR(display.max_luminance,10000,INT32_MAX,maximum) &&
            scaleHDR(display.min_luminance,10000,INT32_MAX,minimum);
        for (unsigned index=0;valid && index<8;++index) {
            uint32_t xy=0;
            valid=scaleHDR(coordinates[index],50000,50000,xy);
            AV_WB16(candidate.mastering+index*2,xy);
        }
        if (valid) {
            candidate.flags=MINE_HDR10_MASTERING;
            AV_WB32(candidate.mastering+16,maximum);
            AV_WB32(candidate.mastering+20,minimum);
            addHDR(hdr,candidate);
        }
    }
    side=av_packet_side_data_get(codec.coded_side_data,codec.nb_coded_side_data,
                                 AV_PKT_DATA_CONTENT_LIGHT_LEVEL);
    if (side && side->size>=sizeof(AVContentLightMetadata)) {
        const auto &light=*reinterpret_cast<const AVContentLightMetadata *>(side->data);
        if (light.MaxCLL<=UINT16_MAX && light.MaxFALL<=UINT16_MAX) {
            mine_hdr10_metadata candidate{.flags=MINE_HDR10_CONTENT_LIGHT};
            AV_WB16(candidate.light,light.MaxCLL);
            AV_WB16(candidate.light+2,light.MaxFALL);
            addHDR(hdr,candidate);
        }
    }
}

// Read RBSP syntax in place, dropping HEVC emulation-prevention bytes.
struct HEVCSEI {
    const uint8_t *next,*end;
    unsigned zeroes=0;
    bool byte(uint8_t &value) {
        if (next==end) return false;
        value=*next++;
        if (zeroes==2 && value==3) {
            if (next==end || *next>3) return false;
            value=*next++;
            zeroes=0;
        }
        zeroes=value ? 0 : std::min(zeroes+1,2u);
        return true;
    }
    bool field(uint32_t &value) {
        value=0;
        uint8_t part;
        do {
            if (!byte(part) || value>UINT32_MAX-part) return false;
            value+=part;
        } while (part==255);
        return true;
    }
};

void readHEVCSEI(const uint8_t *data,size_t size,mine_hdr10_metadata &hdr) {
    if (size<2 || hdr.flags==bothHDRFields) return;
    const unsigned nalType=(data[0]>>1)&63;
    if (nalType!=39 && nalType!=40) return;
    HEVCSEI reader{data+2,data+size};
    uint32_t type,length;
    while (hdr.flags!=bothHDRFields && reader.field(type) && reader.field(length)) {
        mine_hdr10_metadata candidate{};
        uint8_t *target=nullptr;
        if (type==137 && length==sizeof(candidate.mastering) && !(hdr.flags&MINE_HDR10_MASTERING)) {
            candidate.flags=MINE_HDR10_MASTERING;
            target=candidate.mastering;
        } else if (type==144 && length==sizeof(candidate.light) && !(hdr.flags&MINE_HDR10_CONTENT_LIGHT)) {
            candidate.flags=MINE_HDR10_CONTENT_LIGHT;
            target=candidate.light;
        }
        for (uint32_t index=0;index<length;++index) {
            uint8_t value;
            if (!reader.byte(value)) return;
            if (target) target[index]=value;
        }
        if (target) addHDR(hdr,candidate);
    }
}

bool hasHEVCConfiguration(const AVCodecParameters &codec) {
    return codec.codec_id==AV_CODEC_ID_HEVC && codec.extradata_size>=23 &&
           codec.extradata && codec.extradata[0]==1;
}

void readConfigurationHDR(const AVCodecParameters &codec,mine_hdr10_metadata &hdr) {
    readStreamHDR(codec,hdr);
    if (!hasHEVCConfiguration(codec) || hdr.flags==bothHDRFields) return;
    const uint8_t *next=codec.extradata+23;
    const uint8_t *end=codec.extradata+codec.extradata_size;
    for (unsigned array=0;array<codec.extradata[22] && hdr.flags!=bothHDRFields;++array) {
        if (end-next<3) return;
        const unsigned count=AV_RB16(next+1);
        next+=3;
        for (unsigned index=0;index<count && hdr.flags!=bothHDRFields;++index) {
            if (end-next<2) return;
            const unsigned size=AV_RB16(next);
            next+=2;
            if (size>static_cast<size_t>(end-next)) return;
            readHEVCSEI(next,size,hdr);
            next+=size;
        }
    }
}

void readPacketHDR(const AVCodecParameters &codec,const AVPacket &packet,mine_hdr10_metadata &hdr) {
    if (!hasHEVCConfiguration(codec) || hdr.flags==bothHDRFields || packet.size<=0 || !packet.data) return;
    const unsigned prefix=(codec.extradata[21]&3)+1;
    const uint8_t *next=packet.data;
    size_t remaining=static_cast<size_t>(packet.size);
    while (remaining>=prefix && hdr.flags!=bothHDRFields) {
        uint32_t size=0;
        for (unsigned index=0;index<prefix;++index) size=(size<<8)|*next++;
        remaining-=prefix;
        if (!size || size>remaining) return;
        readHEVCSEI(next,size,hdr);
        next+=size;
        remaining-=size;
    }
}

void readTrackHDR(FileInput &input,const AVStream &video,mine_hdr10_metadata &hdr) {
    readConfigurationHDR(*video.codecpar,hdr);
    if (!hasHEVCConfiguration(*video.codecpar) || hdr.flags==bothHDRFields) return;
    for (unsigned index=0;index<input.format->nb_streams;++index)
        if (index!=static_cast<unsigned>(video.index)) input.format->streams[index]->discard=AVDISCARD_ALL;
    AVPacket *packet=av_packet_alloc();
    if (!packet) return;
    // Static in-band metadata belongs to the opening access unit. If a file
    // reader follows this probe it always seeks to its requested time range.
    while (av_read_frame(input.format,packet)>=0) {
        if (packet->stream_index==video.index && packet->size>0) {
            readPacketHDR(*video.codecpar,*packet,hdr);
            break;
        }
        av_packet_unref(packet);
    }
    av_packet_free(&packet);
}

int32_t openVideo(int32_t fd,int32_t index,void **out,mine_reader_video_config *config,
                  bool allowModern,mine_hdr10_metadata *hdr=nullptr) {
    if (!out || !config) return MINE_READER_INVALID;
    *out=nullptr;*config={};
    if (hdr) *hdr={};
    auto reader=std::unique_ptr<VideoPackets>(new(std::nothrow) VideoPackets);
    if (!reader || !reader->packet) return MINE_READER_MEMORY;
    int32_t status=reader->input.open(fd);
    if (status) return status;
    if (index<0 || static_cast<unsigned>(index)>=reader->input.format->nb_streams) return MINE_READER_INVALID;
    reader->stream=reader->input.format->streams[index];
    auto *codec=reader->stream->codecpar;
    const bool hevc=codec->codec_id==AV_CODEC_ID_HEVC;
    const bool av1=codec->codec_id==AV_CODEC_ID_AV1;
    if ((codec->codec_id!=AV_CODEC_ID_H264 && (!allowModern || !(hevc || av1))) ||
        !codec->extradata || codec->extradata_size<(av1?4:hevc?23:7) ||
        (av1?!mine_av1_420_config(codec->extradata,codec->extradata_size,nullptr):codec->extradata[0]!=1) ||
        codec->width<=0 || codec->height<=0) return MINE_READER_UNSUPPORTED;
    const auto *extra=codec->extradata;
    const bool main10=hevc && (extra[1]&31)==2 && (extra[16]&3)==1 && (extra[17]&7)==2 && (extra[18]&7)==2;
    const int32_t colorRange=readerColorRange(codec->color_range);
    // Older NV12 surfaces only support video range.
    if (colorRange==MINE_READER_COLOR_RANGE_FULL && !main10 && !av1) return MINE_READER_UNSUPPORTED;
    const uint32_t tag=av1?MINE_DECODE_AV1:hevc?MINE_DECODE_HEVC:MINE_DECODE_AVC;
    if (hdr) readTrackHDR(reader->input,*reader->stream,*hdr);
    *config={codec->extradata,static_cast<uint32_t>(codec->extradata_size),static_cast<uint32_t>(codec->width),
             static_cast<uint32_t>(codec->height),tag,codec->color_primaries,codec->color_trc,codec->color_space,colorRange};
    *out=reader.release();return MINE_READER_OK;
}
int32_t openVideoABI(int32_t fd,int32_t index,void **out,mine_reader_video_config *config) {
    return openVideo(fd,index,out,config,true);
}
int32_t openVideoWithHDR(int32_t fd,int32_t index,void **out,mine_reader_video_config *config,mine_hdr10_metadata *hdr) {
    return openVideo(fd,index,out,config,true,hdr);
}
int32_t openH264(int32_t fd,int32_t index,void **out,mine_reader_h264_config *config) {
    if (!config) return MINE_READER_INVALID;
    mine_reader_video_config full{};
    int32_t result=openVideo(fd,index,out,&full,false);
    *config={full.configuration,full.length,full.width,full.height,full.primaries,full.transfer,full.matrix};
    return result;
}
int32_t seekVideo(void *opaque,mine_reader_time time) {
    auto *reader=static_cast<VideoPackets *>(opaque);
    if (!reader || !time.valid || time.scale<=0) return MINE_READER_INVALID;
    auto *stream=reader->stream;
    int64_t target=av_rescale_q_rnd(time.value,{1,time.scale},stream->time_base,
                                   static_cast<AVRounding>(AV_ROUND_DOWN|AV_ROUND_PASS_MINMAX));
    av_packet_unref(reader->packet);
    return avformat_seek_file(reader->input.format,stream->index,INT64_MIN,target,target,AVSEEK_FLAG_BACKWARD)<0?
        MINE_READER_IO:MINE_READER_OK;
}
int32_t nextVideo(void *opaque,mine_reader_video_packet *out) {
    auto *reader=static_cast<VideoPackets *>(opaque);
    if (!reader || !out) return MINE_READER_INVALID;
    *out={};
    auto *packet=reader->packet;auto *stream=reader->stream;
    int result;
    do {
        av_packet_unref(packet);result=av_read_frame(reader->input.format,packet);
    } while (result>=0 && (packet->stream_index!=stream->index || !packet->size));
    if (result<0) return result==AVERROR_EOF?MINE_READER_END:MINE_READER_IO;
    if (packet->pts==AV_NOPTS_VALUE || packet->size<0 || !packet->data) return MINE_READER_UNSUPPORTED;
    auto duration=mediaTime(packet->duration,stream->time_base);
    if (!packet->duration) {
        auto fps=av_guess_frame_rate(reader->input.format,stream,nullptr);
        duration=mediaTime(fps.den,{1,fps.num});
    }
    *out={packet->data,static_cast<uint32_t>(packet->size),0,mediaTime(packet->pts,stream->time_base),
          mediaTime(packet->dts,stream->time_base),duration};
    return MINE_READER_OK;
}
void closeVideo(void *opaque) { delete static_cast<VideoPackets *>(opaque); }

uint32_t sampleCodec(const AVCodecParameters &codec) {
    uint32_t tag=__builtin_bswap32(codec.codec_tag);
    if (codec.codec_type == AVMEDIA_TYPE_DATA && tag == sampleTag('m','e','b','x')) return tag;
    switch (codec.codec_id) {
    case AV_CODEC_ID_H264:
        return tag==sampleTag('a','v','c','1') || tag==sampleTag('a','v','c','3') ? tag : 0;
    case AV_CODEC_ID_HEVC:
        return tag==sampleTag('h','v','c','1') || tag==sampleTag('h','e','v','1') ? tag : 0;
    case AV_CODEC_ID_AV1:
        return tag==MINE_DECODE_AV1 ? tag : 0;
    case AV_CODEC_ID_PRORES:
        return mine_prores_profile(tag)>=0?tag:0;
    case AV_CODEC_ID_AAC: return tag==sampleTag('m','p','4','a') ? sampleTag('a','a','c',' ') : 0;
    case AV_CODEC_ID_ALAC: return tag==sampleTag('a','l','a','c') ? tag : 0;
    case AV_CODEC_ID_MOV_TEXT: return tag==sampleTag('t','x','3','g') || tag==sampleTag('t','e','x','t') ? tag : 0;
    default: return 0;
    }
}

mine_reader_sample_table streamConfiguration(const AVStream &stream,uint32_t tag,
        const uint8_t *configuration,uint32_t bytes) {
    const auto &codec=*stream.codecpar;
    AVRational aspect=stream.sample_aspect_ratio.num>0 ? stream.sample_aspect_ratio : codec.sample_aspect_ratio;
    const int packetInfo=codec.codec_id==AV_CODEC_ID_PRORES?codec.bits_per_coded_sample:codec.frame_size;
    return {mediaType(codec.codec_type),tag,0,static_cast<uint32_t>(std::max(stream.time_base.den,0)),
        static_cast<uint32_t>(std::max(codec.width,0)),static_cast<uint32_t>(std::max(codec.height,0)),
        static_cast<uint32_t>(std::max(aspect.num,0)),static_cast<uint32_t>(std::max(aspect.den,0)),
        codec.color_primaries,codec.color_trc,codec.color_space,static_cast<uint32_t>(std::max(codec.sample_rate,0)),
        static_cast<uint32_t>(std::max(codec.ch_layout.nb_channels,0)),{static_cast<uint32_t>(std::max(packetInfo,0))},
        configuration,bytes,readerColorRange(codec.color_range)};
}

int32_t trackFormatWithHDR(int32_t fd,int32_t index,void **storage,mine_reader_sample_table *configuration,
                           mine_hdr10_metadata *hdr) {
    if (!storage || !configuration || index<0) return MINE_READER_INVALID;
    *storage=nullptr;
    *configuration={};
    if (hdr) *hdr={};
    FileInput input;
    int32_t status=input.open(fd,true);
    if (status) return status;
    if (static_cast<unsigned>(index)>=input.format->nb_streams) return MINE_READER_INVALID;
    auto &stream=*input.format->streams[index];
    const auto &codec=*stream.codecpar;
    uint32_t tag=sampleCodec(codec);
    if (!tag || codec.extradata_size<0 || (codec.extradata_size && !codec.extradata))
        return MINE_READER_UNSUPPORTED;
    uint8_t *copy=nullptr;
    if (codec.extradata_size) {
        copy=static_cast<uint8_t *>(guest_malloc(codec.extradata_size));
        if (!copy) return MINE_READER_MEMORY;
        std::memcpy(copy,codec.extradata,codec.extradata_size);
    }
    *configuration=streamConfiguration(stream,tag,copy,codec.extradata_size);
    *storage=copy;
    if (hdr && codec.codec_type==AVMEDIA_TYPE_VIDEO) readTrackHDR(input,stream,*hdr);
    return MINE_READER_OK;
}
int32_t trackFormat(int32_t fd,int32_t index,void **storage,mine_reader_sample_table *configuration) {
    return trackFormatWithHDR(fd,index,storage,configuration,nullptr);
}

int32_t sampleTableWithHDR(int32_t fd,int32_t index,mine_reader_sample **samples,mine_reader_sample_table *configuration,
                            mine_hdr10_metadata *hdr) {
    if (!samples || !configuration)return MINE_READER_INVALID;
    *samples=nullptr;
    *configuration={};
    if (hdr) *hdr={};
    try {
        FileInput input;
        int32_t status=input.open(fd, true);
        if (status)return status;
        if (index<0 || static_cast<unsigned>(index)>=input.format->nb_streams)return MINE_READER_INVALID;
        // These MOV/MP4 sample formats reach av_read_frame without bitstream
        // conversion. Their packet offsets address the original sample bytes.
        if (std::strcmp(input.format->iformat->name,"mov,mp4,m4a,3gp,3g2,mj2"))return MINE_READER_UNSUPPORTED;
        auto *stream=input.format->streams[index];
        const auto &codec=*stream->codecpar;
        uint32_t tag=sampleCodec(codec);
        if (!tag || stream->time_base.num<=0 || stream->time_base.den<=0 || codec.extradata_size<0)
            return MINE_READER_UNSUPPORTED;
        if (hdr && codec.codec_type==AVMEDIA_TYPE_VIDEO) readConfigurationHDR(codec,*hdr);
        for (unsigned i=0; i<input.format->nb_streams; ++i)
            if (i!=static_cast<unsigned>(index)) input.format->streams[i]->discard=AVDISCARD_ALL;
        auto releasePacket=[](AVPacket *packet){av_packet_free(&packet);};
        std::unique_ptr<AVPacket,decltype(releasePacket)> packet(av_packet_alloc(),releasePacket);
        if (!packet)return MINE_READER_MEMORY;
        std::vector<mine_reader_sample> entries;
        int initialCapacity=avformat_index_get_entries_count(stream);
        if (initialCapacity>0)entries.reserve(static_cast<size_t>(initialCapacity));
        int64_t lastDTS=INT64_MIN;
        while (true) {
            int read=av_read_frame(input.format,packet.get());
            if (read==AVERROR_EOF)break;
            if (read<0)return MINE_READER_IO;
            if (packet->stream_index==index && packet->size>0) {
                if (packet->pos<0 || packet->pos>input.size || packet->size>input.size-packet->pos ||
                    (packet->flags&AV_PKT_FLAG_CORRUPT) || av_packet_get_side_data(packet.get(),AV_PKT_DATA_ENCRYPTION_INFO,nullptr) ||
                    av_packet_get_side_data(packet.get(),AV_PKT_DATA_NEW_EXTRADATA,nullptr))return MINE_READER_UNSUPPORTED;
                if (hdr && entries.empty()) readPacketHDR(codec,*packet,*hdr);
                auto pts=mediaTime(packet->pts,stream->time_base),dts=mediaTime(packet->dts,stream->time_base);
                auto duration=mediaTime(packet->duration,stream->time_base);
                if (!pts.valid || !dts.valid || !duration.valid || duration.value<0 || dts.value<lastDTS)
                    return MINE_READER_UNSUPPORTED;
                lastDTS=dts.value;
                uint32_t flags=0;
                if (packet->flags&AV_PKT_FLAG_KEY)flags|=MINE_READER_SAMPLE_KEY;
                if (packet->flags&AV_PKT_FLAG_DISPOSABLE)flags|=MINE_READER_SAMPLE_DISPOSABLE;
                entries.push_back({packet->pos,pts.value,dts.value,duration.value,static_cast<uint32_t>(packet->size),flags});
            }
            av_packet_unref(packet.get());
        }
        if (entries.empty())return MINE_READER_UNSUPPORTED;
        for (size_t i=1;i<entries.size();++i) {
            auto &prior=entries[i-1];
            auto span=static_cast<__int128>(entries[i].dts)-prior.dts;
            if (!prior.duration && span>0 && span<=INT64_MAX)prior.duration=static_cast<int64_t>(span);
        }
        if (!entries.back().duration && entries.size()>1)entries.back().duration=entries[entries.size()-2].duration;
        const size_t extra=codec.extradata_size;
        if (entries.size()>UINT32_MAX || entries.size()>(SIZE_MAX-extra)/sizeof(mine_reader_sample))return MINE_READER_MEMORY;
        size_t bytes=entries.size()*sizeof(mine_reader_sample);
        auto *copy=static_cast<mine_reader_sample *>(guest_malloc(bytes+extra));
        if (!copy)return MINE_READER_MEMORY;
        auto *extradata=reinterpret_cast<uint8_t *>(copy)+bytes;
        std::memcpy(copy,entries.data(),bytes);
        if (extra)std::memcpy(extradata,codec.extradata,extra);
        *configuration=streamConfiguration(*stream,tag,extra ? extradata : nullptr,static_cast<uint32_t>(extra));
        configuration->count=static_cast<uint32_t>(entries.size());
        *samples=copy;
        return MINE_READER_OK;
    } catch (const std::bad_alloc &) {
        return MINE_READER_MEMORY;
    }
}
int32_t sampleTable(int32_t fd,int32_t index,mine_reader_sample **samples,mine_reader_sample_table *configuration) {
    return sampleTableWithHDR(fd,index,samples,configuration,nullptr);
}

struct Reader {
    FileInput input;
    AVCodecContext *codec = nullptr;
    AVFrame *frame = nullptr;
    AVPacket *packet = nullptr;
    AVStream *stream = nullptr;
    SwsContext *scaler = nullptr;
    int streamIndex = -1;
    bool draining = false;
    bool ready = false;
    uint32_t packedFormat = 0;
    std::vector<mine_reader_range> ranges;
    size_t rangeIndex = 0;

    ~Reader() {
        sws_freeContext(scaler);
        av_packet_free(&packet);
        av_frame_free(&frame);
        avcodec_free_context(&codec);
    }

    int32_t open(int fd, int index, uint32_t pixels=0) {
        int32_t status = input.open(fd);
        if (status) return status;
        if (index < 0 || static_cast<unsigned>(index) >= input.format->nb_streams) return MINE_READER_INVALID;
        stream = input.format->streams[index];
        streamIndex = index;
        const auto id = stream->codecpar->codec_id;
        if (stream->codecpar->codec_type != AVMEDIA_TYPE_VIDEO ||
            (id != AV_CODEC_ID_H264 && id != AV_CODEC_ID_HEVC && id != AV_CODEC_ID_PRORES)) return MINE_READER_UNSUPPORTED;
        if (pixels && id != AV_CODEC_ID_PRORES) return MINE_READER_UNSUPPORTED;
        const AVCodec *decoder = avcodec_find_decoder(id);
        if (!decoder) return MINE_READER_UNSUPPORTED;
        codec = avcodec_alloc_context3(decoder);
        if (!codec) return MINE_READER_MEMORY;
        if (avcodec_parameters_to_context(codec, stream->codecpar) < 0) return MINE_READER_IO;
        codec->thread_count = id == AV_CODEC_ID_PRORES ? 4 : 1;
        if (id == AV_CODEC_ID_PRORES) codec->thread_type = FF_THREAD_SLICE;
        if (pixels && av_opt_set_int(codec->priv_data,"mine_high_depth",1,0)<0)return MINE_READER_UNSUPPORTED;
        if (avcodec_open2(codec, decoder, nullptr) < 0) return MINE_READER_UNSUPPORTED;
        packedFormat=pixels;
        frame = av_frame_alloc();
        packet = av_packet_alloc();
        return frame && packet ? MINE_READER_OK : MINE_READER_MEMORY;
    }

    int32_t seekRange() {
        ready = false;
        av_frame_unref(frame);
        av_packet_unref(packet);
        draining = false;
        while (rangeIndex < ranges.size() && stream->duration != AV_NOPTS_VALUE && stream->start_time != AV_NOPTS_VALUE) {
            __int128 end = static_cast<__int128>(stream->start_time) + stream->duration;
            const auto &start = ranges[rangeIndex].start;
            if (end < INT64_MIN || end > INT64_MAX ||
                av_compare_ts(start.value, {1, start.scale}, static_cast<int64_t>(end), stream->time_base) < 0) break;
            ++rangeIndex;
        }
        if (rangeIndex >= ranges.size()) return MINE_READER_END;
        mine_reader_time start = ranges[rangeIndex].start;
        int64_t target = av_rescale_q_rnd(start.value, AVRational{1, start.scale}, stream->time_base,
                                         static_cast<AVRounding>(AV_ROUND_DOWN | AV_ROUND_PASS_MINMAX));
        if (avformat_seek_file(input.format, streamIndex, INT64_MIN, target, target, AVSEEK_FLAG_BACKWARD) < 0)
            return MINE_READER_IO;
        avcodec_flush_buffers(codec);
        return MINE_READER_OK;
    }

    int32_t decode() {
        av_frame_unref(frame);
        ready = false;
        for (;;) {
            int result = avcodec_receive_frame(codec, frame);
            if (!result) return MINE_READER_OK;
            if (result == AVERROR_EOF) return MINE_READER_END;
            if (result != AVERROR(EAGAIN) || draining) return MINE_READER_IO;
            do {
                av_packet_unref(packet);
                result = av_read_frame(input.format, packet);
            } while (result >= 0 && packet->stream_index != streamIndex);
            if (result == AVERROR_EOF) {
                if (avcodec_send_packet(codec, nullptr) < 0) return MINE_READER_IO;
                draining = true;
            } else if (result < 0 || avcodec_send_packet(codec, packet) < 0) {
                return MINE_READER_IO;
            }
        }
    }

    int32_t next(mine_reader_frame *output) {
        *output = {};
        for (;;) {
            if (rangeIndex >= ranges.size()) return MINE_READER_END;
            const auto &range = ranges[rangeIndex];
            if (range.end.valid && av_compare_ts(range.start.value, {1, range.start.scale},
                    range.end.value, {1, range.end.scale}) == 0) {
                ++rangeIndex;
                int32_t status = seekRange();
                if (status) return status;
                continue;
            }
            int32_t status = decode();
            if (status != MINE_READER_OK && status != MINE_READER_END) return status;
            bool afterEnd = status == MINE_READER_OK && range.end.valid &&
                av_compare_ts(frame->best_effort_timestamp, stream->time_base,
                              range.end.value, {1, range.end.scale}) >= 0;
            if (status == MINE_READER_END || afterEnd) {
                ++rangeIndex;
                status = seekRange();
                if (status) return status;
                continue;
            }
            if (frame->best_effort_timestamp == AV_NOPTS_VALUE) return MINE_READER_UNSUPPORTED;
            if (av_compare_ts(frame->best_effort_timestamp, stream->time_base,
                              range.start.value, {1, range.start.scale}) < 0) continue;
            if (frame->format != AV_PIX_FMT_YUV420P && frame->format != AV_PIX_FMT_YUVJ420P &&
                frame->format != AV_PIX_FMT_NV12 && codec->codec_id != AV_CODEC_ID_PRORES)
                return MINE_READER_UNSUPPORTED;
            if (frame->width <= 0 || frame->height <= 0 || frame->width > 16384 || frame->height > 16384)
                return MINE_READER_UNSUPPORTED;
            if (packedFormat && frame->decode_error_flags)return MINE_READER_IO;
            output->width = frame->width;
            output->height = frame->height;
            output->pts = mediaTime(frame->best_effort_timestamp, stream->time_base);
            output->duration = mediaTime(frame->duration, stream->time_base);
            if (!frame->duration) {
                AVRational rate = av_guess_frame_rate(input.format, stream, frame);
                output->duration = mediaTime(rate.den, {1, rate.num});
            }
            if (!output->pts.valid) return MINE_READER_UNSUPPORTED;
            ready = true;
            return MINE_READER_OK;
        }
    }
};

int32_t openWithFormat(int32_t fd,int32_t stream,uint32_t format,void **output) {
    if (!output)return MINE_READER_INVALID;
    *output = nullptr;
    try {
        auto reader = std::make_unique<Reader>();
        int32_t status = reader->open(fd, stream, format);
        if (!status) *output = reader.release();
        return status;
    } catch (const std::bad_alloc &) {
        return MINE_READER_MEMORY;
    }
}
int32_t open(int32_t fd,int32_t stream,void **output) {
    return openWithFormat(fd,stream,0,output);
}
int32_t openPackedProRes(int32_t fd,int32_t stream,uint32_t format,void **output) {
    if(format!=MINE_VIDEO_AYUV16_VIDEO_RANGE && format!=MINE_VIDEO_V216_VIDEO_RANGE) {
        if(output)*output=nullptr;
        return MINE_READER_INVALID;
    }
    return openWithFormat(fd,stream,format,output);
}

int32_t setRanges(void *opaque, const mine_reader_range *ranges, uint32_t count) {
    auto &reader = *static_cast<Reader *>(opaque);
    if (count && !ranges) return MINE_READER_INVALID;
    try {
        for (uint32_t i = 0; i < count; ++i) {
            const auto &range = ranges[i];
            if (!range.start.valid || range.start.scale <= 0 || range.start.value < 0 ||
                (range.end.valid && (range.end.scale <= 0 ||
                    av_compare_ts(range.start.value, {1, range.start.scale}, range.end.value, {1, range.end.scale}) > 0)))
                return MINE_READER_INVALID;
        }
        if (count) reader.ranges.assign(ranges, ranges + count);
        else reader.ranges.clear();
        reader.rangeIndex = 0;
        int32_t status = reader.seekRange();
        return status == MINE_READER_END ? MINE_READER_OK : status;
    } catch (const std::bad_alloc &) {
        return MINE_READER_MEMORY;
    }
}

int32_t next(void *reader, mine_reader_frame *frame) {
    return static_cast<Reader *>(reader)->next(frame);
}

bool fitsPlane(const mine_reader_plane &plane,size_t row,size_t height) {
    return plane.data && plane.stride>=row && plane.stride<=INT_MAX &&
           plane.stride<=SIZE_MAX/height && plane.capacity>=plane.stride*height;
}

int32_t scaleFrame(Reader &reader,AVPixelFormat destination,uint32_t width,uint32_t height,
                   const mine_reader_plane *planes,unsigned count) {
    AVFrame *frame=reader.frame;
    uint8_t *output[4]={};
    int strides[4]={};
    for(unsigned index=0;index<count;++index) {
        output[index]=static_cast<uint8_t *>(planes[index].data);
        strides[index]=static_cast<int>(planes[index].stride);
    }
    reader.scaler=sws_getCachedContext(reader.scaler,frame->width,frame->height,static_cast<AVPixelFormat>(frame->format),
        width,height,destination,SWS_BILINEAR,nullptr,nullptr,nullptr);
    if(!reader.scaler)return MINE_READER_MEMORY;
    int colorspace=SWS_CS_DEFAULT;
    if(frame->colorspace==AVCOL_SPC_BT709)colorspace=SWS_CS_ITU709;
    else if(frame->colorspace==AVCOL_SPC_FCC)colorspace=SWS_CS_FCC;
    else if(frame->colorspace==AVCOL_SPC_SMPTE240M)colorspace=SWS_CS_SMPTE240M;
    else if(frame->colorspace==AVCOL_SPC_BT2020_NCL)colorspace=SWS_CS_BT2020;
    const int *coefficients=sws_getCoefficients(colorspace);
    const int rgb=destination==AV_PIX_FMT_BGRA;
    if(rgb && (frame->color_trc==AVCOL_TRC_SMPTE2084 || frame->color_trc==AVCOL_TRC_ARIB_STD_B67 ||
       frame->color_primaries==AVCOL_PRI_BT2020 || frame->color_primaries==AVCOL_PRI_SMPTE431 ||
       frame->color_primaries==AVCOL_PRI_SMPTE432))return MINE_READER_UNSUPPORTED;
    int full=frame->color_range==AVCOL_RANGE_JPEG || frame->format==AV_PIX_FMT_YUVJ420P;
    if(sws_setColorspaceDetails(reader.scaler,coefficients,full,coefficients,rgb,0,1<<16,1<<16)<0)
        return MINE_READER_UNSUPPORTED;
    return sws_scale(reader.scaler,frame->data,frame->linesize,0,frame->height,output,strides)==static_cast<int>(height)?
        MINE_READER_OK:MINE_READER_IO;
}

int32_t copy(void *opaque, const mine_reader_plane planes[3]) {
    auto &reader = *static_cast<Reader *>(opaque);
    if (!reader.ready) return MINE_READER_INVALID;
    AVFrame *frame = reader.frame;
    for (unsigned p = 0; p < 3; ++p) {
        uint64_t width = p ? (frame->width + 1) / 2 : frame->width;
        uint64_t height = p ? (frame->height + 1) / 2 : frame->height;
        if (!fitsPlane(planes[p],width,height)) return MINE_READER_INVALID;
    }
    if(reader.codec->codec_id==AV_CODEC_ID_PRORES)
        return scaleFrame(reader,AV_PIX_FMT_YUV420P,frame->width,frame->height,planes,3);
    bool full = frame->color_range == AVCOL_RANGE_JPEG || frame->format == AV_PIX_FMT_YUVJ420P;
    for (unsigned p = 0; p < 3; ++p) {
        size_t width = p ? (frame->width + 1) / 2 : frame->width;
        size_t height = p ? (frame->height + 1) / 2 : frame->height;
        bool interleaved = p && frame->format == AV_PIX_FMT_NV12;
        unsigned sourcePlane = interleaved ? 1 : p;
        for (size_t y = 0; y < height; ++y) {
            auto *out = static_cast<uint8_t *>(planes[p].data) + y * planes[p].stride;
            const uint8_t *in = frame->data[sourcePlane] + static_cast<ptrdiff_t>(y) * frame->linesize[sourcePlane];
            if (!full && !interleaved) {
                std::memcpy(out, in, width);
                continue;
            }
            for (size_t x = 0; x < width; ++x) {
                int value = in[interleaved ? x * 2 + p - 1 : x];
                if (full) value = p ? 16 + (value * 224 + 127) / 255 : 16 + (value * 219 + 127) / 255;
                out[x] = static_cast<uint8_t>(value);
            }
        }
    }
    return MINE_READER_OK;
}

int32_t copy422(AVFrame *frame,const mine_reader_plane *planes) {
    const size_t width=frame->width,height=frame->height,chroma=(width+1)/2;
    if(frame->format!=AV_PIX_FMT_YUV422P10LE || frame->color_range==AVCOL_RANGE_JPEG)
        return MINE_READER_UNSUPPORTED;
    if(!fitsPlane(planes[0],2*width,height) || !fitsPlane(planes[1],4*chroma,height))
        return MINE_READER_INVALID;
    for(size_t row=0;row<height;++row) {
        const uint8_t *y=frame->data[0]+static_cast<ptrdiff_t>(row)*frame->linesize[0];
        const uint8_t *u=frame->data[1]+static_cast<ptrdiff_t>(row)*frame->linesize[1];
        const uint8_t *v=frame->data[2]+static_cast<ptrdiff_t>(row)*frame->linesize[2];
        auto *luma=static_cast<uint8_t *>(planes[0].data)+row*planes[0].stride;
        auto *uv=static_cast<uint8_t *>(planes[1].data)+row*planes[1].stride;
        for(size_t x=0;x<width;++x) AV_WL16(luma+2*x,AV_RL16(y+2*x)<<6);
        for(size_t x=0;x<chroma;++x) {
            AV_WL16(uv+4*x,AV_RL16(u+2*x)<<6);
            AV_WL16(uv+4*x+2,AV_RL16(v+2*x)<<6);
        }
    }
    return MINE_READER_OK;
}

int32_t copyNV12(Reader &reader,const mine_reader_plane *planes) {
    const AVFrame *frame=reader.frame;
    const size_t width=frame->width,height=frame->height,cw=(width+1)/2,ch=(height+1)/2;
    if(!fitsPlane(planes[0],width,height) || !fitsPlane(planes[1],2*cw,ch))return MINE_READER_INVALID;
    if(reader.codec->codec_id==AV_CODEC_ID_PRORES)
        return scaleFrame(reader,AV_PIX_FMT_NV12,width,height,planes,2);
    const bool full=frame->color_range==AVCOL_RANGE_JPEG || frame->format==AV_PIX_FMT_YUVJ420P;
    const bool interleaved=frame->format==AV_PIX_FMT_NV12;
    for(size_t row=0;row<height;++row) {
        auto *output=static_cast<uint8_t *>(planes[0].data)+row*planes[0].stride;
        const uint8_t *input=frame->data[0]+static_cast<ptrdiff_t>(row)*frame->linesize[0];
        if(!full)std::memcpy(output,input,width);
        else for(size_t x=0;x<width;++x)output[x]=16+(input[x]*219+127)/255;
    }
    for(size_t row=0;row<ch;++row) {
        auto *output=static_cast<uint8_t *>(planes[1].data)+row*planes[1].stride;
        const uint8_t *u=frame->data[1]+static_cast<ptrdiff_t>(row)*frame->linesize[1];
        if(interleaved) {
            if(!full)std::memcpy(output,u,2*cw);
            else for(size_t x=0;x<2*cw;++x)output[x]=16+(u[x]*224+127)/255;
            continue;
        }
        const uint8_t *v=frame->data[2]+static_cast<ptrdiff_t>(row)*frame->linesize[2];
        for(size_t x=0;x<cw;++x) {
            output[2*x]=full?16+(u[x]*224+127)/255:u[x];
            output[2*x+1]=full?16+(v[x]*224+127)/255:v[x];
        }
    }
    return MINE_READER_OK;
}

int32_t copyImage(void *opaque,uint32_t format,const mine_reader_plane planes[3]) {
    if(!opaque || !planes)return MINE_READER_INVALID;
    auto &reader=*static_cast<Reader *>(opaque);
    if(!reader.ready)return MINE_READER_INVALID;
    auto *frame=reader.frame;
    const uint32_t width=frame->width,height=frame->height;
    if(reader.packedFormat) {
        if(format!=reader.packedFormat)return MINE_READER_INVALID;
        const auto &plane=planes[0];
        const auto status=copyProResPacked(*frame,reader.codec->bits_per_raw_sample,format,
                                            plane.data,plane.stride,plane.capacity);
        if(status==ProResPackStatus::ok)return MINE_READER_OK;
        return status==ProResPackStatus::invalid?MINE_READER_INVALID:MINE_READER_UNSUPPORTED;
    }
    if(format==MINE_VIDEO_P210_VIDEO_RANGE)return copy422(frame,planes);
    if(format==MINE_VIDEO_NV12_VIDEO_RANGE)return copyNV12(reader,planes);
    if(format!=sampleTag('B','G','R','A'))return MINE_READER_UNSUPPORTED;
    if(static_cast<uint64_t>(width)*height>32*1024*1024)return MINE_READER_UNSUPPORTED;
    if(!fitsPlane(planes[0],4*width,height))return MINE_READER_INVALID;
    return scaleFrame(reader,AV_PIX_FMT_BGRA,width,height,planes,1);
}

int32_t bitmap(void *opaque,uint32_t maximumWidth,uint32_t maximumHeight,mine_reader_bitmap *output) {
    if(!opaque || !output)return MINE_READER_INVALID;
    *output={};auto &reader=*static_cast<Reader *>(opaque);
    if(!reader.ready)return MINE_READER_INVALID;
    AVFrame *frame=reader.frame;
    if(frame->width<=0 || frame->height<=0 || frame->width>16384 || frame->height>16384)return MINE_READER_UNSUPPORTED;
    uint32_t width=frame->width,height=frame->height;
    double scale=1.;
    if(maximumWidth && width>maximumWidth)scale=std::min(scale,maximumWidth/(double)width);
    if(maximumHeight && height>maximumHeight)scale=std::min(scale,maximumHeight/(double)height);
    width=std::max(1u,static_cast<uint32_t>(width*scale));height=std::max(1u,static_cast<uint32_t>(height*scale));
    if(static_cast<uint64_t>(width)*height>32*1024*1024)return MINE_READER_UNSUPPORTED;
    size_t length=static_cast<size_t>(width)*height*4;
    auto *pixels=static_cast<uint32_t *>(guest_malloc(length+AV_INPUT_BUFFER_PADDING_SIZE));
    if(!pixels)return MINE_READER_MEMORY;
    mine_reader_plane plane{pixels,width*4,length};
    int32_t status=scaleFrame(reader,AV_PIX_FMT_BGRA,width,height,&plane,1);
    if(status){guest_free(pixels);return status;}
    *output={pixels,width,height};return MINE_READER_OK;
}

int32_t imageAt(int32_t fd,int32_t stream,const mine_reader_image_request *request,mine_reader_bitmap *output,mine_reader_time *actual) {
    if(!request || !output || !actual)return MINE_READER_INVALID;
    *output={};*actual={};
    auto valid=[](mine_reader_time t){return t.valid && t.scale>0 && t.value>=0;};
    if(!valid(request->time) || (request->before.valid && !valid(request->before)) ||
       (request->after.valid && !valid(request->after)))return MINE_READER_INVALID;
    Reader reader;int32_t status=reader.open(fd,stream);if(status)return status;
    auto base=reader.stream->time_base;
    int64_t target=av_rescale_q_rnd(request->time.value,{1,request->time.scale},base,static_cast<AVRounding>(AV_ROUND_DOWN|AV_ROUND_PASS_MINMAX));
    if(avformat_seek_file(reader.input.format,stream,INT64_MIN,target,target,AVSEEK_FLAG_BACKWARD)<0)return MINE_READER_IO;
    avcodec_flush_buffers(reader.codec);
    AVFrame *previous=av_frame_alloc();if(!previous)return MINE_READER_MEMORY;
    bool havePrevious=false,chosen=false;long double previousDistance=0;
    long double requested=request->time.value/(long double)request->time.scale;
    for(;;) {
        status=reader.decode();
        if(status==MINE_READER_END)break;
        if(status!=MINE_READER_OK){av_frame_free(&previous);return status;}
        int64_t pts=reader.frame->best_effort_timestamp;
        if(pts==AV_NOPTS_VALUE){av_frame_free(&previous);return MINE_READER_UNSUPPORTED;}
        int comparison=av_compare_ts(pts,base,request->time.value,{1,request->time.scale});
        long double difference=comparison==0?0:pts*(long double)base.num/base.den-requested;
        if(comparison<0) {
            if(!request->before.valid || -difference<=request->before.value/(long double)request->before.scale) {
                av_frame_unref(previous);
                if(av_frame_ref(previous,reader.frame)<0){av_frame_free(&previous);return MINE_READER_MEMORY;}
                havePrevious=true;previousDistance=-difference;
            }
            continue;
        }
        bool currentAllowed=!request->after.valid || difference<=request->after.value/(long double)request->after.scale;
        if(havePrevious && (!currentAllowed || previousDistance<difference)) {
            av_frame_unref(reader.frame);av_frame_move_ref(reader.frame,previous);chosen=true;
        }else if(currentAllowed)chosen=true;
        break;
    }
    if(!chosen && status==MINE_READER_END && havePrevious){av_frame_move_ref(reader.frame,previous);chosen=true;}
    av_frame_free(&previous);if(!chosen)return MINE_READER_END;
    reader.ready=true;
    *actual=mediaTime(reader.frame->best_effort_timestamp,base);
    int a=1,b=0,c=0,d=1;
    if(request->preferred_transform) {
        const AVPacketSideData *side=av_packet_side_data_get(reader.stream->codecpar->coded_side_data,
            reader.stream->codecpar->nb_coded_side_data,AV_PKT_DATA_DISPLAYMATRIX);
        if(side && side->size>=9*sizeof(int32_t)) {
            const auto *matrix=reinterpret_cast<const int32_t *>(side->data);
            auto unit=[](int32_t n){return n==-65536 || n==0 || n==65536;};
            if(!unit(matrix[0]) || !unit(matrix[1]) || !unit(matrix[3]) || !unit(matrix[4]) ||
               matrix[2] || matrix[5] || matrix[8]!=(1<<30))return MINE_READER_UNSUPPORTED;
            a=matrix[0]/65536;b=matrix[1]/65536;c=matrix[3]/65536;d=matrix[4]/65536;
            if(std::abs(a)+std::abs(b)!=1 || std::abs(c)+std::abs(d)!=1 || std::abs(a*d-b*c)!=1)return MINE_READER_UNSUPPORTED;
        }
    }
    status=bitmap(&reader,a?request->maximum_width:request->maximum_height,
        a?request->maximum_height:request->maximum_width,output);
    if(status || (a==1 && b==0 && c==0 && d==1))return status;
    uint32_t width=output->width,height=output->height;
    uint32_t orientedWidth=a?width:height,orientedHeight=b?width:height;
    auto *pixels=static_cast<uint32_t *>(guest_malloc(static_cast<size_t>(width)*height*4));
    if(!pixels){guest_free(output->pixels);*output={};return MINE_READER_MEMORY;}
    for(uint32_t y=0;y<height;++y)for(uint32_t x=0;x<width;++x) {
        int tx=a*static_cast<int>(x)+c*static_cast<int>(y)+(a<0?width-1:0)+(c<0?height-1:0);
        int ty=b*static_cast<int>(x)+d*static_cast<int>(y)+(b<0?width-1:0)+(d<0?height-1:0);
        pixels[static_cast<size_t>(ty)*orientedWidth+tx]=output->pixels[static_cast<size_t>(y)*width+x];
    }
    guest_free(output->pixels);*output={pixels,orientedWidth,orientedHeight};return MINE_READER_OK;
}

void close(void *reader) { delete static_cast<Reader *>(reader); }

struct AudioReader {
    FileInput input;
    AVCodecContext *codec=nullptr;
    AVStream *stream=nullptr;
    AVFrame *frame=nullptr;
    AVPacket *packet=nullptr;
    SwrContext *converter=nullptr;
    AVChannelLayout outputLayout{};
    uint32_t rate=0,channels=0;
    int index=-1;
    bool draining=false,decoderEnd=false,positioned=false;
    int64_t position=0,begin=0,end=INT64_MAX;
    std::vector<float> output;
    ~AudioReader(){swr_free(&converter);av_channel_layout_uninit(&outputLayout);avcodec_free_context(&codec);av_frame_free(&frame);av_packet_free(&packet);}
    int32_t open(int fd,int streamIndex,uint32_t sampleRate,uint32_t channelCount,mine_reader_audio_info *info) {
        if(!info || sampleRate>768000 || channelCount>32)return MINE_READER_INVALID;
        int32_t status=input.open(fd);if(status)return status;
        if(streamIndex==-1)streamIndex=av_find_best_stream(input.format,AVMEDIA_TYPE_AUDIO,-1,-1,nullptr,0);
        if(streamIndex<0 || static_cast<unsigned>(streamIndex)>=input.format->nb_streams)return MINE_READER_INVALID;
        stream=input.format->streams[streamIndex];index=streamIndex;
        if(stream->codecpar->codec_type!=AVMEDIA_TYPE_AUDIO)return MINE_READER_UNSUPPORTED;
        const AVCodec *implementation=avcodec_find_decoder(stream->codecpar->codec_id);if(!implementation)return MINE_READER_UNSUPPORTED;
        codec=avcodec_alloc_context3(implementation);if(!codec)return MINE_READER_MEMORY;
        if(avcodec_parameters_to_context(codec,stream->codecpar)<0)return MINE_READER_MEMORY;
        codec->pkt_timebase=stream->time_base;codec->thread_count=1;
        if(avcodec_open2(codec,implementation,nullptr)<0 || codec->sample_rate<=0 || codec->ch_layout.nb_channels<1 || codec->ch_layout.nb_channels>32)return MINE_READER_UNSUPPORTED;
        rate=sampleRate?sampleRate:codec->sample_rate;channels=channelCount?channelCount:codec->ch_layout.nb_channels;
        av_channel_layout_default(&outputLayout,channels);
        if(swr_alloc_set_opts2(&converter,&outputLayout,AV_SAMPLE_FMT_FLT,rate,&codec->ch_layout,codec->sample_fmt,codec->sample_rate,0,nullptr)<0 ||
           swr_init(converter)<0)return MINE_READER_UNSUPPORTED;
        frame=av_frame_alloc();packet=av_packet_alloc();if(!frame || !packet)return MINE_READER_MEMORY;
        *info={rate,channels,{}};
        for(uint32_t i=0;i<channels;++i) {
            auto position=av_channel_layout_channel_from_index(&outputLayout,i);
            // These standard Core Audio labels and FFmpeg/WAVE speaker slots
            // agree for the first eighteen named positions. Unknown/discrete
            // layouts need an explicit mapping instead of fabricated metadata.
            if(position<AV_CHAN_FRONT_LEFT || position>AV_CHAN_TOP_BACK_RIGHT)return MINE_READER_UNSUPPORTED;
            info->channel_labels[i]=static_cast<uint32_t>(position)+1;
        }
        return MINE_READER_OK;
    }
    int32_t range(int64_t first,int64_t last) {
        if(first<0 || last<first)return MINE_READER_INVALID;
        int64_t filter=32;av_opt_get_int(converter,"filter_size",0,&filter);
        int64_t preroll=std::max<int64_t>({codec->initial_padding,codec->seek_preroll,static_cast<int64_t>(codec->frame_size)*2})+std::max<int64_t>(0,filter)*4;
        int64_t inputSample=av_rescale_q_rnd(first,{1,static_cast<int>(rate)},{1,codec->sample_rate},static_cast<AVRounding>(AV_ROUND_DOWN|AV_ROUND_PASS_MINMAX));
        inputSample=std::max<int64_t>(0,inputSample-preroll);
        int64_t target=av_rescale_q_rnd(inputSample,{1,codec->sample_rate},stream->time_base,static_cast<AVRounding>(AV_ROUND_DOWN|AV_ROUND_PASS_MINMAX));
        if(avformat_seek_file(input.format,index,INT64_MIN,target,target,AVSEEK_FLAG_BACKWARD)<0)return MINE_READER_IO;
        avcodec_flush_buffers(codec);swr_close(converter);if(swr_init(converter)<0)return MINE_READER_IO;
        av_frame_unref(frame);av_packet_unref(packet);draining=decoderEnd=positioned=false;
        begin=first;end=last;position=first;output.clear();return MINE_READER_OK;
    }
    int32_t positionAt(int64_t pts) {
        int64_t sample=av_rescale_q(pts,stream->time_base,{1,codec->sample_rate});
        int64_t period=codec->sample_rate/av_gcd(codec->sample_rate,rate);
        int prefix=static_cast<int>((sample%period+period)%period);
        position=av_rescale_q(sample-prefix,{1,codec->sample_rate},{1,static_cast<int>(rate)});
        // Restart on the global rational sample grid after seeking. The silent
        // phase prefix is outside the decoded preroll window returned to clients.
        if(prefix) {
            AVFrame *silence=av_frame_alloc();if(!silence)return MINE_READER_MEMORY;
            silence->format=codec->sample_fmt;silence->nb_samples=prefix;silence->sample_rate=codec->sample_rate;
            if(av_channel_layout_copy(&silence->ch_layout,&codec->ch_layout)<0 || av_frame_get_buffer(silence,0)<0){av_frame_free(&silence);return MINE_READER_MEMORY;}
            av_samples_set_silence(silence->extended_data,0,prefix,codec->ch_layout.nb_channels,codec->sample_fmt);
            int capacity=swr_get_out_samples(converter,prefix);if(capacity<0){av_frame_free(&silence);return MINE_READER_IO;}
            output.resize(static_cast<size_t>(capacity)*channels);uint8_t *bytes=reinterpret_cast<uint8_t *>(output.data());
            int count=swr_convert(converter,&bytes,capacity,const_cast<const uint8_t **>(silence->extended_data),prefix);av_frame_free(&silence);
            if(count<0)return MINE_READER_IO;position+=count;
        }
        positioned=true;return MINE_READER_OK;
    }
    int decode() {
        av_frame_unref(frame);
        for(;;) {
            int result=avcodec_receive_frame(codec,frame);
            if(result==0)return MINE_READER_OK;
            if(result==AVERROR_EOF)return MINE_READER_END;
            if(result!=AVERROR(EAGAIN) || draining)return MINE_READER_IO;
            do {av_packet_unref(packet);result=av_read_frame(input.format,packet);}while(result>=0 && packet->stream_index!=index);
            if(result==AVERROR_EOF){if(avcodec_send_packet(codec,nullptr)<0)return MINE_READER_IO;draining=true;}
            else if(result<0 || avcodec_send_packet(codec,packet)<0)return MINE_READER_IO;
        }
    }
    int32_t next(mine_reader_audio_frame *out) {
        if(!out)return MINE_READER_INVALID;
        *out={};
        if(begin==end || (positioned && position>=end))return MINE_READER_END;
        for(;;) {
            int samples=0,inputFrames=0;
            if(!decoderEnd) {
                int32_t status=decode();if(status==MINE_READER_END)decoderEnd=true;else if(status)return status;
                if(!decoderEnd) {
                    if(frame->sample_rate!=codec->sample_rate || frame->format!=codec->sample_fmt ||
                       av_channel_layout_compare(&frame->ch_layout,&codec->ch_layout)!=0 || frame->nb_samples<1 || frame->nb_samples>1048576)return MINE_READER_UNSUPPORTED;
                    if(!positioned) {
                        int64_t pts=frame->best_effort_timestamp;if(pts==AV_NOPTS_VALUE)pts=frame->pts;
                        if(pts==AV_NOPTS_VALUE){if(begin>0)return MINE_READER_UNSUPPORTED;pts=stream->start_time==AV_NOPTS_VALUE?0:stream->start_time;}
                        int32_t status=positionAt(pts);if(status)return status;
                    }
                    inputFrames=frame->nb_samples;
                    // Match the existing sound-file decoder: padded AAC tail
                    // samples outside the packet's duration are not media.
                    if(frame->duration>0) {
                        int64_t valid=av_rescale_q(frame->duration,codec->pkt_timebase,{1,codec->sample_rate});
                        if(valid>=0 && valid<inputFrames)inputFrames=static_cast<int>(valid);
                    }
                    samples=swr_get_out_samples(converter,inputFrames);
                }
            }
            if(decoderEnd)samples=swr_get_out_samples(converter,0);
            if(samples<0 || samples>2097152)return MINE_READER_UNSUPPORTED;
            output.resize(static_cast<size_t>(samples)*channels);
            uint8_t *destination=reinterpret_cast<uint8_t *>(output.data());
            int produced=swr_convert(converter,&destination,samples,decoderEnd?nullptr:const_cast<const uint8_t **>(frame->extended_data),decoderEnd?0:inputFrames);
            if(produced<0)return MINE_READER_IO;
            if(!produced){if(decoderEnd)return MINE_READER_END;continue;}
            if(position>INT64_MAX-produced)return MINE_READER_INVALID;
            int64_t first=position;position+=produced;
            if(position<=begin)continue;
            if(first>=end)return MINE_READER_END;
            int64_t offset=std::max<int64_t>(0,begin-first),last=std::min<int64_t>(produced,end-first);
            if(last<=offset)continue;
            *out={output.data()+static_cast<size_t>(offset)*channels,first+offset,static_cast<uint32_t>(last-offset),channels,rate,0};
            return MINE_READER_OK;
        }
    }
};
int32_t audioOpen(int32_t fd,int32_t stream,uint32_t rate,uint32_t channels,void **owner,mine_reader_audio_info *info) {
    if(!owner || !info)return MINE_READER_INVALID;
    *owner=nullptr;*info={};
    try {auto reader=std::make_unique<AudioReader>();int32_t status=reader->open(fd,stream,rate,channels,info);if(status)return status;*owner=reader.release();return MINE_READER_OK;}
    catch(const std::bad_alloc &){return MINE_READER_MEMORY;}
}
int32_t audioRange(void *owner,int64_t begin,int64_t end){return owner?static_cast<AudioReader *>(owner)->range(begin,end):MINE_READER_INVALID;}
int32_t audioNext(void *owner,mine_reader_audio_frame *frame) {
    if(!owner || !frame)return MINE_READER_INVALID;
    try{return static_cast<AudioReader *>(owner)->next(frame);}catch(const std::bad_alloc &){return MINE_READER_MEMORY;}
}
void audioClose(void *owner){delete static_cast<AudioReader *>(owner);}

struct TextReader {
    FileInput input;
    AVPacket *packet=nullptr;
    AVStream *stream=nullptr;
    int index=-1;
    uint32_t format=0;

    ~TextReader() { av_packet_free(&packet); }

    int32_t open(int fd,int requested) {
        int32_t status=input.open(fd);
        if (status) return status;
        if (requested<0 || static_cast<unsigned>(requested)>=input.format->nb_streams)
            return MINE_READER_INVALID;
        index=requested;
        stream=input.format->streams[index];
        if (stream->codecpar->codec_type!=AVMEDIA_TYPE_SUBTITLE) return MINE_READER_UNSUPPORTED;
        if (stream->codecpar->codec_id==AV_CODEC_ID_MOV_TEXT) {
            constexpr uint32_t timedText=0x74783367;
            constexpr uint32_t quickTimeText=0x74657874;
            format=stream->codecpar->codec_tag==MKTAG('t','e','x','t') ? quickTimeText : timedText;
        } else {
            return MINE_READER_UNSUPPORTED;
        }
        packet=av_packet_alloc();
        return packet ? MINE_READER_OK : MINE_READER_MEMORY;
    }

    int32_t next(mine_reader_text_packet &out) {
        out={};
        for (;;) {
            av_packet_unref(packet);
            int status=av_read_frame(input.format,packet);
            if (status==AVERROR_EOF)return MINE_READER_END;
            if (status<0)return MINE_READER_IO;
            if (packet->stream_index!=index)continue;
            auto start=mediaTime(packet->pts,stream->time_base);
            auto duration=mediaTime(packet->duration,stream->time_base);
            if (!start.valid || !duration.valid || duration.value<0 || packet->size<2)
                return MINE_READER_INVALID;
            out={packet->data,static_cast<uint32_t>(packet->size),format,start,duration};
            return MINE_READER_OK;
        }
    }
};

int32_t textOpen(int32_t fd,int32_t stream,void **owner) {
    if (!owner)return MINE_READER_INVALID;
    *owner=nullptr;
    auto reader=std::unique_ptr<TextReader>(new (std::nothrow) TextReader);
    if (!reader)return MINE_READER_MEMORY;
    int32_t status=reader->open(fd,stream);
    if (!status)*owner=reader.release();
    return status;
}
int32_t textNext(void *owner,mine_reader_text_packet *packet) {
    return owner && packet ? static_cast<TextReader *>(owner)->next(*packet) : MINE_READER_INVALID;
}
void textClose(void *owner) {
    delete static_cast<TextReader *>(owner);
}
} // namespace

uintptr_t asset_reader_symbol(const std::string &name) {
    if (name == "_mine_host_asset_reader_probe") return reinterpret_cast<uintptr_t>(&probe);
    if (name == "_mine_host_asset_reader_metadata") return reinterpret_cast<uintptr_t>(&metadata);
    if (name == "_mine_host_asset_reader_tags") return reinterpret_cast<uintptr_t>(&tags);
    if (name == "_mine_host_asset_reader_h264_open") return reinterpret_cast<uintptr_t>(&openH264);
    if (name == "_mine_host_asset_reader_video_open") return reinterpret_cast<uintptr_t>(&openVideoABI);
    if (name == "_mine_host_asset_reader_video_open_with_hdr") return reinterpret_cast<uintptr_t>(&openVideoWithHDR);
    if (name == "_mine_host_asset_reader_h264_seek" || name == "_mine_host_asset_reader_video_seek")
        return reinterpret_cast<uintptr_t>(&seekVideo);
    if (name == "_mine_host_asset_reader_h264_next" || name == "_mine_host_asset_reader_video_next")
        return reinterpret_cast<uintptr_t>(&nextVideo);
    if (name == "_mine_host_asset_reader_h264_close" || name == "_mine_host_asset_reader_video_close")
        return reinterpret_cast<uintptr_t>(&closeVideo);
    if (name == "_mine_host_asset_reader_track_format") return reinterpret_cast<uintptr_t>(&trackFormat);
    if (name == "_mine_host_asset_reader_track_format_with_hdr") return reinterpret_cast<uintptr_t>(&trackFormatWithHDR);
    if (name == "_mine_host_asset_reader_sample_table") return reinterpret_cast<uintptr_t>(&sampleTable);
    if (name == "_mine_host_asset_reader_sample_table_with_hdr") return reinterpret_cast<uintptr_t>(&sampleTableWithHDR);
    if (name == "_mine_host_asset_reader_open") return reinterpret_cast<uintptr_t>(&open);
    if (name == "_mine_host_asset_reader_open_packed_prores") return reinterpret_cast<uintptr_t>(&openPackedProRes);
    if (name == "_mine_host_asset_reader_ranges") return reinterpret_cast<uintptr_t>(&setRanges);
    if (name == "_mine_host_asset_reader_next") return reinterpret_cast<uintptr_t>(&next);
    if (name == "_mine_host_asset_reader_copy") return reinterpret_cast<uintptr_t>(&copy);
    if (name == "_mine_host_asset_reader_copy_image") return reinterpret_cast<uintptr_t>(&copyImage);
    if (name == "_mine_host_asset_reader_bitmap") return reinterpret_cast<uintptr_t>(&bitmap);
    if (name == "_mine_host_asset_reader_image_at") return reinterpret_cast<uintptr_t>(&imageAt);
    if (name == "_mine_host_asset_reader_close") return reinterpret_cast<uintptr_t>(&close);
    if (name == "_mine_host_asset_reader_audio_open") return reinterpret_cast<uintptr_t>(&audioOpen);
    if (name == "_mine_host_asset_reader_audio_range") return reinterpret_cast<uintptr_t>(&audioRange);
    if (name == "_mine_host_asset_reader_audio_next") return reinterpret_cast<uintptr_t>(&audioNext);
    if (name == "_mine_host_asset_reader_audio_close") return reinterpret_cast<uintptr_t>(&audioClose);
    if (name == "_mine_host_asset_reader_text_open") return reinterpret_cast<uintptr_t>(&textOpen);
    if (name == "_mine_host_asset_reader_text_next") return reinterpret_cast<uintptr_t>(&textNext);
    if (name == "_mine_host_asset_reader_text_close") return reinterpret_cast<uintptr_t>(&textClose);
    return 0;
}
} // namespace mine
