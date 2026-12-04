/* SPDX-License-Identifier: MIT */
#include <AudioToolbox/AudioToolbox.h>
#include <mach/mach_time.h>
#include <math.h>
#include <mine/sound_abi.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum QueueState { Stopped, Running, Paused, Draining };
enum BufferState { Available, Enqueued, Completed };
typedef struct QueueBuffer {
    AudioQueueBuffer value;
    struct QueueBuffer *ownedNext, *next;
    enum BufferState state;
    UInt32 bytes, offset;
} QueueBuffer;

typedef struct QueueList { QueueBuffer *head, *tail; } QueueList;
typedef struct QueueListener {
    AudioQueuePropertyListenerProc callback;
    void *user;
    struct QueueListener *next;
} QueueListener;

struct MineAudioQueue {
    atomic_uint references;
    pthread_mutex_t lock;
    pthread_cond_t changed;
    pthread_t worker, deliveryThread;
    AudioStreamBasicDescription format;
    AudioQueueOutputCallback callback;
    AudioQueueInputCallback inputCallback;
    bool input;
    void *user;
    CFRunLoopRef loop;
    CFRunLoopSourceRef source;
    CFStringRef deviceUID;
    QueueBuffer *buffers, *deliveredBuffer;
    QueueList queued, completed;
    QueueListener *listeners;
    enum QueueState state;
    bool workerActive, delivering, disposing, resetting, corked, notifyRunning;
    uintptr_t stream;
    AudioDeviceID device;
    OSStatus streamError;
    float volume;
    uint64_t startTime;
};

_Static_assert(sizeof(AudioQueueBuffer) == 56 &&
               __builtin_offsetof(AudioQueueBuffer, mAudioDataByteSize) == 16 &&
               __builtin_offsetof(AudioQueueBuffer, mPacketDescriptionCount) == 48,
               "Darwin LP64 AudioQueueBuffer");

extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);

static const void *retain_queue(const void *value) {
    AudioQueueRef queue = (AudioQueueRef)value;
    atomic_fetch_add_explicit(&queue->references, 1, memory_order_relaxed);
    return value;
}

static void release_queue(const void *value) {
    AudioQueueRef queue = (AudioQueueRef)value;
    if (atomic_fetch_sub_explicit(&queue->references, 1, memory_order_acq_rel) != 1)
        return;
    while (queue->buffers) {
        QueueBuffer *buffer = queue->buffers;
        queue->buffers = buffer->ownedNext;
        free(buffer);
    }
    while (queue->listeners) {
        QueueListener *listener = queue->listeners;
        queue->listeners = listener->next;
        free(listener);
    }
    CFRelease(queue->deviceUID);
    CFRelease(queue->loop);
    pthread_cond_destroy(&queue->changed);
    pthread_mutex_destroy(&queue->lock);
    free(queue);
}

static void append(QueueList *list, QueueBuffer *buffer) {
    buffer->next = NULL;
    if (list->tail) list->tail->next = buffer;
    else list->head = buffer;
    list->tail = buffer;
}

static QueueBuffer *remove_head(QueueList *list) {
    QueueBuffer *buffer = list->head;
    if (buffer && !(list->head = buffer->next)) list->tail = NULL;
    return buffer;
}

static bool is_running(enum QueueState state) {
    return state == Running || state == Draining;
}

static void set_state(AudioQueueRef queue, enum QueueState state) {
    if (is_running(queue->state) != is_running(state))
        queue->notifyRunning = true;
    queue->state = state;
    pthread_cond_broadcast(&queue->changed);
}

static void signal_delivery(AudioQueueRef queue) {
    if (queue->source) {
        CFRunLoopSourceSignal(queue->source);
        CFRunLoopWakeUp(queue->loop);
    }
}

