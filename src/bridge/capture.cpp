// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/capture_abi.h"
#include "capture_pixels.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <thread>
#include <pulse/pulseaudio.h>
#include <cerrno>
#include <climits>
#include <cstring>
#include <cstdio>
#include <ctime>
#include <fcntl.h>
#include <filesystem>
#include <fstream>
#include <linux/videodev2.h>
#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <poll.h>
#include <set>
#include <string>
#include <sys/ioctl.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <unistd.h>
#include <vector>

namespace mine {
uintptr_t screen_capture_symbol(const std::string &name);
namespace {
struct Device {
    std::string id, name;
};
static_assert(sizeof(mine_capture_video_format) == 52);
constexpr int64_t NanosecondsPerSecond = 1000000000;
int64_t clockNanoseconds(clockid_t clock) {
    timespec time{};
    if (clock_gettime(clock, &time) || time.tv_sec < 0 ||
        time.tv_sec > (INT64_MAX - time.tv_nsec) / NanosecondsPerSecond) return 0;
    return int64_t(time.tv_sec) * NanosecondsPerSecond + time.tv_nsec;
}
uint64_t frameNanoseconds(uint64_t frames, uint32_t rate) {
    return (frames / rate) * NanosecondsPerSecond + (frames % rate) * NanosecondsPerSecond / rate;
}
int statusForErrno(int error) {
    if (error == EACCES || error == EPERM) return MINE_CAPTURE_PERMISSION;
    if (error == ENODEV || error == ENXIO || error == ENOENT) return MINE_CAPTURE_DISCONNECTED;
    if (error == EBUSY || error == EAGAIN) return MINE_CAPTURE_BUSY;
    if (error == EINVAL) return MINE_CAPTURE_INVALID;
    if (error == ENOTTY || error == ENOTSUP) return MINE_CAPTURE_UNSUPPORTED;
    if (error == ENOMEM) return MINE_CAPTURE_MEMORY;
    return MINE_CAPTURE_IO;
}
int query(int fd, unsigned long request, void *data) {
    int result;
    do { result = ioctl(fd, request, data); } while (result < 0 && errno == EINTR);
    return result;
}
bool videoNode(const char *path) {
    if (!path || std::strncmp(path, "/dev/video", 10)) return false;
    const char *p = path + 10;
    if (!*p) return false;
    for (; *p; ++p) if (*p < '0' || *p > '9') return false;
    return true;
}
constexpr uint32_t ostype(char a, char b, char c, char d) {
    return (uint32_t(a) << 24) | (uint32_t(b) << 16) | (uint32_t(c) << 8) | uint32_t(d);
}
uint32_t pixelFormat(uint32_t native, uint32_t quantization, uint32_t colorspace) {
    bool full = quantization == V4L2_QUANTIZATION_FULL_RANGE ||
        (quantization == V4L2_QUANTIZATION_DEFAULT && colorspace == V4L2_COLORSPACE_JPEG);
    switch (native) {
    case V4L2_PIX_FMT_NV12: case V4L2_PIX_FMT_NV12M:
        return full ? ostype('4','2','0','f') : ostype('4','2','0','v');
    case V4L2_PIX_FMT_YUV420: case V4L2_PIX_FMT_YUV420M: return ostype('y','4','2','0');
    case V4L2_PIX_FMT_YUYV: return ostype('y','u','v','s');
    case V4L2_PIX_FMT_UYVY: return ostype('2','v','u','y');
    case V4L2_PIX_FMT_MJPEG: case V4L2_PIX_FMT_JPEG: return ostype('j','p','e','g');
    case V4L2_PIX_FMT_H264: return ostype('a','v','c','1');
    case V4L2_PIX_FMT_HEVC: return ostype('h','v','c','1');
    case V4L2_PIX_FMT_ABGR32: return ostype('B','G','R','A');
    default:
        // Preserve the native four-character identity when no public mapping exists.
        return ((native & 0xff) << 24) | ((native & 0xff00) << 8) |
            ((native >> 8) & 0xff00) | (native >> 24);
    }
}
struct Video {
    int fd = -1;
    v4l2_buf_type type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    uint32_t capabilities = 0;
    std::string identifier;
    bool configuration = false;
    ~Video() { if (fd >= 0) close(fd); }
};
std::mutex configurationMutex;
std::set<std::string> configuredNodes;
int openVideo(const char *identifier, bool write, std::unique_ptr<Video> &out) {
    if (!videoNode(identifier)) return MINE_CAPTURE_INVALID;
    auto device = std::make_unique<Video>();
    device->identifier = identifier;
    device->fd = open(identifier, (write ? O_RDWR : O_RDONLY) | O_NONBLOCK | O_CLOEXEC);
    if (device->fd < 0) return statusForErrno(errno);
    v4l2_capability caps{};
    if (query(device->fd, VIDIOC_QUERYCAP, &caps)) return statusForErrno(errno);
    const uint32_t flags = caps.capabilities & V4L2_CAP_DEVICE_CAPS ? caps.device_caps : caps.capabilities;
    device->capabilities = flags;
    if (flags & V4L2_CAP_VIDEO_CAPTURE) device->type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    else if (flags & V4L2_CAP_VIDEO_CAPTURE_MPLANE) device->type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
    else return MINE_CAPTURE_UNSUPPORTED;
    out = std::move(device);
    return MINE_CAPTURE_OK;
}
int current(Video &device, mine_capture_video_format &out, uint32_t *stride = nullptr) {
    v4l2_format format{}; format.type = device.type;
    if (query(device.fd, VIDIOC_G_FMT, &format)) return statusForErrno(errno);
    out = {};
    if (device.type == V4L2_BUF_TYPE_VIDEO_CAPTURE) {
        auto &p = format.fmt.pix;
        out.native_format=p.pixelformat; out.width=p.width; out.height=p.height;
        out.field=p.field; out.colorspace=p.colorspace; out.ycbcr_encoding=p.ycbcr_enc;
        out.quantization=p.quantization; out.transfer_function=p.xfer_func;
        if (stride) *stride = p.bytesperline;
    } else {
        auto &p = format.fmt.pix_mp;
        out.native_format=p.pixelformat; out.width=p.width; out.height=p.height;
        out.field=p.field; out.colorspace=p.colorspace; out.ycbcr_encoding=p.ycbcr_enc;
        out.quantization=p.quantization; out.transfer_function=p.xfer_func;
        if (stride) *stride = p.plane_fmt[0].bytesperline;
    }
    if (!out.width || !out.height || out.width > INT_MAX || out.height > INT_MAX)
        return MINE_CAPTURE_INVALID;
    out.pixel_format=pixelFormat(out.native_format,out.quantization,out.colorspace);
    v4l2_streamparm parameters{};parameters.type=device.type;
    if (!query(device.fd,VIDIOC_G_PARM,&parameters)) {
        auto period=parameters.parm.capture.timeperframe;
        out.min_duration_numerator=out.max_duration_numerator=period.numerator;
        out.min_duration_denominator=out.max_duration_denominator=period.denominator;
    }
    return MINE_CAPTURE_OK;
}
int videoCurrent(void *opaque,mine_capture_video_format *out) {
    return opaque && out ? current(*static_cast<Video *>(opaque),*out) : MINE_CAPTURE_INVALID;
}
int videoOpen(const char *identifier,void **opaque,mine_capture_video_format *out) {
    if (!opaque || !out) return MINE_CAPTURE_INVALID;
    *opaque=nullptr;*out={};
    try {
        std::unique_ptr<Video> device;
        int status=openVideo(identifier,false,device);
        if (!status) status=current(*device,*out);
        if (status) return status;
        *opaque=device.release();return MINE_CAPTURE_OK;
    } catch (const std::bad_alloc &) { return MINE_CAPTURE_MEMORY; }
}
void videoClose(void *opaque) {
    std::unique_ptr<Video> device(static_cast<Video *>(opaque));
    if (device && device->configuration) {
        std::lock_guard lock(configurationMutex);
        configuredNodes.erase(device->identifier);
    }
}
struct VideoStream {
    struct Mapping { void *data; size_t length; };
    std::unique_ptr<Video> video;
    mine_capture_video_format format{};
    std::vector<Mapping> buffers;
    uint32_t sourceStride = 0, rowBytes = 0;
    bool running = false;
    ~VideoStream() {
        if (running) query(video->fd, VIDIOC_STREAMOFF, &video->type);
        for (auto buffer : buffers) munmap(buffer.data, buffer.length);
    }
};
int streamFormat(VideoStream &stream) {
    Video &device = *stream.video;
    if (device.type != V4L2_BUF_TYPE_VIDEO_CAPTURE || !(device.capabilities & V4L2_CAP_STREAMING))
        return MINE_CAPTURE_UNSUPPORTED;
    int status = current(device, stream.format, &stream.sourceStride);
    if (status) return status;
    auto &p = stream.format;
    switch (p.native_format) {
    case V4L2_PIX_FMT_YUYV: case V4L2_PIX_FMT_UYVY:
        if ((p.width & 1) || p.width > UINT32_MAX / 2) return MINE_CAPTURE_UNSUPPORTED;
        p.pixel_format = ostype('2','v','u','y');
        stream.rowBytes = p.width * 2;
        break;
    case V4L2_PIX_FMT_ABGR32: case V4L2_PIX_FMT_XBGR32: case V4L2_PIX_FMT_BGR32:
        if (p.width > UINT32_MAX / 4) return MINE_CAPTURE_UNSUPPORTED;
        p.pixel_format = ostype('B','G','R','A');
        stream.rowBytes = p.width * 4;
        break;
    default:
        return MINE_CAPTURE_UNSUPPORTED;
    }
    if (stream.sourceStride < stream.rowBytes)
        return MINE_CAPTURE_UNSUPPORTED;
    return MINE_CAPTURE_OK;
}
int videoStreamProbe(const char *name, mine_capture_video_format *out) {
    if (!out) return MINE_CAPTURE_INVALID;
    *out = {};
    try {
        VideoStream stream;
        int status = openVideo(name, true, stream.video);
        if (!status) status = streamFormat(stream);
        if (!status) *out = stream.format;
        return status;
    } catch (const std::bad_alloc &) { return MINE_CAPTURE_MEMORY; }
}
int videoStreamStart(const char *name, void **out, mine_capture_video_format *format) {
    if (!out || !format) return MINE_CAPTURE_INVALID;
    *out = nullptr; *format = {};
    try {
        auto stream = std::make_unique<VideoStream>();
        int status = openVideo(name, true, stream->video);
        if (!status) status = streamFormat(*stream);
        if (status) return status;
        auto &video = *stream->video;
        v4l2_requestbuffers request{};
        request.count = 4; request.type = video.type; request.memory = V4L2_MEMORY_MMAP;
        if (query(video.fd, VIDIOC_REQBUFS, &request)) return statusForErrno(errno);
        if (!request.count) return MINE_CAPTURE_UNSUPPORTED;
        stream->buffers.reserve(request.count);
        for (unsigned index = 0; index < request.count; ++index) {
            v4l2_buffer buffer{};
            buffer.index = index; buffer.type = video.type; buffer.memory = request.memory;
            if (query(video.fd, VIDIOC_QUERYBUF, &buffer)) return statusForErrno(errno);
            void *data = mmap(nullptr, buffer.length, PROT_READ | PROT_WRITE, MAP_SHARED,
                              video.fd, buffer.m.offset);
            if (data == MAP_FAILED) return statusForErrno(errno);
            stream->buffers.push_back({data, buffer.length});
            if (query(video.fd, VIDIOC_QBUF, &buffer)) return statusForErrno(errno);
        }
        if (query(video.fd, VIDIOC_STREAMON, &video.type)) return statusForErrno(errno);
        stream->running = true;
        *format = stream->format;
        *out = stream.release();
        return MINE_CAPTURE_OK;
    } catch (const std::bad_alloc &) { return MINE_CAPTURE_MEMORY; }
}
bool videoStreamDestination(const VideoStream *stream, bool copyFrame, uint32_t stride, uint64_t capacity) {
    return stream && (!copyFrame || (stride>=stream->rowBytes &&
        capacity>=uint64_t(stride)*(stream->format.height-1)+stream->rowBytes));
}
int videoStreamWait(const VideoStream &stream) {
    pollfd ready{stream.video->fd, POLLIN, 0};
    int result = poll(&ready, 1, 100);
    if (!result || (result < 0 && errno == EINTR)) return MINE_CAPTURE_TIMEOUT;
    if (result < 0) return statusForErrno(errno);
    if (ready.revents & (POLLHUP | POLLNVAL)) return MINE_CAPTURE_DISCONNECTED;
    if (!(ready.revents & POLLIN)) return MINE_CAPTURE_IO;
    return MINE_CAPTURE_OK;
}
int64_t videoHostTimestamp(const v4l2_buffer &buffer) {
    const auto &timestamp=buffer.timestamp;
    if ((buffer.flags & V4L2_BUF_FLAG_TIMESTAMP_MASK) != V4L2_BUF_FLAG_TIMESTAMP_MONOTONIC ||
        timestamp.tv_sec < 0 || timestamp.tv_usec < 0 || timestamp.tv_usec >= 1000000 ||
        (!timestamp.tv_sec && !timestamp.tv_usec))
        return clockNanoseconds(CLOCK_MONOTONIC_RAW);
    // The driver uses MONOTONIC, while mach_absolute_time and CMClock use RAW.
    const auto before=clockNanoseconds(CLOCK_MONOTONIC);
    const auto raw=clockNanoseconds(CLOCK_MONOTONIC_RAW);
    const auto after=clockNanoseconds(CLOCK_MONOTONIC);
    if (!before || after<before || !raw || after-before>1000000) return raw;
    const auto mono=before+(after-before)/2;
    const int64_t nanos=timestamp.tv_usec*1000;
    if (timestamp.tv_sec>(INT64_MAX-nanos)/NanosecondsPerSecond) return raw;
    const int64_t stamp=int64_t(timestamp.tv_sec)*NanosecondsPerSecond+nanos, offset=raw-mono;
    if (offset>0 && stamp>INT64_MAX-offset) return raw;
    const int64_t normalized=stamp+offset;
    return normalized>0 ? normalized : raw;
}
int videoStreamReadImpl(void *owner, void *destination, uint32_t stride, uint64_t capacity, int64_t *pts,
                        bool wait) {
    auto *stream = static_cast<VideoStream *>(owner);
    if (!stream || !pts) return MINE_CAPTURE_INVALID;
    *pts=0;
    if (!videoStreamDestination(stream,destination!=nullptr,stride,capacity)) return MINE_CAPTURE_INVALID;
    if (wait) {
        int status=videoStreamWait(*stream);
        if (status) return status;
    }
    const uint32_t height=stream->format.height, rowBytes=stream->rowBytes;
    auto &video=*stream->video;
    v4l2_buffer buffer{}; buffer.type = video.type; buffer.memory = V4L2_MEMORY_MMAP;
    if (query(video.fd, VIDIOC_DQBUF, &buffer))
        return errno == EAGAIN ? MINE_CAPTURE_TIMEOUT : statusForErrno(errno);
    int status = MINE_CAPTURE_OK;
    uint64_t used = uint64_t(stream->sourceStride) * (height - 1) + rowBytes;
    if (buffer.index >= stream->buffers.size() || buffer.bytesused > stream->buffers[buffer.index].length)
        status = MINE_CAPTURE_IO;
    else if ((buffer.flags & V4L2_BUF_FLAG_ERROR) || buffer.bytesused < used)
        status = MINE_CAPTURE_TIMEOUT;
    else if (destination) {
        *pts=videoHostTimestamp(buffer);
        const auto *source = static_cast<const uint8_t *>(stream->buffers[buffer.index].data);
        auto *output = static_cast<uint8_t *>(destination);
        const auto format=stream->format.native_format;
        const bool opaque=format==V4L2_PIX_FMT_XBGR32 || format==V4L2_PIX_FMT_BGR32;
        for (uint32_t row = 0; row < height; ++row) {
            const auto *in = source + size_t(row) * stream->sourceStride;
            auto *out = output + size_t(row) * stride;
            if (format==V4L2_PIX_FMT_YUYV) {
                for (uint32_t x=0; x<rowBytes; x+=2) {
                    out[x]=in[x+1];
                    out[x+1]=in[x];
                }
            } else if (opaque)
                copyOpaqueBgraRow(out,in,rowBytes);
            else
                std::memcpy(out, in, rowBytes);
        }
    }
    if (query(video.fd, VIDIOC_QBUF, &buffer)) return statusForErrno(errno);
    return status;
}
int videoStreamRead(void *owner, void *destination, uint32_t stride, uint64_t capacity, int64_t *pts) {
    return videoStreamReadImpl(owner,destination,stride,capacity,pts,true);
}
void videoStreamClose(void *owner) { delete static_cast<VideoStream *>(owner); }
int videoLock(const char *identifier,void **opaque) {
    if (!opaque || !videoNode(identifier)) return MINE_CAPTURE_INVALID;
    *opaque=nullptr;
    try {
        std::lock_guard lock(configurationMutex);
        if (configuredNodes.count(identifier)) return MINE_CAPTURE_BUSY;
        std::unique_ptr<Video> device;
        int status=openVideo(identifier,true,device);
        if (status) return status;
        if (flock(device->fd,LOCK_EX|LOCK_NB)) return statusForErrno(errno);
        configuredNodes.emplace(identifier);device->configuration=true;
        *opaque=device.release();return MINE_CAPTURE_OK;
    } catch (const std::bad_alloc &) { return MINE_CAPTURE_MEMORY; }
}
void frameRates(Video &device,mine_capture_video_format value,mine_capture_format_visitor visit,void *context) {
    bool emitted=false;
    for (unsigned i=0;i<4096;++i) {
        v4l2_frmivalenum interval{};interval.index=i;interval.pixel_format=value.native_format;
        interval.width=value.width;interval.height=value.height;
        if (query(device.fd,VIDIOC_ENUM_FRAMEINTERVALS,&interval)) break;
        if (interval.type==V4L2_FRMIVAL_TYPE_DISCRETE) {
            value.min_duration_numerator=value.max_duration_numerator=interval.discrete.numerator;
            value.min_duration_denominator=value.max_duration_denominator=interval.discrete.denominator;
        } else if (interval.type==V4L2_FRMIVAL_TYPE_CONTINUOUS || interval.type==V4L2_FRMIVAL_TYPE_STEPWISE) {
            value.min_duration_numerator=interval.stepwise.min.numerator;
            value.min_duration_denominator=interval.stepwise.min.denominator;
            value.max_duration_numerator=interval.stepwise.max.numerator;
            value.max_duration_denominator=interval.stepwise.max.denominator;
        } else break;
        if (value.min_duration_numerator && value.min_duration_denominator &&
            value.max_duration_numerator && value.max_duration_denominator) {
            visit(context,&value);emitted=true;
        }
        if (interval.type!=V4L2_FRMIVAL_TYPE_DISCRETE) break;
    }
    if (!emitted) { value.min_duration_numerator=value.min_duration_denominator=0;
        value.max_duration_numerator=value.max_duration_denominator=0;visit(context,&value); }
}
int videoFormats(const char *identifier,mine_capture_format_visitor visit,void *context) {
    if (!visit) return MINE_CAPTURE_INVALID;
    try {
        std::unique_ptr<Video> device;
        int status=openVideo(identifier,false,device);if (status) return status;
        mine_capture_video_format active{};bool hasActive=!current(*device,active);
        bool emitted=false;
        for (unsigned f=0;f<4096;++f) {
            v4l2_fmtdesc description{};description.index=f;description.type=device->type;
            if (query(device->fd,VIDIOC_ENUM_FMT,&description)) break;
            std::set<std::pair<uint32_t,uint32_t>> sizes;
            for (unsigned i=0;i<4096;++i) {
                v4l2_frmsizeenum size{};size.index=i;size.pixel_format=description.pixelformat;
                if (query(device->fd,VIDIOC_ENUM_FRAMESIZES,&size)) break;
                if (size.type==V4L2_FRMSIZE_TYPE_DISCRETE) sizes.emplace(size.discrete.width,size.discrete.height);
                else if (size.type==V4L2_FRMSIZE_TYPE_CONTINUOUS || size.type==V4L2_FRMSIZE_TYPE_STEPWISE) {
                    auto &range=size.stepwise;
                    auto add=[&](uint32_t width,uint32_t height) {
                        if (width<range.min_width || width>range.max_width || height<range.min_height || height>range.max_height) return;
                        uint32_t sx=size.type==V4L2_FRMSIZE_TYPE_CONTINUOUS?1:range.step_width;
                        uint32_t sy=size.type==V4L2_FRMSIZE_TYPE_CONTINUOUS?1:range.step_height;
                        if (sx && sy && !((width-range.min_width)%sx) && !((height-range.min_height)%sy)) sizes.emplace(width,height);
                    };
                    add(range.min_width,range.min_height);add(range.max_width,range.max_height);
                    if (hasActive && active.native_format==description.pixelformat) add(active.width,active.height);
                    for (auto [width,height] : {std::pair{320u,240u},{352u,288u},{640u,480u},{960u,540u},{1280u,720u},{1920u,1080u},{3840u,2160u}}) add(width,height);
                    break;
                } else break;
            }
            // Old drivers without ENUM_FRAMESIZES can still truthfully expose their active mode.
            if (hasActive && active.native_format==description.pixelformat) sizes.emplace(active.width,active.height);
            for (auto [width,height] : sizes) {
                if (!width || !height || width>INT_MAX || height>INT_MAX) continue;
                mine_capture_video_format value{};value.native_format=description.pixelformat;
                value.width=width;value.height=height;
                if (hasActive && active.native_format==description.pixelformat && active.width==width && active.height==height) value=active;
                else value.pixel_format=pixelFormat(value.native_format,0,0);
                frameRates(*device,value,visit,context);emitted=true;
            }
        }
        if (!emitted && hasActive) { frameRates(*device,active,visit,context);emitted=true; }
        return emitted?MINE_CAPTURE_OK:MINE_CAPTURE_UNSUPPORTED;
    } catch (const std::bad_alloc &) { return MINE_CAPTURE_MEMORY; }
}
int videoSetFormat(void *opaque,const mine_capture_video_format *wanted) {
    auto *device=static_cast<Video *>(opaque);
    if (!device || !device->configuration || !wanted || !wanted->width || !wanted->height ||
        wanted->width>INT_MAX || wanted->height>INT_MAX) return MINE_CAPTURE_INVALID;
    v4l2_format original{};original.type=device->type;
    if (query(device->fd,VIDIOC_G_FMT,&original)) return statusForErrno(errno);
    v4l2_format request=original;
    auto matches=[&](const v4l2_format &value) {
        if (device->type==V4L2_BUF_TYPE_VIDEO_CAPTURE) return value.fmt.pix.width==wanted->width && value.fmt.pix.height==wanted->height && value.fmt.pix.pixelformat==wanted->native_format;
        return value.fmt.pix_mp.width==wanted->width && value.fmt.pix_mp.height==wanted->height && value.fmt.pix_mp.pixelformat==wanted->native_format;
    };
    if (device->type==V4L2_BUF_TYPE_VIDEO_CAPTURE) {
        request.fmt.pix.width=wanted->width;request.fmt.pix.height=wanted->height;request.fmt.pix.pixelformat=wanted->native_format;
    } else { request.fmt.pix_mp.width=wanted->width;request.fmt.pix_mp.height=wanted->height;request.fmt.pix_mp.pixelformat=wanted->native_format; }
    if (!query(device->fd,VIDIOC_TRY_FMT,&request)) { if (!matches(request)) return MINE_CAPTURE_UNSUPPORTED; }
    else if (errno!=ENOTTY) return statusForErrno(errno);
    if (query(device->fd,VIDIOC_S_FMT,&request)) return statusForErrno(errno);
    if (!matches(request)) { query(device->fd,VIDIOC_S_FMT,&original);return MINE_CAPTURE_UNSUPPORTED; }
    return MINE_CAPTURE_OK;
}
int videoSetDuration(void *opaque,uint32_t numerator,uint32_t denominator) {
    auto *device=static_cast<Video *>(opaque);
    if (!device || !device->configuration || !numerator || !denominator) return MINE_CAPTURE_INVALID;
    v4l2_streamparm parameters{};parameters.type=device->type;
    if (query(device->fd,VIDIOC_G_PARM,&parameters)) return statusForErrno(errno);
    if (!(parameters.parm.capture.capability & V4L2_CAP_TIMEPERFRAME)) return MINE_CAPTURE_UNSUPPORTED;
    auto original=parameters;
    parameters.parm.capture.timeperframe={numerator,denominator};
    if (query(device->fd,VIDIOC_S_PARM,&parameters)) return statusForErrno(errno);
    auto actual=parameters.parm.capture.timeperframe;
    if (uint64_t(actual.numerator)*denominator != uint64_t(numerator)*actual.denominator) {
        query(device->fd,VIDIOC_S_PARM,&original);return MINE_CAPTURE_UNSUPPORTED;
    }
    return MINE_CAPTURE_OK;
}
// A record stream owns its connection and is read by exactly one capture worker.
// stop is an atomic signal; it never calls libpulse concurrently with the reader.
static_assert(sizeof(mine_capture_audio_format) == 16 && sizeof(mine_capture_audio_packet) == 16);
struct PulseCapture {
    pa_mainloop *loop = nullptr;
    pa_context *context = nullptr;
    pa_stream *stream = nullptr;
    std::atomic<bool> stopped = false;
    const void *pending = nullptr;
    size_t remaining = 0, offset = 0;
    mine_capture_audio_format format{};
    uint64_t frames = 0;
    int64_t origin = 0;
    ~PulseCapture() {
        if (stream) {
            pa_stream_disconnect(stream);
            pa_stream_unref(stream);
        }
        if (context) {
            pa_context_disconnect(context);
            pa_context_unref(context);
        }
        if (loop)
            pa_mainloop_free(loop);
    }
    bool pump() {
        int result = 0;
        return pa_mainloop_iterate(loop, 0, &result) >= 0 &&
               PA_CONTEXT_IS_GOOD(pa_context_get_state(context));
    }
    template <class Ready> bool wait(Ready ready, unsigned millis = 3000) {
        auto end = std::chrono::steady_clock::now() + std::chrono::milliseconds(millis);
        while (!ready()) {
            if (stopped || !pump() || std::chrono::steady_clock::now() >= end)
                return false;
            std::this_thread::sleep_for(std::chrono::milliseconds(2));
        }
        return true;
    }
    bool connect() {
        loop = pa_mainloop_new();
        if (!loop)
            return false;
        context = pa_context_new(pa_mainloop_get_api(loop), "Mine audio capture");
        return context && pa_context_connect(context, nullptr, PA_CONTEXT_NOFLAGS, nullptr) >= 0 &&
               wait([&] { return pa_context_get_state(context) == PA_CONTEXT_READY; });
    }
    bool operation(pa_operation *op) {
        if (!op)
            return false;
        bool ok = wait([&] { return pa_operation_get_state(op) != PA_OPERATION_RUNNING; });
        if (!ok)
            pa_operation_cancel(op);
        pa_operation_unref(op);
        return ok;
    }
};
struct PulseSource {
    std::string id, name;
    mine_capture_audio_format format{};
};
struct PulseSources {
    std::vector<PulseSource> items;
    std::string preferred;
    bool failed = false;
};
int pulseSources(PulseCapture &owner, PulseSources &out) {
    if (!owner.connect())
        return MINE_CAPTURE_IO;
    if (!owner.operation(pa_context_get_server_info(
            owner.context,
            [](pa_context *, const pa_server_info *info, void *p) {
                if (info && info->default_source_name)
                    static_cast<PulseSources *>(p)->preferred = info->default_source_name;
            },
            &out)))
        return MINE_CAPTURE_IO;
    if (!owner.operation(pa_context_get_source_info_list(
            owner.context,
            [](pa_context *, const pa_source_info *info, int last, void *p) {
                auto &out = *static_cast<PulseSources *>(p);
                if (last < 0) {
                    out.failed = true;
                    return;
                }
                if (last || !info || !info->name)
                    return;
                out.items.push_back({std::string("pulse:") + info->name,
                                     info->description ? info->description : info->name,
                                     {info->sample_spec.rate, info->sample_spec.channels, 32, 1}});
            },
            &out)) ||
        out.failed)
        return MINE_CAPTURE_IO;
    std::stable_sort(out.items.begin(), out.items.end(), [&](const auto &a, const auto &b) {
        bool ap = a.id == "pulse:" + out.preferred, bp = b.id == "pulse:" + out.preferred;
        return ap != bp ? ap : a.id < b.id;
    });
    return 0;
}
int audioInfo(const char *id, mine_capture_audio_format *format) {
    if (!id || !format)
        return MINE_CAPTURE_INVALID;
    PulseCapture owner;
    PulseSources sources;
    int error = pulseSources(owner, sources);
    if (error)
        return error;
    for (const auto &source : sources.items)
        if (source.id == id) {
            *format = source.format;
            return 0;
        }
    return MINE_CAPTURE_DISCONNECTED;
}
int audioOpen(const char *id, const mine_capture_audio_format *format, void **out) {
    if (!out)
        return MINE_CAPTURE_INVALID;
    *out = nullptr;
    if (!id || std::strncmp(id, "pulse:", 6) || !format || format->rate < 8000 || format->rate > 384000 ||
        !format->channels || format->channels > 32 ||
        !((format->bits == 32 && format->floating_point == 1) ||
          (format->bits == 16 && format->floating_point == 0)))
        return MINE_CAPTURE_UNSUPPORTED;
    auto owner = std::make_unique<PulseCapture>();
    if (!owner->connect())
        return MINE_CAPTURE_IO;
    owner->format = *format;
    pa_sample_spec spec{format->floating_point ? PA_SAMPLE_FLOAT32NE : PA_SAMPLE_S16NE, format->rate,
                        uint8_t(format->channels)};
    owner->stream = pa_stream_new(owner->context, "Mine AVCapture audio input", &spec, nullptr);
    if (!owner->stream)
        return MINE_CAPTURE_IO;
    const uint32_t bytes = format->channels * (format->bits / 8);
    pa_buffer_attr attr{uint32_t(bytes * format->rate / 2), uint32_t(-1), uint32_t(-1), uint32_t(-1),
                        bytes * 512};
    const auto flags=pa_stream_flags_t(PA_STREAM_ADJUST_LATENCY | PA_STREAM_AUTO_TIMING_UPDATE);
    if (pa_stream_connect_record(owner->stream, id + 6, &attr, flags) < 0 ||
        !owner->wait([&] {
            auto s = pa_stream_get_state(owner->stream);
            return s == PA_STREAM_READY || !PA_STREAM_IS_GOOD(s);
        }) ||
        pa_stream_get_state(owner->stream) != PA_STREAM_READY)
        return MINE_CAPTURE_IO;
    *out = owner.release();
    return 0;
}
int audioRead(void *opaque, void *bytes, uint32_t capacity, uint32_t timeout,
              mine_capture_audio_packet *packet) {
    auto *owner = static_cast<PulseCapture *>(opaque);
    if (!owner || !bytes || !packet || capacity > 1048576)
        return MINE_CAPTURE_INVALID;
    *packet = {};
    const uint32_t stride = owner->format.channels * (owner->format.bits / 8);
    capacity -= capacity % stride;
    if (!capacity)
        return MINE_CAPTURE_INVALID;
    auto end = std::chrono::steady_clock::now() + std::chrono::milliseconds(std::min(timeout, 1000u));
    while (!owner->remaining) {
        if (owner->stopped)
            return MINE_CAPTURE_CANCELLED;
        if (!owner->pump() || !PA_STREAM_IS_GOOD(pa_stream_get_state(owner->stream)))
            return MINE_CAPTURE_DISCONNECTED;
        size_t count = 0;
        const void *data = nullptr;
        if (pa_stream_peek(owner->stream, &data, &count) < 0)
            return MINE_CAPTURE_IO;
        if (count) {
            if (count % stride)
                return MINE_CAPTURE_IO;
            owner->pending = data;
            owner->remaining = count;
            owner->offset = 0;
            break;
        }
        if (std::chrono::steady_clock::now() >= end)
            return MINE_CAPTURE_TIMEOUT;
        std::this_thread::sleep_for(std::chrono::milliseconds(2));
    }
    if (owner->stopped)
        return MINE_CAPTURE_CANCELLED;
    if (!owner->origin) {
        const auto now=clockNanoseconds(CLOCK_MONOTONIC_RAW);
        pa_usec_t latency=0;
        int negative=0;
        if (pa_stream_get_latency(owner->stream,&latency,&negative)==0) {
            owner->origin=now-int64_t(negative ? 0 : std::min<pa_usec_t>(latency,1000000))*1000;
        } else {
            // Timing data may still be in flight. The readable PCM provides
            // an estimate of the age of the first sample already queued.
            const size_t readable=pa_stream_readable_size(owner->stream);
            const auto queued=readable==SIZE_MAX ? owner->remaining : std::max(readable,owner->remaining);
            owner->origin=now-int64_t(frameNanoseconds(std::min<uint64_t>(queued/stride,owner->format.rate),
                                                       owner->format.rate));
        }
    }
    auto count = std::min<size_t>(capacity, owner->remaining);
    if (owner->pending)
        std::memcpy(bytes, static_cast<const char *>(owner->pending) + owner->offset, count);
    else
        std::memset(bytes, 0, count);
    packet->frames = uint32_t(count / stride);
    packet->bytes = uint32_t(count);
    packet->pts_nanoseconds = owner->origin + int64_t(frameNanoseconds(owner->frames,owner->format.rate));
    owner->frames += packet->frames;
    owner->remaining -= count;
    owner->offset += count;
    if (!owner->remaining) {
        pa_stream_drop(owner->stream);
        owner->pending = nullptr;
    }
    return 0;
}
void audioStop(void *opaque) {
    if (auto *owner = static_cast<PulseCapture *>(opaque))
        owner->stopped.store(true);
}
void audioClose(void *opaque) { delete static_cast<PulseCapture *>(opaque); }

int authorization(int32_t kind) {
    if(kind==MINE_CAPTURE_AUDIO){PulseCapture owner;PulseSources sources;return pulseSources(owner,sources);}
    if (kind!=MINE_CAPTURE_VIDEO && kind!=MINE_CAPTURE_AUDIO) return MINE_CAPTURE_INVALID;
    // Direct V4L2/ALSA nodes have OS access checks, not an invented per-app consent store.
    bool nodes=false,allowed=false;
    std::error_code error;
    const char *directory=kind==MINE_CAPTURE_VIDEO?"/sys/class/video4linux":"/dev/snd";
    std::filesystem::directory_iterator it(directory,error),end;
    for (;!error && it!=end;it.increment(error)) {
        auto name=it->path().filename().string();
        if (kind==MINE_CAPTURE_AUDIO && (name.rfind("pcmC",0)!=0 || name.back()!='c')) continue;
        std::string path=kind==MINE_CAPTURE_VIDEO?"/dev/"+name:it->path().string();
        nodes=true;if (!access(path.c_str(),R_OK|W_OK)) allowed=true;
    }
    return !nodes || allowed?MINE_CAPTURE_OK:MINE_CAPTURE_PERMISSION;
}
void capture_devices(int kind, mine_capture_visitor visit, void *context) {
    std::vector<Device> devices;
    if (kind == MINE_CAPTURE_VIDEO) {
        std::error_code error;
        std::filesystem::directory_iterator it("/sys/class/video4linux", error), end;
        for (; !error && it != end; it.increment(error)) {
            auto node = "/dev/" + it->path().filename().string();
            int fd = open(node.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
            if (fd < 0)
                continue;
            v4l2_capability info{};
            int status = ioctl(fd, VIDIOC_QUERYCAP, &info);
            close(fd);
            if (status != 0)
                continue;
            unsigned flags =
                info.capabilities & V4L2_CAP_DEVICE_CAPS ? info.device_caps : info.capabilities;
            if (flags & (V4L2_CAP_VIDEO_CAPTURE | V4L2_CAP_VIDEO_CAPTURE_MPLANE))
                devices.push_back({node, reinterpret_cast<const char *>(info.card)});
        }
    } else if (kind == MINE_CAPTURE_AUDIO) {
        PulseCapture owner;PulseSources sources;
        if(!pulseSources(owner,sources))for(const auto &source:sources.items)devices.push_back({source.id,source.name});
    }
    if(kind==MINE_CAPTURE_VIDEO)std::sort(devices.begin(), devices.end(),
              [](const Device &a, const Device &b) { return a.id < b.id; });
    for (const auto &device : devices)
        visit(context, device.id.c_str(), device.name.c_str());
}
} // namespace
int waitCaptureVideoStream(void *owner, bool copyFrame, uint32_t stride, uint64_t capacity) {
    const auto *stream=static_cast<const VideoStream *>(owner);
    return videoStreamDestination(stream,copyFrame,stride,capacity)
        ? videoStreamWait(*stream) : MINE_CAPTURE_INVALID;
}
int dequeueCaptureVideoStream(void *owner, void *destination, uint32_t stride, uint64_t capacity, int64_t *pts) {
    return videoStreamReadImpl(owner,destination,stride,capacity,pts,false);
}
uintptr_t capture_symbol(const std::string &name) {
    if(auto symbol=screen_capture_symbol(name))return symbol;
#define CAPTURE_SYMBOL(suffix, function) if (name=="_mine_host_capture_" suffix) return reinterpret_cast<uintptr_t>(&function)
    CAPTURE_SYMBOL("devices",capture_devices);
    CAPTURE_SYMBOL("audio_info",audioInfo);
    CAPTURE_SYMBOL("audio_open",audioOpen);
    CAPTURE_SYMBOL("audio_read",audioRead);
    CAPTURE_SYMBOL("audio_stop",audioStop);
    CAPTURE_SYMBOL("audio_close",audioClose);

    CAPTURE_SYMBOL("video_formats",videoFormats);
    CAPTURE_SYMBOL("video_open",videoOpen);
    CAPTURE_SYMBOL("video_current",videoCurrent);
    CAPTURE_SYMBOL("video_close",videoClose);
    CAPTURE_SYMBOL("video_lock",videoLock);
    CAPTURE_SYMBOL("video_set_format",videoSetFormat);
    CAPTURE_SYMBOL("video_set_duration",videoSetDuration);
    CAPTURE_SYMBOL("video_stream_probe",videoStreamProbe);
    CAPTURE_SYMBOL("video_stream_start",videoStreamStart);
    CAPTURE_SYMBOL("video_stream_read",videoStreamRead);
    CAPTURE_SYMBOL("video_stream_close",videoStreamClose);
    CAPTURE_SYMBOL("authorization",authorization);
#undef CAPTURE_SYMBOL
    return 0;
}
} // namespace mine