static void deliver(void *value) {
    AudioQueueRef queue = value;
    pthread_mutex_lock(&queue->lock);
    if (queue->disposing || queue->delivering) {
        pthread_mutex_unlock(&queue->lock);
        return;
    }
    queue->delivering = true;
    queue->deliveryThread = pthread_self();
    while (!queue->disposing) {
        if (queue->notifyRunning) {
            queue->notifyRunning = false;
            size_t count = 0;
            for (QueueListener *it = queue->listeners; it; it = it->next) ++count;
            QueueListener *listeners = count ? malloc(count * sizeof(*listeners)) : NULL;
            if (listeners) {
                size_t i = 0;
                for (QueueListener *it = queue->listeners; it; it = it->next) listeners[i++] = *it;
                for (i = 0; i < count && !queue->disposing; ++i) {
                    QueueListener listener = listeners[i];
                    pthread_mutex_unlock(&queue->lock);
                    listener.callback(listener.user, queue, kAudioQueueProperty_IsRunning);
                    pthread_mutex_lock(&queue->lock);
                }
                free(listeners);
            }
            continue;
        }
        QueueBuffer *buffer = remove_head(&queue->completed);
        if (!buffer) break;
        buffer->state = Available;
        queue->deliveredBuffer = buffer;
        pthread_mutex_unlock(&queue->lock);
        queue->callback(queue->user, queue, &buffer->value);
        pthread_mutex_lock(&queue->lock);
        queue->deliveredBuffer = NULL;
    }
    queue->delivering = false;
    pthread_cond_broadcast(&queue->changed);
    pthread_mutex_unlock(&queue->lock);
}

static void complete_buffer(AudioQueueRef queue) {
    QueueBuffer *buffer = remove_head(&queue->queued);
    buffer->state = Completed;
    append(&queue->completed, buffer);
}

static void close_stream(AudioQueueRef queue) {
    mine_sound_close(queue->stream);
    queue->stream = 0;
    queue->corked = false;
}

static void reset_queue(AudioQueueRef queue) {
    while (queue->queued.head) complete_buffer(queue);
    if (queue->stream && queue->state == Stopped)
        close_stream(queue);
    else if (queue->stream) {
        mine_sound_control(queue->stream, MINE_SOUND_ACK_INTERRUPT, 0, NULL);
        if (mine_sound_control(queue->stream, MINE_SOUND_FLUSH, 0, NULL))
            queue->streamError = kAudioQueueErr_InvalidDevice;
    }
    queue->resetting = false;
    pthread_cond_broadcast(&queue->changed);
}

static int write_buffer(AudioQueueRef queue, QueueBuffer *buffer, float volume, UInt32 *bytes) {
    enum { ChunkFrames = 512 };
    UInt32 channels = queue->format.mChannelsPerFrame;
    UInt32 bytesPerFrame = queue->format.mBytesPerFrame;
    UInt32 count = (buffer->bytes - buffer->offset) / bytesPerFrame;
    if (count > ChunkFrames) count = ChunkFrames;
    const uint8_t *data = (const uint8_t *)buffer->value.mAudioData + buffer->offset;
    float converted[ChunkFrames * MINE_SOUND_MAX_CHANNELS];
    const float *samples = (const float *)data;
    if (queue->format.mBitsPerChannel == 16) {
        const int16_t *pcm = (const int16_t *)data;
        for (UInt32 i = 0; i < count * channels; ++i) converted[i] = pcm[i] * (volume / 32768.0f);
        samples = converted;
    } else if (volume != 1) {
        for (UInt32 i = 0; i < count * channels; ++i) converted[i] = samples[i] * volume;
        samples = converted;
    }
    UInt32 accepted = 0;
    int status = mine_sound_write_partial(queue->stream, samples, count * channels * sizeof(float), &accepted);
    *bytes = (accepted / (channels * sizeof(float))) * bytesPerFrame;
    return status;
}

static void *render_queue(void *value) {
    AudioQueueRef queue = value;
    pthread_mutex_lock(&queue->lock);
    for (;;) {
        if (queue->resetting) reset_queue(queue);
        if (queue->disposing && queue->state == Stopped) break;
        if (queue->stream && queue->corked != (queue->state == Paused)) {
            bool pause = queue->state == Paused;
            mine_sound_control(queue->stream, MINE_SOUND_ACK_INTERRUPT, 0, NULL);
            if (mine_sound_control(queue->stream, MINE_SOUND_CORK, pause, NULL)) {
                queue->streamError = kAudioQueueErr_InvalidDevice;
                set_state(queue, Stopped);
                reset_queue(queue);
            } else {
                queue->corked = pause;
                pthread_cond_broadcast(&queue->changed);
            }
        }
        if (!queue->disposing && (queue->notifyRunning || queue->completed.head)) {
            if (queue->loop) signal_delivery(queue);
            else if (!queue->delivering) {
                pthread_mutex_unlock(&queue->lock);
                void *pool = objc_autoreleasePoolPush();
                deliver(queue);
                objc_autoreleasePoolPop(pool);
                pthread_mutex_lock(&queue->lock);
                continue;
            }
        }
        if (!is_running(queue->state)) {
            pthread_cond_wait(&queue->changed, &queue->lock);
            continue;
        }
        QueueBuffer *buffer = queue->queued.head;
        if (!buffer && queue->state == Running) {
            pthread_cond_wait(&queue->changed, &queue->lock);
            continue;
        }
        uint64_t now = mach_absolute_time();
        if (queue->state == Running && queue->startTime > now) {
            uint64_t delay = queue->startTime - now;
            struct timespec until;
            clock_gettime(CLOCK_REALTIME, &until);
            until.tv_sec += delay / 1000000000;
            until.tv_nsec += delay % 1000000000;
            if (until.tv_nsec >= 1000000000) {
                ++until.tv_sec;
                until.tv_nsec -= 1000000000;
            }
            pthread_cond_timedwait(&queue->changed, &queue->lock, &until);
            continue;
        }

        uintptr_t stream = queue->stream;
        float volume = queue->volume;
        UInt32 bytes = 0;
        mine_sound_control(stream, MINE_SOUND_ACK_INTERRUPT, 0, NULL);
        pthread_mutex_unlock(&queue->lock);
        int status = buffer ? write_buffer(queue, buffer, volume, &bytes)
                            : mine_sound_control(stream, MINE_SOUND_DRAIN, 0, NULL);
        pthread_mutex_lock(&queue->lock);
        if (buffer) {
            buffer->offset += bytes;
            if (buffer->offset == buffer->bytes) complete_buffer(queue);
        }
        if (status == MINE_SOUND_INTERRUPTED || queue->resetting) continue;
        if (status || !buffer) {
            if (status) queue->streamError = kAudioQueueErr_InvalidDevice;
            set_state(queue, Stopped);
            reset_queue(queue);
        }
    }
    close_stream(queue);
    queue->workerActive = false;
    pthread_cond_broadcast(&queue->changed);
    pthread_mutex_unlock(&queue->lock);
    release_queue(queue);
    return NULL;
}

/* Mine has no microphone backend yet; the queue records the format and moves
 * through its states so clients can start/stop capture without a device. */
OSStatus AudioQueueNewInput(const AudioStreamBasicDescription *format, AudioQueueInputCallback callback,
                            void *user, CFRunLoopRef loop, CFStringRef mode, UInt32 flags, AudioQueueRef *out) {
    if (!out) return -50;
    *out = NULL;
    if (!format || !callback || flags) return -50;
    AudioQueueRef queue = calloc(1, sizeof(*queue));
    if (!queue) return -108;
    if (pthread_mutex_init(&queue->lock, NULL)) {
        free(queue);
        return -108;
    }
    if (pthread_cond_init(&queue->changed, NULL)) {
        pthread_mutex_destroy(&queue->lock);
        free(queue);
        return -108;
    }
    atomic_init(&queue->references, 1);
    queue->input = true;
    queue->format = *format;
    queue->inputCallback = callback;
    queue->user = user;
    queue->volume = 1;
    if (loop) queue->loop = (CFRunLoopRef)CFRetain(loop);
    if (mode) (void)mode;
    *out = queue;
    return 0;
}

OSStatus AudioQueueNewOutput(const AudioStreamBasicDescription *format, AudioQueueOutputCallback callback,
                             void *user, CFRunLoopRef loop, CFStringRef mode, UInt32 flags, AudioQueueRef *out) {
    if (!out) return -50;
    *out = NULL;
    if (!format || !callback || flags) return -50;
    UInt32 bits = format->mBitsPerChannel, channels = format->mChannelsPerFrame;
    UInt32 sampleType = format->mFormatFlags & ~kAudioFormatFlagIsPacked;
    if (!isfinite(format->mSampleRate) || format->mSampleRate < 1 || format->mSampleRate > 384000 ||
        format->mSampleRate != (UInt32)format->mSampleRate || format->mFormatID != kAudioFormatLinearPCM ||
        !channels || channels > MINE_SOUND_MAX_CHANNELS || format->mFramesPerPacket != 1 ||
        !((bits == 32 && sampleType == kAudioFormatFlagIsFloat) ||
          (bits == 16 && sampleType == kAudioFormatFlagIsSignedInteger)) ||
        format->mBytesPerFrame != channels * bits / 8 || format->mBytesPerPacket != format->mBytesPerFrame)
        return kAudioConverterErr_FormatNotSupported;
    AudioQueueRef queue = calloc(1, sizeof(*queue));
    if (!queue) return -108;
    if (pthread_mutex_init(&queue->lock, NULL)) {
        free(queue);
        return -108;
    }
    if (pthread_cond_init(&queue->changed, NULL)) {
        pthread_mutex_destroy(&queue->lock);
        free(queue);
        return -108;
    }
    atomic_init(&queue->references, 1);
    queue->format = *format;
    queue->callback = callback;
    queue->user = user;
    queue->volume = 1;
    if (loop) {
        queue->loop = (CFRunLoopRef)CFRetain(loop);
        CFRunLoopSourceContext context = {.info = queue, .retain = retain_queue,
            .release = release_queue, .perform = deliver};
        queue->source = CFRunLoopSourceCreate(NULL, 0, &context);
        if (!queue->source) {
            release_queue(queue);
            return -108;
        }
        CFRunLoopAddSource(loop, queue->source, mode ? mode : kCFRunLoopDefaultMode);
    }
    *out = queue;
    return 0;
}

OSStatus AudioQueueDispose(AudioQueueRef queue, Boolean immediate) {
    if (!queue) return -50;
    pthread_mutex_lock(&queue->lock);
    if (queue->disposing) {
        pthread_mutex_unlock(&queue->lock);
        return kAudioQueueErr_DisposalPending;
    }
    queue->disposing = true;
    CFRunLoopSourceRef source = queue->source;
    queue->source = NULL;
    bool onWorker = queue->workerActive && pthread_equal(queue->worker, pthread_self());
    bool onDelivery = queue->delivering && pthread_equal(queue->deliveryThread, pthread_self());
    set_state(queue, !immediate && queue->stream ? Draining : Stopped);
    if (immediate && queue->stream) mine_sound_interrupt(queue->stream);
    while (immediate && ((queue->workerActive && !onWorker) || (queue->delivering && !onDelivery)))
        pthread_cond_wait(&queue->changed, &queue->lock);
    pthread_mutex_unlock(&queue->lock);
    if (source) {
        CFRunLoopSourceInvalidate(source);
        CFRelease(source);
    }
    release_queue(queue);
    return 0;
}

OSStatus AudioQueueAllocateBuffer(AudioQueueRef queue, UInt32 capacity, AudioQueueBufferRef *out) {
    if (!queue || !out || !capacity) return -50;
    *out = NULL;
    QueueBuffer *buffer = calloc(1, sizeof(*buffer) + capacity);
    if (!buffer) return -108;
    AudioQueueBuffer value = {.mAudioDataBytesCapacity = capacity, .mAudioData = buffer + 1};
    memcpy(&buffer->value, &value, sizeof(value));
    pthread_mutex_lock(&queue->lock);
    OSStatus status = queue->disposing ? kAudioQueueErr_DisposalPending : 0;
    if (!status) {
        buffer->ownedNext = queue->buffers;
        queue->buffers = buffer;
        *out = &buffer->value;
    }
    pthread_mutex_unlock(&queue->lock);
    if (status) free(buffer);
    return status;
}

static QueueBuffer **find_buffer(AudioQueueRef queue, AudioQueueBufferRef value) {
    QueueBuffer **link = &queue->buffers;
    while (*link && &(*link)->value != value) link = &(*link)->ownedNext;
    return link;
}

static bool buffer_available(AudioQueueRef queue, QueueBuffer *buffer) {
    return buffer->state == Available && (buffer != queue->deliveredBuffer ||
        pthread_equal(queue->deliveryThread, pthread_self()));
}

OSStatus AudioQueueFreeBuffer(AudioQueueRef queue, AudioQueueBufferRef value) {
    if (!queue || !value) return -50;
    pthread_mutex_lock(&queue->lock);
    QueueBuffer **link = find_buffer(queue, value), *buffer = *link;
    OSStatus status = !buffer ? kAudioQueueErr_InvalidBuffer :
                      !buffer_available(queue, buffer) ? kAudioQueueErr_BufferInQueue : 0;
    if (!status) *link = buffer->ownedNext;
    pthread_mutex_unlock(&queue->lock);
    if (!status) free(buffer);
    return status;
}

OSStatus AudioQueueEnqueueBuffer(AudioQueueRef queue, AudioQueueBufferRef value, UInt32 packets,
                                 const AudioStreamPacketDescription *descriptions) {
    if (!queue || !value || packets || descriptions) return -50;
    pthread_mutex_lock(&queue->lock);
    QueueBuffer *buffer = *find_buffer(queue, value);
    OSStatus status = 0;
    if (queue->disposing) status = kAudioQueueErr_DisposalPending;
    else if (queue->resetting || queue->state == Draining) status = kAudioQueueErr_EnqueueDuringReset;
    else if (!buffer) status = kAudioQueueErr_InvalidBuffer;
    else if (!buffer_available(queue, buffer)) status = kAudioQueueErr_BufferEnqueuedTwice;
    else if (!value->mAudioDataByteSize) status = kAudioQueueErr_BufferEmpty;
    else if (value->mAudioDataByteSize > value->mAudioDataBytesCapacity ||
             value->mAudioDataByteSize % queue->format.mBytesPerFrame) status = kAudioQueueErr_InvalidBuffer;
    if (!status) {
        buffer->state = Enqueued;
        buffer->bytes = value->mAudioDataByteSize;
        buffer->offset = 0;
        append(&queue->queued, buffer);
        pthread_cond_signal(&queue->changed);
    }
    pthread_mutex_unlock(&queue->lock);
    return status;
}

static AudioDeviceID queue_device(AudioQueueRef queue) {
    if (queue->stream) return queue->device;
    AudioDeviceID device = 0;
    if (queue->deviceUID) {
        char uid[1024];
        if (!CFStringGetCString(queue->deviceUID, uid, sizeof(uid), kCFStringEncodingUTF8) ||
            mine_sound_device_for_uid(uid, &device)) return 0;
    } else if (mine_sound_default(&device)) return 0;
    return device;
}

static OSStatus start_output(AudioQueueRef queue) {
    AudioDeviceID device = queue_device(queue);
    if (!device) return kAudioQueueErr_InvalidDevice;
    if (mine_sound_open(device, (UInt32)queue->format.mSampleRate, queue->format.mChannelsPerFrame,
                        &queue->stream)) return kAudioQueueErr_CannotStart;
    queue->device = device;
    queue->streamError = 0;
    if (queue->workerActive) return 0;

    pthread_attr_t attributes;
    if (pthread_attr_init(&attributes)) {
        close_stream(queue);
        return kAudioQueueErr_CannotStart;
    }
    int error = pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
    retain_queue(queue);
    if (!error) error = pthread_create(&queue->worker, &attributes, render_queue, queue);
    pthread_attr_destroy(&attributes);
    if (!error) {
        queue->workerActive = true;
        return 0;
    }
    release_queue(queue);
    close_stream(queue);
    return kAudioQueueErr_CannotStart;
}

OSStatus AudioQueueStart(AudioQueueRef queue, const AudioTimeStamp *start) {
    if (!queue) return -50;
    uint64_t deadline = 0;
    if (start && (start->mFlags & kAudioTimeStampHostTimeValid))
        deadline = start->mHostTime;
    else if (start && (start->mFlags & kAudioTimeStampSampleTimeValid)) {
        UInt32 size = sizeof(double);
        double rate;
        OSStatus status = AudioQueueGetProperty(queue, kAudioQueueDeviceProperty_SampleRate, &rate, &size);
        if (status) return status;
        double ticks = start->mSampleTime * (1e9 / rate);
        if (!isfinite(ticks) || ticks < 0 || ticks >= (double)UINT64_MAX) return -50;
        deadline = (uint64_t)ticks;
    }
    pthread_mutex_lock(&queue->lock);
    OSStatus status = 0;
    if (queue->disposing) status = kAudioQueueErr_DisposalPending;
    else if (queue->resetting || queue->state == Draining) status = kAudioQueueErr_InvalidRunState;
    else if (queue->state != Running) {
        if (!queue->input && !queue->stream) status = start_output(queue);
        if (!status) {
            queue->startTime = deadline;
            set_state(queue, Running);
        }
    }
    pthread_mutex_unlock(&queue->lock);
    return status;
}

OSStatus AudioQueuePause(AudioQueueRef queue) {
    if (!queue) return -50;
    retain_queue(queue);
    pthread_mutex_lock(&queue->lock);
    OSStatus status = 0;
    if (queue->disposing) status = kAudioQueueErr_DisposalPending;
    else if (queue->state == Draining) status = kAudioQueueErr_InvalidRunState;
    else if (queue->state == Running) {
        set_state(queue, Paused);
        if (!queue->stream) {
            /* Input queue without a capture device: state change is enough. */
        } else if (pthread_equal(queue->worker, pthread_self())) {
            if (mine_sound_control(queue->stream, MINE_SOUND_CORK, true, NULL))
                status = kAudioQueueErr_InvalidDevice;
            else queue->corked = true;
        } else {
            mine_sound_interrupt(queue->stream);
            while (!queue->corked && queue->state == Paused && !queue->disposing)
                pthread_cond_wait(&queue->changed, &queue->lock);
            status = queue->streamError;
        }
    }
    pthread_mutex_unlock(&queue->lock);
    release_queue(queue);
    return status;
}

static OSStatus reset_or_stop(AudioQueueRef queue, bool stop, bool immediate) {
    if (!queue) return -50;
    retain_queue(queue);
    pthread_mutex_lock(&queue->lock);
    OSStatus status = 0;
    if (queue->disposing) status = kAudioQueueErr_DisposalPending;
    else if (stop && !immediate && queue->stream) set_state(queue, Draining);
    else {
        if (stop) set_state(queue, Stopped);
        queue->resetting = true;
        if (!queue->workerActive || pthread_equal(queue->worker, pthread_self())) {
            reset_queue(queue);
            if (queue->loop) signal_delivery(queue);
            else if (!queue->workerActive) {
                pthread_mutex_unlock(&queue->lock);
                deliver(queue);
                pthread_mutex_lock(&queue->lock);
            }
        } else {
            if (queue->stream) mine_sound_interrupt(queue->stream);
            pthread_cond_broadcast(&queue->changed);
            while (queue->resetting && !queue->disposing)
                pthread_cond_wait(&queue->changed, &queue->lock);
        }
        status = queue->streamError;
    }
    pthread_mutex_unlock(&queue->lock);
    release_queue(queue);
    return status;
}

OSStatus AudioQueueStop(AudioQueueRef queue, Boolean immediate) {
    return reset_or_stop(queue, true, immediate);
}

OSStatus AudioQueueReset(AudioQueueRef queue) {
    return reset_or_stop(queue, false, true);
}

OSStatus AudioQueueFlush(AudioQueueRef queue) {
    // PCM has no buffered decoder state. Keep all queued audio for playback.
    if (!queue) return -50;
    pthread_mutex_lock(&queue->lock);
    OSStatus status = queue->disposing ? kAudioQueueErr_DisposalPending : 0;
    pthread_mutex_unlock(&queue->lock);
    return status;
}

OSStatus AudioQueueGetPropertySize(AudioQueueRef queue, AudioQueuePropertyID id, UInt32 *size) {
    if (!queue || !size) return -50;
    switch (id) {
    case kAudioQueueProperty_IsRunning:
    case kAudioQueueDeviceProperty_NumberChannels: *size = sizeof(UInt32); break;
    case kAudioQueueDeviceProperty_SampleRate: *size = sizeof(double); break;
    case kAudioQueueProperty_StreamDescription: *size = sizeof(AudioStreamBasicDescription); break;
    case kAudioQueueProperty_CurrentDevice: *size = sizeof(CFStringRef); break;
    default: return kAudioQueueErr_InvalidProperty;
    }
    return 0;
}

OSStatus AudioQueueGetProperty(AudioQueueRef queue, AudioQueuePropertyID id, void *out, UInt32 *size) {
    UInt32 needed;
    OSStatus status = AudioQueueGetPropertySize(queue, id, &needed);
    if (status) return status;
    if (!out || !size || *size < needed) return kAudioQueueErr_InvalidPropertySize;
    pthread_mutex_lock(&queue->lock);
    if (id == kAudioQueueProperty_IsRunning) {
        UInt32 running = is_running(queue->state);
        memcpy(out, &running, needed);
    } else if (id == kAudioQueueProperty_StreamDescription) {
        memcpy(out, &queue->format, needed);
    } else {
        AudioDeviceID device = queue_device(queue);
        if (!device) status = kAudioQueueErr_InvalidDevice;
        else if (id == kAudioQueueProperty_CurrentDevice) {
            char uid[1024];
            UInt32 bytes = sizeof(uid);
            CFStringRef name = queue->deviceUID ? (CFStringRef)CFRetain(queue->deviceUID) : NULL;
            if (!name && !mine_sound_device_uid(device, uid, &bytes))
                name = CFStringCreateWithCString(NULL, uid, kCFStringEncodingUTF8);
            if (name) memcpy(out, &name, needed);
            else status = kAudioQueueErr_InvalidDevice;
        } else {
            mine_sound_device_info info;
            if (mine_sound_info(device, &info)) status = kAudioQueueErr_InvalidDevice;
            else if (id == kAudioQueueDeviceProperty_SampleRate) {
                double rate = info.sample_rate;
                memcpy(out, &rate, needed);
            } else memcpy(out, &info.channels, needed);
        }
    }
    pthread_mutex_unlock(&queue->lock);
    if (!status) *size = needed;
    return status;
}

OSStatus AudioQueueSetProperty(AudioQueueRef queue, AudioQueuePropertyID id, const void *data, UInt32 size) {
    if (!queue) return -50;
    if (id != kAudioQueueProperty_CurrentDevice) return kAudioQueueErr_InvalidProperty;
    if (!data || size != sizeof(CFStringRef)) return kAudioQueueErr_InvalidPropertySize;
    CFStringRef uid;
    memcpy(&uid, data, sizeof(uid));
    char text[1024];
    if (uid && (CFGetTypeID(uid) != CFStringGetTypeID() ||
                !CFStringGetCString(uid, text, sizeof(text), kCFStringEncodingUTF8)))
        return kAudioQueueErr_InvalidPropertyValue;
    pthread_mutex_lock(&queue->lock);
    OSStatus status = queue->disposing ? kAudioQueueErr_DisposalPending :
                      queue->stream ? kAudioQueueErr_InvalidRunState : 0;
    if (!status) {
        CFStringRef old = queue->deviceUID;
        queue->deviceUID = uid ? CFStringCreateCopy(NULL, uid) : NULL;
        if (uid && !queue->deviceUID) {
            queue->deviceUID = old;
            status = -108;
        } else CFRelease(old);
    }
    pthread_mutex_unlock(&queue->lock);
    return status;
}

OSStatus AudioQueueGetParameter(AudioQueueRef queue, AudioQueueParameterID id, AudioQueueParameterValue *out) {
    if (!queue || !out) return -50;
    if (id != kAudioQueueParam_Volume) return kAudioQueueErr_InvalidParameter;
    pthread_mutex_lock(&queue->lock);
    *out = queue->volume;
    pthread_mutex_unlock(&queue->lock);
    return 0;
}

OSStatus AudioQueueSetParameter(AudioQueueRef queue, AudioQueueParameterID id, AudioQueueParameterValue value) {
    if (!queue) return -50;
    if (id != kAudioQueueParam_Volume || !isfinite(value) || value < 0 || value > 1)
        return kAudioQueueErr_InvalidParameter;
    pthread_mutex_lock(&queue->lock);
    queue->volume = value;
    pthread_mutex_unlock(&queue->lock);
    return 0;
}

static QueueListener **find_listener(AudioQueueRef queue, AudioQueuePropertyListenerProc callback, void *user) {
    QueueListener **link = &queue->listeners;
    while (*link && ((*link)->callback != callback || (*link)->user != user)) link = &(*link)->next;
    return link;
}

OSStatus AudioQueueAddPropertyListener(AudioQueueRef queue, AudioQueuePropertyID id,
                                       AudioQueuePropertyListenerProc callback, void *user) {
    if (!queue || !callback) return -50;
    if (id != kAudioQueueProperty_IsRunning) return kAudioQueueErr_InvalidProperty;
    pthread_mutex_lock(&queue->lock);
    QueueListener **link = find_listener(queue, callback, user);
    OSStatus status = 0;
    if (!*link) {
        *link = malloc(sizeof(**link));
        if (*link) **link = (QueueListener){callback, user, NULL};
        else status = -108;
    }
    pthread_mutex_unlock(&queue->lock);
    return status;
}

OSStatus AudioQueueRemovePropertyListener(AudioQueueRef queue, AudioQueuePropertyID id,
                                          AudioQueuePropertyListenerProc callback, void *user) {
    if (!queue || !callback) return -50;
    if (id != kAudioQueueProperty_IsRunning) return kAudioQueueErr_InvalidProperty;
    pthread_mutex_lock(&queue->lock);
    QueueListener **link = find_listener(queue, callback, user);
    QueueListener *listener = *link;
    if (listener) *link = listener->next;
    pthread_mutex_unlock(&queue->lock);
    free(listener);
    return 0;
}

OSStatus AudioQueueDeviceGetCurrentTime(AudioQueueRef queue, AudioTimeStamp *out) {
    if (!queue || !out) return -50;
    UInt32 size = sizeof(double);
    double rate;
    OSStatus status = AudioQueueGetProperty(queue, kAudioQueueDeviceProperty_SampleRate, &rate, &size);
    if (status) return status;
    uint64_t now = mach_absolute_time();
    *out = (AudioTimeStamp){.mSampleTime = now * (rate / 1e9),
        .mHostTime = now, .mRateScalar = 1,
        .mFlags = kAudioTimeStampHostTimeValid | kAudioTimeStampSampleTimeValid};
    return 0;
}
